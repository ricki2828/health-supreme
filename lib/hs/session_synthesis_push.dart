// Tells Run the post-run picture of a session it recorded: strain, average and
// peak HR, seconds per zone and heart-rate recovery (contract:
// test/fixtures/session_synthesis_v1.json). It extends the strain push and
// rides on it: same provider (`content://<pkg>.hs`, method `session_synthesis`),
// same Run packages, same caller check. Gym never receives it.
//
// Two sends per session and package, at most:
//   * a PARTIAL (`final:false`) as soon as the strain push has sent the window
//     (the same moment Finish makes the strain push fire), with whatever the
//     stored heart rate already gives;
//   * the FINAL (`final:true`) once the strain figure is final AND the band has
//     synced past the end of the recovery tail, so heart-rate recovery is
//     either computed or known to be unmeasurable.
// Strain and cover are copied from what the strain push last SENT for that
// package, so the two records cannot disagree. State survives a restart in one
// pref (`hs_synthesis_push`), written right after each send.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../compute/hr_max.dart' show trainingZones;
import '../data/db.dart';
import '../sync/reset_gate.dart';
import 'session_synthesis.dart';
import 'sibling_strain_push.dart';

/// Run's packages only; same names as `kHsStrainTargets['run']` and
/// SiblingStrainPush.kt `RUN_TARGETS`.
const List<String> kHsSynthesisTargets = ['app.runsupreme', 'app.runsolo.dogfood'];

const String kHsSynthesisPushPref = 'hs_synthesis_push';

/// Sends of one kind that failed (not installed, error) before it is given up
/// for that window. Passes are event-driven, so this is also a cap on retries.
const int kHsSynthesisMaxFails = 6;

/// Seconds to wait after the n-th failure before the next try.
int hsSynthesisBackoffSec(int fails) => fails <= 0 ? 0 : math.min(600, 30 << math.min(fails - 1, 5));

/// Windows one session id may be pushed for (an edit changes the window).
const int kHsSynthesisMaxWindows = 3;

/// Least gap between derive-triggered passes.
const int kHsSynthesisMinGapSec = 60;

const int _kLookBackSec = 31 * 86400;
const int _kMaxWindowSec = 86400;
final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');

typedef HsSynthesisTransport = Future<HsStrainResult> Function(String pkg, Map<String, Object> extras);
typedef HsSynthesisInstalled = Future<Set<String>> Function();

/// Seconds to wait before a derive-triggered pass: 0 or less runs it now. A
/// clock that went back runs it now too.
int hsSynthesisDeriveWaitSec({required int lastPass, required int now}) =>
    now < lastPass ? 0 : lastPass + kHsSynthesisMinGapSec - now;

/// Stored 1 Hz rows `{rec_ts, hr, source?}` over [from]..[to], epoch seconds.
typedef HsSynthesisRows = Future<List<Map<String, dynamic>>> Function(int from, int to);

/// HS's zone set and the profile age. [ready] is false while the inputs are not
/// there yet (profile not loaded, ceiling unreadable): a partial may go without
/// zones then, a final waits.
typedef HsSynthesisZones = Future<({ana.HeartRateZoneSet? zones, int? age, bool ready})> Function();

/// What a pass is allowed to do next with one session and package.
enum HsSynthesisKind { none, partial, finalPush }

/// Pure: the one send worth making now, or none.
///
/// [strainFinal]: the strain push has sent this window as final. [settled]: the
/// window's own heart-rate rows reach past the recovery tail. [cutoff]: the
/// wall-clock point past which the final goes regardless (`kHsSynthesisFinalCutoffSec`).
/// A final that is ready on the first pass goes out alone (no partial first);
/// nothing follows a final, and a partial is sent once.
HsSynthesisKind hsSynthesisNext({
  required bool strainSent,
  required bool strainFinal,
  required bool settled,
  required bool cutoff,
  required bool partialSent,
  required bool finalSent,
}) {
  if (finalSent || !strainSent) return HsSynthesisKind.none;
  if (cutoff || (strainFinal && settled)) return HsSynthesisKind.finalPush;
  if (!partialSent) return HsSynthesisKind.partial;
  return HsSynthesisKind.none;
}

class HsSynthesisPush {
  HsSynthesisPush._();

  static const MethodChannel _channel = MethodChannel(kHsStrainChannelName);

  /// The profile map (age, typed max...), set where the repository is built.
  /// Null getter or null map: no zone split is sent.
  static Map<String, dynamic>? Function()? profile;

