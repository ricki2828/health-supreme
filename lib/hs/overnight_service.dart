// Runs overnight capture. Started from main(), which also runs in the headless
// engine behind the foreground service. It can only attach to a link the app's
// engine holds.
//
// ponytail: Auto uses one signal, how long since band data was banked, which
// needs no live app state. The window ends after the wake alarm; there is no
// bedtime setting to start it from.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/ble_state.dart' show isDataLockedFirmware;
import '../data/day_label.dart';
import '../data/db.dart';
import '../notify/notification_center.dart';
import '../notify/notification_event.dart';
import '../sync/edge_tracking.dart';
import '../sync/reset_gate.dart';
import 'overnight_capture.dart';
import 'overnight_nights.dart';
import 'overnight_policy.dart';
import 'overnight_radio.dart';

const String kOvernightModePref = 'hs_overnight_mode';

/// Testing switch: record now, whatever the mode and the hour.
const String kOvernightForcePref = 'hs_overnight_force';

/// Set once the directory is known, so a data reset can delete it at once.
Directory? hsOvernightRoot;

Future<Directory> overnightDir() async {
  final support = await getApplicationSupportDirectory();
  return hsOvernightRoot = Directory('${support.path}/hs_overnight');
}

Future<SharedPreferences> _prefs() async {
  final prefs = await SharedPreferences.getInstance();
  // A change made in the UI must reach a long-running headless process.
  await prefs.reload();
  return prefs;
}

Future<OvernightMode> overnightMode() async {
  final name = (await _prefs()).getString(kOvernightModePref);
  return OvernightMode.values.asNameMap()[name] ?? OvernightMode.auto;
}

/// The capture window for the wake date [day].
Future<OvernightWindow> overnightWindow(String day) async {
  final weekday = DateTime.parse(day).weekday - 1;
  int? wake;
  for (final r in await LocalDb.alarmScheduleRows()) {
    if (r['weekday'] == weekday && r['enabled'] == 1) {
      wake = (r['hour'] as int) * 60 + (r['minute'] as int);
    }
  }
  return overnightWindowForAlarm(wake);
}

typedef _Decision = ({bool wanted, Duration recheck, DateTime until});

Future<_Decision> _decide(DateTime now) async {
  final mode = await overnightMode();
  final force = (await _prefs()).getBool(kOvernightForcePref) ?? false;
  final window = await overnightWindow(
    OvernightStore.dayOf(now.millisecondsSinceEpoch ~/ 1000),
  );
  final minute = now.hour * 60 + now.minute;
  var dead = false;
  if (mode == OvernightMode.auto && window.contains(minute)) {
    dead = offloadLooksDead(
      lastBankedSec: await LocalDb.lastDecodedRecTs(),
      nowSec: now.millisecondsSinceEpoch ~/ 1000,
      lockedFirmware: isDataLockedFirmware(await LocalDb.bandFirmware()),
    );
  }
  final wanted = wantsOvernightHr(
    mode: mode,
    window: window,
    minuteOfDay: minute,
    offloadFailing: dead,
    debugForce: force,
  );
  final recheck = overnightRecheck(
    window: window,
    minuteOfDay: minute,
    mode: mode,
    wanted: wanted,
  );
  // While recording, the decision holds for half an hour or to the window's
  // end, so a tick is only a flush.
  var hold = recheck;
  if (wanted) {
    final toEnd = (window.endMin - minute) % (24 * 60);
    hold = Duration(minutes: !force && toEnd < 30 ? toEnd : 30);
  }
  return (wanted: wanted, recheck: recheck, until: now.add(hold));
}

/// Band battery at each start and stop, so a night's cost can be read off, and
/// what each change in attaching came to, so a device night can be explained.
Future<void> _logBattery(String event) async {
  // A line from before a data reset must not bring the files back.
  if (ResetGate.changedSince(_logGeneration)) {
    _logGeneration = ResetGate.generation;
    return;
  }
  final dir = await overnightDir();
  await dir.create(recursive: true);
  if (ResetGate.changedSince(_logGeneration)) return;
  await File('${dir.path}/battery.jsonl').writeAsString(
    '${jsonEncode({
      't': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'event': event,
      'band_pct': hsEngine?.state.batteryPct,
      'engine': hsEngine == null ? 'hsEngine null' : 'set',
    })}\n',
    mode: FileMode.append,
  );
}

const String kOvernightCueBody =
    'Keep your phone within a few metres overnight so Health Supreme can '
    'record your heart rate.';

/// Once a night, when Auto is the reason capture is on.
Future<void> _cue() async {
  if (await overnightMode() != OvernightMode.auto) return;
  final today = todayLabel();
  // After midnight the cue has had its chance.
  if (DateTime.now().hour < 18) return;
  await NotificationCenter.instance.emitOncePerDay(
    prefsKey: 'hs_overnight_cue',
    dayId: today,
    allowPermissionPrompt: false,
    e: NotificationEvent(
      dedupeKey: '$today:hs_overnight',
      category: NotifCategory.device,
      title: 'Recording heart rate tonight',
      body: kOvernightCueBody,
      date: today,
    ),
  );
}

Timer? _timer;
int _logGeneration = 0;
_Decision? _decision;
OvernightCapture? _capture;
bool _stepping = false;
bool _again = false;

/// Look again now: a setting changed.
void hsOvernightPoke() {
  _decision = null;
  if (_capture != null) unawaited(_step());
}

Future<void> _step() async {
  if (_stepping) {
    _again = true;
    return;
  }
  _stepping = true;
  _timer?.cancel();
  var next = const Duration(minutes: 30);
  try {
    final now = DateTime.now();
    final held = _decision;
    var decision = held;
    final fresh = held == null || !now.isBefore(held.until);
    if (fresh) decision = _decision = await _decide(now);
    final wanted = decision!.wanted;
    next = decision.recheck;
    await _capture!.tick();
    if (fresh) {
      if (wanted != (held?.wanted ?? false)) {
        await _logBattery(wanted ? 'start' : 'stop');
      }
      // The cue is due while wanted, connected or not: a phone out of range is
      // exactly what it warns about.
      if (wanted) {
        await EdgeTracking.start();
        await _cue();
      }
    }
  } catch (_) {
    // Optional: the strap app must carry on without it.
  } finally {
    _stepping = false;
    _timer = Timer(_again ? Duration.zero : next, _step);
    _again = false;
  }
}

void startHsOvernight() {
  if (!Platform.isAndroid || _capture != null) return;
  var generation = _logGeneration = ResetGate.generation;
  _capture = OvernightCapture(
    wants: () async => _decision?.wanted ?? false,
    open: openBandHeartRate,
    save: (samples) async {
      // Samples taken before a data reset must not bring the files back.
      if (ResetGate.changedSince(generation)) {
        generation = ResetGate.generation;
        return;
      }
      await OvernightStore(await overnightDir()).add(samples);
    },
    now: DateTime.now,
    onOutcome: _logBattery,
  );
  unawaited(overnightDir().then((_) {}, onError: (_) {}));
  // Not at once: the engine and the database are still coming up.
  _timer = Timer(const Duration(seconds: 30), _step);
}
