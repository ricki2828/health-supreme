// Tells Run and Gym the strain the band measured for their sessions.
//
// Scoring needs the band's heart rate, which only HS has, and the band often
// syncs long after the session ends. So HS pushes: after the sibling drain and
// after a window is scored again, each Run or Gym window with enough band cover
// is sent to the installed sibling over its caller-checked provider
// (`content://<pkg>.hs`, method `session_strain`, contract
// test/fixtures/session_strain_v1.json). Never a guess from duration: under 80%
// cover nothing is sent.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../compute/strain_scale.dart' show oldStrainToNew;
import '../data/db.dart';
import 'run_strain.dart';
import '../sync/reset_gate.dart';
import 'session_synthesis_push.dart';

/// What the native call came to. Only [sent] is remembered as done.
enum HsStrainResult { sent, notInstalled, rejectedCaller, rejectedPayload, error }

typedef HsStrainTransport = Future<HsStrainResult> Function(String pkg, Map<String, Object> extras);

/// Which allowlisted sibling packages are installed.
typedef HsStrainInstalled = Future<Set<String>> Function();

/// The only packages HS pushes to (never a debug build). Same list in
/// SiblingStrainPush.kt and the manifest `<queries>`. A session belongs to one
/// app; every installed package of it gets the figure (play and dogfood can
/// both be on the phone).
const Map<String, List<String>> kHsStrainTargets = {
  'run': ['app.runsupreme', 'app.runsolo.dogfood'],
  'gym': ['app.gymsupreme', 'app.gymsupreme.dogfood'],
};

const String kHsStrainPushPref = 'hs_strain_push';

/// Strain scale version stamped on `kHsStrainPushPref` entries (`'v': 2`).
/// Entries without this version come from the pre-v145 scale and may be
/// re-scored and pushed once when raw HR is still present.
const int kHsStrainPushScaleVersion = 2;

const String kHsStrainChannelName = 'openstrap/sibling_strain';

/// Under this cover HS sends nothing; a receiver also refuses it.
const double kHsStrainMinCover = 0.8;

/// Cover from which a figure is final even before later heart rate lands. The
/// same rule `run_strain.dart` uses.
const double _kWhole = 0.98;

const int _kSkewSec = 300;
const int _kMaxWindowSec = 86400;
const int _kLookBackSec = 31 * 86400;

/// How long a sent figure is kept: as long as Run shows it, so a link from an
/// older run opens on the same number.
const int _kKeepSec = 120 * 86400;
// Keys of non-send state in the same map: a settled window, a refused figure.
const String _kSettled = '*';
const String _kRefused = 'x';
final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');

/// The contract's own checks, as the receivers run them. Used as the last gate
/// before anything is sent, and by the fixture test.
bool hsStrainPayloadValid(Map<String, Object?> p, {required int now}) {
  try {
    if (p['v'] is! int || p['v'] != 1) return false;
    final app = p['app'];
    if (app != 'run' && app != 'gym') return false;
    final id = p['id'];
    if (id is! String || !_idPattern.hasMatch(id)) return false;
    final s = p['start_ts'], e = p['end_ts'], scored = p['scored_at'], sentAt = p['sent_at'];
    if (s is! int || e is! int || scored is! int || sentAt is! int) return false;
    if (s <= 0 || e <= s || e - s > _kMaxWindowSec) return false;
    if (scored <= 0 || sentAt <= 0) return false;
    final limit = now + _kSkewSec;
    if (s > limit || e > limit || scored > limit || sentAt > limit) return false;
    final strain = p['strain'], cover = p['covered'];
    if (strain is! double || !strain.isFinite || strain < 0 || strain > 21) return false;
    if (strain == 0 && strain.isNegative) return false;
    if (cover is! double || !cover.isFinite || cover < kHsStrainMinCover || cover > 1.0) return false;
    final hr = p['avg_hr'];
    if (hr != null && (hr is! int || hr < 30 || hr > 250)) return false;
    if (p['final'] is! bool) return false;
    return true;
  } catch (_) {
    return false;
  }
}

/// The extras for one window, or null when it must not be sent: under 80% cover,
/// no figure, a window that is not 0..24 h, one still running, a bad id.
/// Pure; shares nothing with Android. `avg_hr` is not sent (optional in v1).
Map<String, Object>? hsBuildStrainPayload({
  required String app,
  required String id,
  required int start,
  required int end,
  required double? strain,
  required double covered,
  required bool isFinal,
  required int scoredAt,
  required int now,
}) {
  if (strain == null || !strain.isFinite || !covered.isFinite) return null;
  if (covered < kHsStrainMinCover) return null;
  final p = <String, Object>{
    'v': 1,
    'app': app,
    'id': id,
    'start_ts': start,
    'end_ts': end,
    // -0.0 would read as a negative number.
    'strain': strain.clamp(0.0, 21.0) + 0.0,
    'covered': covered > 1.0 ? 1.0 : covered,
    'final': isFinal,
    'scored_at': scoredAt > now ? now : scoredAt,
    'sent_at': now,
  };
  return hsStrainPayloadValid(p, now: now) ? p : null;
}