  static Future<void>? _running;
  static bool _again = false;
  static Timer? _later;
  static int _lastDerivePass = 0;

  /// Packages whose provider refused HS as caller: not tried again until the
  /// app restarts.
  static final Set<String> _blocked = {};

  @visibleForTesting
  static bool get hasPending => _later != null;

  @visibleForTesting
  static void resetForTest() {
    _blocked.clear();
    _running = null;
    _again = false;
    cancelPending();
    _lastDerivePass = 0;
    profile = null;
  }

  /// A derive finished, which is what a band sync that completes a window ends
  /// in. Runs the strain push (it must have sent what this builds on) and then
  /// this one, at most once per [kHsSynthesisMinGapSec], with one trailing pass
  /// so the last derive of a burst is not lost. Never throws.
  static void onDayComputed({int? nowSec, Duration? waitOverride}) {
    try {
      if (ResetGate.active) return;
      final gen = ResetGate.generation;
      final now = nowSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final wait = hsSynthesisDeriveWaitSec(lastPass: _lastDerivePass, now: now);
      if (wait <= 0) {
        _lastDerivePass = now;
        HsStrainPush.nudge(null);
        return;
      }
      if (_later != null) return;
      _later = Timer(waitOverride ?? Duration(seconds: wait), () {
        _later = null;
        // A reset began (or finished) while this waited: its pass is from before it.
        if (ResetGate.changedSince(gen)) return;
        _lastDerivePass = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        HsStrainPush.nudge(null);
      });
    } catch (_) {}
  }

  /// "Delete everything" / unlink: a pass waiting on its timer is dropped.
  static void cancelPending() {
    _later?.cancel();
    _later = null;
  }

  /// One pass with the app's own database, channel and zone set. Never throws.
  static Future<void> runDefault({Set<String>? installed}) async {
    try {
      final here = installed ?? await _nativeInstalled();
      // No Run package: no database to open either.
      if (!here.any(kHsSynthesisTargets.contains)) return;
      await run(db: await LocalDb.instance, installed: () async => here);
    } catch (_) {}
  }

  /// One pass over the known Run sessions. One at a time; a request that arrives
  /// meanwhile runs once more afterwards. Never throws.
  static Future<void> run({
    required DatabaseExecutor db,
    int? nowSec,
    HsSynthesisTransport? transport,
    HsSynthesisInstalled? installed,
    HsSynthesisRows? rows,
    HsSynthesisZones? zones,
  }) {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = () async {
      try {
        do {
          _again = false;
          await _once(
            db,
            nowSec,
            transport ?? _nativePush,
            installed ?? _nativeInstalled,
            rows ?? _storedRows,
            zones ?? _appZones,
          );
        } while (_again);
      } catch (_) {
        // Best effort: the next pass tries again.
      } finally {
        _running = null;
      }
    }();
  }

