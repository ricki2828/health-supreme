// Heart-rate zone minutes sent to the server for Health Age: other workouts,
// and Run / Gym windows the strap measured. Only to a server that says it takes
// them. The values are health data: nothing here is logged.
library;

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'detection_gate.dart';
import 'upload_queue.dart';

/// Minutes in zones 1-5 over a window; [estimated] when the app's own scale was
/// used, [covered] the share with heart rate, [after] whether any lands later.
typedef HsWindowZones = ({Map<String, double> zoneMin, bool estimated, double covered, bool after});

/// Null under 80% cover, or with no scale to bin with.
typedef HsWindowZoner = Future<HsWindowZones?> Function(int start, int end, List<int>? bounds);

/// Set once the repository exists.
HsWindowZoner? hsZoner;

const String kHsZonesSentPref = 'hs_zones_sent';

/// Percent of 208 - 0.7 x age: the lower edges of zones 2-5.
List<int> hsFallbackBounds(num age) {
  final max = 208 - 0.7 * age;
  return [for (final p in const [0.6, 0.7, 0.8, 0.9]) (max * p).ceil()];
}

/// [seconds] is what each reading of [bpm] stands for. Rounded down to a tenth
/// of a minute, so the total never exceeds the session.
Map<String, double> hsZoneMinutes(List<int> bpm, List<int> seconds, List<int> bounds) {
  final secs = List<int>.filled(5, 0);
  for (var i = 0; i < bpm.length && i < seconds.length; i++) {
    secs[bounds.where((b) => bpm[i] >= b).length] += seconds[i];
  }
  return {for (var z = 0; z < 5; z++) 'z${z + 1}': (secs[z] / 6).floor() / 10};
}

class HsZones {
  HsZones({this.zoner, this.now = DateTime.now, this.sending});

  /// Whether "Send workouts" is on.
  final bool Function()? sending;
  final HsWindowZoner? zoner;
  final DateTime Function() now;

  /// From the last overlay reply, and never saved: a rolled-back server rejects
  /// an upload that carries zones. Null until a reply has been seen.
  bool? cap;
  bool get allowed => cap == true;

  /// What the queue asks: null (wait) until the overlay has answered and the
  /// repository that bins heart rate exists.
  bool? get usable => sending?.call() == false
      ? false
      : (cap == false || (zoner ?? hsZoner) != null ? cap : null);

  Future<void> clearLedger() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kHsZonesSentPref);
  }

  List<int>? _bounds;
  bool _boundsEstimated = true;

  void see(Object? reply) {
    // An overlay reply with no caps is a server from before them.
    if (reply is! Map || reply['v'] != 1) return;
    final caps = reply['caps'];
    final was = cap;
    cap = caps is Map && caps['activity_zones'] == true;
    // Sent while it did not take them, or dropped: send every window again.
    if (was == false && cap == true) unawaited(clearLedger().catchError((_) {}));
    final scale = reply['zone_scale'];
    final b = scale is Map ? scale['bounds'] : null;
    _bounds = b is List && b.length == 4 && b.every((x) => x is int && x >= 60 && x <= 230)
        ? List<int>.from(b)
        : null;
    final edges = _bounds;
    if (edges != null && [for (var i = 1; i < 4; i++) edges[i] <= edges[i - 1]].contains(true)) {
      _bounds = null;
    }
    _boundsEstimated = _bounds == null || (scale as Map)['estimated'] == true;
  }

  void forget() {
    cap = null;
    _bounds = null;
    _boundsEstimated = true;
  }

  Future<HsWindowZones?> _look(int start, int end) async {
    if (!allowed || sending?.call() == false) return null;
    try {
      final got = await (zoner ?? hsZoner)?.call(start, end, _bounds);
      // The switch may have gone off while the heart rate was being read.
      return sending?.call() == false ? null : got;
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?> _wire(HsWindowZones z) =>
      {'zone_min': z.zoneMin, 'zones_estimated': z.estimated || _boundsEstimated};

  /// The extra keys of an activity upload; empty when there is nothing to say.
  Future<Map<String, Object?>> fields(int start, int end) async {
    final z = await _look(start, end);
    return z == null ? const {} : _wire(z);
  }

  /// Run / Gym windows the strap measured. A window is sent again while more of
  /// it is still arriving (the server replaces on the same times).
  Future<void> collectWindows(HsUploadQueue queue, List<HsRecorded> sessions) async {
    if (!allowed || sending?.call() == false || sessions.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final sent = <String, Map<String, Object?>>{
      for (final e in (jsonDecode(prefs.getString(kHsZonesSentPref) ?? '{}') as Map).entries)
        '${e.key}': Map<String, Object?>.from(e.value as Map),
    };
    final nowSec = now().millisecondsSinceEpoch ~/ 1000;
    String iso(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000, isUtc: true).toIso8601String();
    final oldest = nowSec - 32 * 86400;
    var changed = false;
    for (final s in sessions) {
      // Older than the ledger keeps: it would go again on every pass.
      if (s.start < oldest) continue;
      final key = '${s.start}-${s.end}';
      final had = sent[key];
      if (s.end > nowSec - 600 || had?['f'] == true) continue;
      final z = await _look(s.start, s.end);
      if (z == null) continue;
      if (had == null || z.covered > (had['c'] as num)) {
        if (!await queue.addZones(key, {'start': iso(s.start), 'end': iso(s.end), ..._wire(z)})) break;
      }
      sent[key] = {'c': z.covered, 'f': z.after || z.covered >= 0.98};
      changed = true;
    }
    if (!changed) return;
    sent.removeWhere((k, _) => (int.tryParse(k.split('-').first) ?? 0) < oldest);
    await prefs.setString(kHsZonesSentPref, jsonEncode(sent));
  }
}