/// Whether [strain]/[isFinal] is worth sending after [last] was. [last] is null
/// when nothing was sent yet.
bool hsStrainShouldPush({
  required double? lastStrain,
  required bool lastFinal,
  required double strain,
  required bool isFinal,
}) {
  // A final figure is the last word.
  if (lastFinal) return false;
  if (lastStrain == null) return true;
  if (isFinal) return true;
  // 9.1 - 9.0 is 0.0999999...: allow for it.
  return (strain - lastStrain).abs() >= 0.1 - 1e-9;
}

/// The figure session [id] of [app] was last sent, with its cover and whether
/// it was sent on the current strain scale (`v == kHsStrainPushScaleVersion`);
/// null when nothing was sent for these times. Pre-v145 entries are mapped onto
/// the current scale via [oldStrainToNew] so Health never shows mixed scales.
Future<({double strain, double cover, bool currentScale})?> hsSentStrain(
  String app,
  String id, {
  required int start,
  required int end,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final saved = jsonDecode(prefs.getString(kHsStrainPushPref) ?? '{}') as Map;
    ({double strain, double cover, int version})? best;
    for (final p in kHsStrainTargets[app] ?? const <String>[]) {
      final v = saved['$p|$app:$id'];
      if (v is! Map || v['st'] != start || v['e'] != end) continue;
      final s = v['s'], c = v['c'];
      final ver = (v['v'] as num?)?.toInt() ?? 0;
      if (s is num && c is num && (best == null || ver > best.version || (ver == best.version && c > best.cover))) {
        best = (strain: s.toDouble(), cover: c.toDouble(), version: ver);
      }
    }
    if (best == null) return null;
    final current = best.version == kHsStrainPushScaleVersion;
    return (
      strain: current ? best.strain : oldStrainToNew(best.strain),
      cover: best.cover,
      currentScale: current,
    );
  } catch (_) {
    return null;
  }
}

class HsStrainPush {
  HsStrainPush._();

  static const MethodChannel _channel = MethodChannel(kHsStrainChannelName);

  /// Scores windows when a pass runs without one (set from the app).
  static HsWindowScorer? scorer;

  static Future<void>? _running;
  static bool _again = false;

  /// Packages whose provider refused HS as caller: not tried again until the
  /// app restarts.
  static final Set<String> _blocked = {};

  @visibleForTesting
  static void resetForTest() {
    _blocked.clear();
    _running = null;
    _again = false;
    scorer = null;
  }

  /// A window was just scored: push what changed. Never throws, never waits.
  static void nudge(HsWindowScorer? score) {
    if (score != null) scorer = score;
    unawaited(runDefault());
  }

  /// One pass with the app's own scorer, database and channel.
  static Future<void> runDefault() async {
    try {
      // The scorer is wired only once the profile and sensor sources are loaded
      // (AppState init): until then nothing here, the post-run picture included,
      // may read heart rate or send.
      final score = scorer;
      if (score == null) return;
      // Nothing to do (and no database to open) without a sibling.
      final here = await _nativeInstalled();
      if (here.isEmpty) return;
      await run(db: await LocalDb.instance, score: score, installed: () async => here);
      // Run's post-run picture builds on the figure just sent above, so it
      // goes after it.
      await HsSynthesisPush.runDefault(installed: here);
    } catch (_) {}
  }

