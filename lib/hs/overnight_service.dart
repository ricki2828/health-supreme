// Runs overnight capture. Started from main(), which also runs in the headless
// engine behind the foreground service, so it works with the app closed.
//
// ponytail: the default 21:00-10:00 window only; the sleep schedule is not read
// yet. Auto uses one signal, how long since band data was banked, which needs
// no live app state.
library;

import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/ble_state.dart' show isDataLockedFirmware;
import '../data/db.dart';
import '../sync/edge_tracking.dart';
import '../sync/paired_device.dart';
import '../sync/reset_gate.dart';
import 'overnight_capture.dart';
import 'overnight_nights.dart';
import 'overnight_policy.dart';
import 'overnight_radio.dart';

const String kOvernightModePref = 'hs_overnight_mode';

Future<Directory> overnightDir() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}/hs_overnight');
}

Future<OvernightMode> overnightMode() async {
  final prefs = await SharedPreferences.getInstance();
  // A change made in the UI must reach a long-running headless process.
  await prefs.reload();
  final name = prefs.getString(kOvernightModePref);
  return OvernightMode.values.asNameMap()[name] ?? OvernightMode.auto;
}

Future<bool> _wants(DateTime now) async {
  if (await PairedDevice.load() == null) return false;
  final dead = offloadLooksDead(
    lastBankedSec: await LocalDb.lastDecodedRecTs(),
    nowSec: now.millisecondsSinceEpoch ~/ 1000,
    lockedFirmware: isDataLockedFirmware(await LocalDb.bandFirmware()),
  );
  return wantsOvernightHr(
    mode: await overnightMode(),
    window: OvernightWindow.fallback,
    minuteOfDay: now.hour * 60 + now.minute,
    offloadFailing: dead,
  );
}

Timer? _timer;

void startHsOvernight() {
  if (!Platform.isAndroid || _timer != null) return;
  var generation = ResetGate.generation;
  late final OvernightCapture capture;
  capture = OvernightCapture(
    wants: () => _wants(DateTime.now()),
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
  );
  _timer = Timer.periodic(const Duration(minutes: 1), (_) async {
    try {
      await capture.tick();
      if (capture.capturing) await EdgeTracking.start();
    } catch (_) {
      // Optional: the strap app must carry on without it.
    }
  });
}