  static Future<void> _once(
    DatabaseExecutor db,
    int? nowSec,
    HsSynthesisTransport transport,
    HsSynthesisInstalled installedFn,
    HsSynthesisRows readRows,
    HsSynthesisZones readZones,
  ) async {
    if (ResetGate.active) return;
    // A reset or unlink that begins or ends after this makes the pass stale.
    final gen = ResetGate.generation;
    final now = nowSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final here = await installedFn();
    final runPkgs = [for (final p in kHsSynthesisTargets) if (here.contains(p)) p];
    if (runPkgs.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final saved = _decode(prefs.getString(kHsSynthesisPushPref));
    final strainSaved = _decode(prefs.getString(kHsStrainPushPref));
    final before = saved.length;
    saved.removeWhere((_, v) => ((v['e'] as num?)?.toInt() ?? 0) < now - _kLookBackSec - 86400);
    if (saved.length != before && !await _save(prefs, saved, gen)) return;

    // Read before the rows: rows read later hold at least what this says.
    final sessions = await db.query(
      'sibling_session',
      where: "app = 'run' AND deleted = 0 AND open = 0 AND end_ts IS NOT NULL AND end_ts > ?",
      whereArgs: [now - _kLookBackSec],
    );
    final failed = <String>{};
    for (final r in sessions) {
      final id = r['id'] as String;
      final start = r['start_ts'] as int;
      final end = (r['end_ts'] as num).toInt();
      if (end <= start || end - start > _kMaxWindowSec || !_idPattern.hasMatch(id)) continue;
      HsSynthesisFields? fields; // read once per session, shared by its packages
      var noHeartRate = false, readFailed = false, zonesReady = false;
      for (final pkg in runPkgs) {
        if (_blocked.contains(pkg) || failed.contains(pkg)) continue;
        final key = '$pkg|run:$id';
        var st = saved[key];
        if (st != null && (st['st'] != start || st['e'] != end)) {
          // The session was changed after this was sent: the old record is of a
          // window that no longer exists. A new window is a new pair of sends,
          // for a bounded number of changes.
          final w = ((st['w'] as num?)?.toInt() ?? 1) + 1;
          if (w > kHsSynthesisMaxWindows) continue;
          // Not stored until something is actually sent for it.
          st = {'st': start, 'e': end, 'w': w};
        }
        st ??= {'st': start, 'e': end, 'w': 1};
        final strain = strainSaved[key];
        final strainValue = (strain?['s'] as num?)?.toDouble();
        final strainCover = (strain?['c'] as num?)?.toDouble();
        // The figure must be of THIS window, both ends: an entry without a start
        // (written before it was kept) cannot be trusted to be, and waits.
        final strainSent = strain != null &&
            strain['st'] == start &&
            strain['e'] == end &&
            strainValue != null &&
            strainCover != null;
        final strainIsV2 = strain?['v'] == kHsStrainPushScaleVersion;
        final scaleUpgrade =
            strainIsV2 && st['v'] != kHsStrainPushScaleVersion;
        if (!strainSent || (st['f'] == true && !scaleUpgrade)) continue;
        final cutoff = hsSynthesisCutoffPassed(now: now, end: end);
        final strainFinal = strain['f'] == true;
        // Partial sent and the final not yet possible: nothing to read for.
        if (st['p'] == true && !scaleUpgrade && !strainFinal && !cutoff) continue;

        if (fields == null && !readFailed) {
          try {
            final got = await readRows(start, end + 120);
            final z = await readZones();
            zonesReady = z.ready;
            fields = hsSynthesisFields(rows: got, start: start, end: end, zones: z.zones, age: z.age);
            // The window's own heart rate is gone (pruned): a record without it
            // would wipe what an earlier one carried, so nothing is sent.
            noHeartRate = fields.avgHr == null;
          } catch (_) {
            // This session only: the rest of the pass goes on.
            readFailed = true;
          }
        }
        if (readFailed || fields == null || noHeartRate) continue;
        // Settled by the rows THIS window's read returned, whatever source served
        // them; and never later than the cutoff.
        final kind = st['f'] == true && scaleUpgrade
            ? HsSynthesisKind.finalPush
            : hsSynthesisNext(
                strainSent: strainSent,
                strainFinal: strainFinal,
                settled: hsSynthesisTailSettled(lastRecTs: fields.lastRecTs, end: end),
                cutoff: cutoff,
                partialSent: st['p'] == true && !scaleUpgrade,
                finalSent: st['f'] == true,
              );
        if (kind == HsSynthesisKind.none) continue;
        final isFinal = kind == HsSynthesisKind.finalPush;
        final tag = isFinal ? 'f' : 'p';
        if (st['r$tag'] == true && !scaleUpgrade) continue; // a receiver called this malformed
        final fails = (st['n$tag'] as num?)?.toInt() ?? 0;
        if (fails >= kHsSynthesisMaxFails) continue;
        // A clock that went back is not a reason to wait longer.
        final lastTry = (st['t$tag'] as num?)?.toInt() ?? 0;
        if (fails > 0 && now >= lastTry && now - lastTry < hsSynthesisBackoffSec(fails)) continue;

        // A final is never sent without a field a later read could supply (the
        // profile not loaded yet at a cold start): it waits.
        if (isFinal && !zonesReady) continue;

        final payload = hsBuildSynthesisPayload(
          id: id,
          start: start,
          end: end,
          strain: strainValue,
          covered: strainCover,
          isFinal: isFinal,
          scoredAt: now,
          now: now,
          avgHr: fields.avgHr,
          maxHr: fields.maxHr,
          zoneS: fields.zoneS,
          hrr60Bpm: fields.hrr60Bpm,
        );
        if (payload == null) continue;

        // Just before the call: no reset since this pass began, and the
        // session still is what it was read as (not deleted, reopened, moved).
        if (ResetGate.changedSince(gen)) return;
        if (!await _current(db, id, start, end)) continue;

        HsStrainResult out;
        try {
          out = await transport(pkg, payload);
        } catch (_) {
          out = HsStrainResult.error;
        }
        switch (out) {
          case HsStrainResult.sent:
            st[tag] = true;
            if (strainIsV2) st['v'] = kHsStrainPushScaleVersion;
            st.remove('n$tag');
            st.remove('t$tag');
            st.remove('r$tag');
          case HsStrainResult.rejectedCaller:
            // Nothing sent, nothing recorded.
            _blocked.add(pkg);
            continue;
          case HsStrainResult.rejectedPayload:
            st['r$tag'] = true;
            if (strainIsV2) st['v'] = kHsStrainPushScaleVersion;
          case HsStrainResult.notInstalled:
          case HsStrainResult.error:
            st['n$tag'] = fails + 1;
            st['t$tag'] = now;
            failed.add(pkg);
        }
        saved[key] = st;
        // Right after each send, not at the end of the pass: a restart in
        // between must not send the final again.
        if (!await _save(prefs, saved, gen)) return;
      }
    }
  }

  static Future<bool> _current(DatabaseExecutor db, String id, int start, int end) async {
    try {
      final rows = await db.query(
        'sibling_session',
        columns: ['start_ts', 'end_ts', 'open', 'deleted'],
        where: "app = 'run' AND id = ?",
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return false;
      final r = rows.first;
      return r['deleted'] == 0 && r['open'] == 0 && r['start_ts'] == start && r['end_ts'] == end;
    } catch (_) {
      return false;
    }
  }

  static Map<String, Map<String, Object?>> _decode(String? raw) {
    try {
      return {
        for (final e in (jsonDecode(raw ?? '{}') as Map).entries)
          if (e.value is Map) '${e.key}': Map<String, Object?>.from(e.value as Map),
      };
    } catch (_) {
      return {};
    }
  }

  /// False, and nothing written, when a reset began or ended since [gen]: the
  /// wipe took this pref, and writing it back would bring a deleted session's
  /// state with it.
  static Future<bool> _save(SharedPreferences prefs, Map<String, Map<String, Object?>> saved, int gen) async {
    if (ResetGate.changedSince(gen)) return false;
    await prefs.setString(kHsSynthesisPushPref, jsonEncode(saved));
    return true;
  }

  static Future<List<Map<String, dynamic>>> _storedRows(int from, int to) => LocalDb.hrSamplesInRange(from, to);

  /// The zone set the session detail screen bands with: `trainingZones` over
  /// the profile and the highest ceiling the band has observed. No profile, no
  /// zone split (a default ceiling would be a number nobody measured), and
  /// [ready] false so a final waits. At a cold start the app's profile is not
  /// loaded yet; the stored copy the background paths read stands in for it.
  static Future<({ana.HeartRateZoneSet? zones, int? age, bool ready})> _appZones() async {
    var p = profile?.call();
    if (p == null) {
      try {
        final raw = (await SharedPreferences.getInstance()).getString('local_profile_json');
        if (raw != null) p = (jsonDecode(raw) as Map).cast<String, dynamic>();
      } catch (_) {}
    }
    if (p == null) return (zones: null, age: null, ready: false);
    final age = (p['age'] as num?)?.round();
    double? ceiling;
    var ready = true;
    try {
      ceiling = (await LocalDb.observedHrCeiling())?.bpm;
    } catch (_) {
      ready = false;
    }
    return (zones: trainingZones(age: age, observedCeilingBpm: ceiling, profile: p), age: age, ready: ready);
  }

  /// Zones 1..5's lowest bpm in Health's own zones, as [_appZones]; null
  /// without a profile.
  static Future<List<int>?> appZoneLower() async {
    final z = (await _appZones()).zones?.zones;
    return z == null || z.length != 5 ? null : [for (final e in z) e.lower.ceil()];
  }

  static Future<Set<String>> _nativeInstalled() async {
    try {
      final got = await _channel.invokeMethod<List<Object?>>('installed');
      return {for (final p in got ?? const []) '$p'};
    } catch (_) {
      return const {};
    }
  }

  static Future<HsStrainResult> _nativePush(String pkg, Map<String, Object> extras) async {
    try {
      final got = await _channel.invokeMethod<String>('pushSynthesis', {'package': pkg, 'extras': extras});
      return HsStrainResult.values.asNameMap()[got] ?? HsStrainResult.error;
    } catch (_) {
      return HsStrainResult.error;
    }
  }
}