  /// One pass over the known windows. Runs one at a time; a request that
  /// arrives meanwhile runs once more afterwards. Never throws.
  static Future<void> run({
    required DatabaseExecutor db,
    required HsWindowScorer? score,
    int? nowSec,
    HsStrainTransport? transport,
    HsStrainInstalled? installed,
  }) {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = () async {
      try {
        do {
          _again = false;
          await _once(db, score, nowSec, transport ?? _nativePush, installed ?? _nativeInstalled);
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
    HsWindowScorer? score,
    int? nowSec,
    HsStrainTransport transport,
    HsStrainInstalled installedFn,
  ) async {
    if (score == null) return;
    // A reset in flight, or one that begins before a send or a write below,
    // makes this pass stale: the wipe took the state it would write back.
    if (ResetGate.active) return;
    final gen = ResetGate.generation;
    final now = nowSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final here = await installedFn();
    if (here.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final saved = <String, Map<String, Object?>>{
      for (final e in (jsonDecode(prefs.getString(kHsStrainPushPref) ?? '{}') as Map).entries)
        if (e.value is Map) '${e.key}': Map<String, Object?>.from(e.value as Map),
    };
    var changed = false;
    final before = saved.length;
    saved.removeWhere((_, v) => ((v['e'] as num?)?.toInt() ?? 0) < now - _kKeepSec - 86400);
    if (saved.length != before) changed = true;

    final rows = await db.query(
      'sibling_session',
      where: 'deleted = 0 AND open = 0 AND end_ts IS NOT NULL AND end_ts > ?',
      whereArgs: [now - _kLookBackSec],
    );
    // A package that failed this pass is not asked again until the next one.
    final failed = <String>{};
    for (final r in rows) {
      final app = r['app'] as String;
      final id = r['id'] as String;
      final start = r['start_ts'] as int;
      final end = r['end_ts'] as int;
      String key(String p) => '$p|$app:$id';
      final pkgs = [
        for (final p in kHsStrainTargets[app] ?? const <String>[])
          if (here.contains(p) &&
              !_blocked.contains(p) &&
              !failed.contains(p) &&
              !(saved[key(p)]?['f'] == true &&
                  saved[key(p)]?['v'] != null))
            p,
      ];
      if (pkgs.isEmpty || end <= start || end - start > _kMaxWindowSec || !_idPattern.hasMatch(id)) continue;
      // Heart rate already landed after it and it still is under 80%: never.
      if (saved['$_kSettled|$app:$id'] != null) continue;

      HsWindowScore? v;
      try {
        v = await score(start, end);
      } catch (_) {}
      if (v == null) continue;
      if (v.strain == null || v.covered < kHsStrainMinCover) {
        if (v.after) {
          saved['$_kSettled|$app:$id'] = {'e': end};
          changed = true;
        }
        continue;
      }
      final isFinal = v.after || v.covered >= _kWhole;
      final payload = hsBuildStrainPayload(
        app: app,
        id: id,
        start: start,
        end: end,
        strain: v.strain,
        covered: v.covered,
        isFinal: isFinal,
        scoredAt: now,
        now: now,
      );
      if (payload == null) continue;
      final strain = payload['strain'] as double;
      final cover = payload['covered'] as double;

      for (final p in pkgs) {
        final last = saved[key(p)];
        final staleScale = last != null && last['v'] == null;
        final lastFinal = !staleScale && last?['f'] == true;
        final lastCover = (last?['c'] as num?)?.toDouble();
        // Less heart rate than last time (pruned): what was sent stands, unless
        // this is a current-scale figure turning final. When a legacy entry's
        // raw HR shrank and the window is final (or already finalized), settle
        // it on scale 1 (`v: 1`) so subsequent passes stop re-scoring it and
        // session_synthesis_push does not resend the old figure as a v2 push.
        if (lastCover != null &&
            cover < lastCover &&
            (staleScale || !(isFinal && !lastFinal))) {
          if (staleScale && (isFinal || last['f'] == true)) {
            saved[key(p)] = {
              ...last,
              'f': true,
              'v': 1,
            };
            changed = true;
          }
          continue;
        }
        if (!hsStrainShouldPush(
          lastStrain: staleScale ? null : (last?['s'] as num?)?.toDouble(),
          lastFinal: lastFinal,
          strain: strain,
          isFinal: isFinal,
        )) {
          continue;
        }
        // A receiver called this figure malformed: not again, nor a hair's change.
        final no = saved['$_kRefused|${key(p)}'];
        if (no != null &&
            no['v'] == kHsStrainPushScaleVersion &&
            no['f'] == isFinal &&
            ((no['s'] as num?)?.toDouble() ?? -1) - strain < 0.1 - 1e-9 &&
            strain - ((no['s'] as num?)?.toDouble() ?? -1) < 0.1 - 1e-9) {
          continue;
        }
        if (ResetGate.changedSince(gen)) return;
        HsStrainResult out;
        try {
          out = await transport(p, payload);
        } catch (_) {
          out = HsStrainResult.error;
        }
        switch (out) {
          case HsStrainResult.sent:
            saved[key(p)] = {
              's': strain,
              'f': isFinal,
              'c': cover,
              'st': start,
              'e': end,
              'v': kHsStrainPushScaleVersion,
            };
            saved.remove('$_kRefused|${key(p)}');
            changed = true;
            // Persist each sent entry so a kill mid-pass never pushes it twice.
            if (!ResetGate.changedSince(gen)) {
              await prefs.setString(kHsStrainPushPref, jsonEncode(saved));
            }
          case HsStrainResult.rejectedCaller:
            _blocked.add(p);
          case HsStrainResult.rejectedPayload:
            saved['$_kRefused|${key(p)}'] = {
              's': strain,
              'f': isFinal,
              'e': end,
              'v': kHsStrainPushScaleVersion,
            };
            changed = true;
          case HsStrainResult.notInstalled:
          case HsStrainResult.error:
            failed.add(p);
        }
      }
    }
    if (changed && !ResetGate.changedSince(gen)) await prefs.setString(kHsStrainPushPref, jsonEncode(saved));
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
      final got = await _channel.invokeMethod<String>('pushStrain', {'package': pkg, 'extras': extras});
      return HsStrainResult.values.asNameMap()[got] ?? HsStrainResult.error;
    } catch (_) {
      return HsStrainResult.error;
    }
  }
}
