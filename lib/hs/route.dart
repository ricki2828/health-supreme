// What a GPS track says about a stretch of a session: distance, sprints and top
// speed. Coordinates stay on the phone; nothing here stores or sends them.
library;

import 'dart:math' as math;

/// One GPS fix. [accuracy] is the horizontal error in metres, when known.
typedef HsFix = ({int ms, double lat, double lng, double? accuracy});

/// A sprint: speed averaged over [kHsSpeedSpanMs] is at least [kHsSprintMps],
/// on two fixes running. Top speed is held to the same two, so one stray fix
/// makes neither.
const double kHsSprintMps = 5.5; // 19.8 km/h
const int kHsSpeedSpanMs = 2000;

/// Fixes worse than this are dropped.
const double _maxErrorM = 20;

/// A step faster than this is a GPS jump.
const double _maxMps = 11;

/// Distance is added only once the track has moved this far, so the wobble of
/// someone standing still adds nothing.
const double _moveM = 5;

/// Fixes further apart than this are a gap: nothing is assumed in between.
const int _gapMs = 5000;

class HsMove {
  const HsMove({
    required this.metres,
    required this.sprints,
    required this.topMps,
    required this.coveredMs,
    this.sparse = false,
  });

  /// Fixes more than 1.5 s apart on average.
  final bool sparse;
  final double metres, topMps;
  final int sprints;

  /// Time the track actually covers.
  final int coveredMs;
}

double _metres(HsFix a, HsFix b) {
  const r = 6371000.0, d = math.pi / 180;
  final x = (b.lng - a.lng) * d * math.cos((a.lat + b.lat) * d / 2),
      y = (b.lat - a.lat) * d;
  return math.sqrt(x * x + y * y) * r;
}

HsFix _mean(List<HsFix> f) => (
  ms: f.fold(0, (a, b) => a + b.ms) ~/ f.length,
  lat: f.fold(0.0, (a, b) => a + b.lat) / f.length,
  lng: f.fold(0.0, (a, b) => a + b.lng) / f.length,
  // Of the fixes that say; a missing figure is not a perfect one.
  accuracy: f.every((x) => x.accuracy == null)
      ? null
      : f.fold(0.0, (a, b) => a + (b.accuracy ?? 0)) /
            f.where((x) => x.accuracy != null).length,
);

/// Unbroken stretches of the window, at most one fix a second.
List<List<HsFix>> _stretches(Iterable<HsFix> fixes, int fromMs, int toMs) {
  final seconds = <HsFix>[];
  var second = <HsFix>[];
  for (final f in fixes) {
    if (f.ms < fromMs || f.ms >= toMs || (f.accuracy ?? 0) > _maxErrorM)
      continue;
    if (second.isNotEmpty && f.ms ~/ 1000 != second.first.ms ~/ 1000) {
      seconds.add(_mean(second));
      second = [];
    }
    if (second.isEmpty || f.ms > second.last.ms) second.add(f);
  }
  if (second.isNotEmpty) seconds.add(_mean(second));
  final out = <List<HsFix>>[];
  for (final f in seconds) {
    final a = out.isEmpty ? null : out.last.last;
    if (a == null ||
        f.ms - a.ms > _gapMs ||
        _metres(a, f) / ((f.ms - a.ms) / 1000) > _maxMps) {
      out.add([f]);
    } else {
      out.last.add(f);
    }
  }
  return out;
}

/// The fixes within [fromMs, toMs), which must be in time order.
HsMove hsMove(Iterable<HsFix> fixes, {int fromMs = 0, int toMs = 1 << 62}) {
  var metres = 0.0, top = 0.0, covered = 0, sprints = 0, steps = 0;
  for (final s in _stretches(fixes, fromMs, toMs)) {
    covered += s.last.ms - s.first.ms;
    steps += s.length - 1;
    // Distance: lightly smoothed positions, counted in moves of [_moveM].
    var anchor = s.first;
    for (var i = 1; i < s.length; i++) {
      final p = i + 1 < s.length ? _mean([s[i - 1], s[i], s[i + 1]]) : s[i];
      final m = _metres(anchor, p);
      // A vaguer fix has to move further before it counts.
      if (m >= math.max(_moveM, (s[i].accuracy ?? 0) / 2)) {
        metres += m;
        anchor = p;
      }
    }
    // Speed: straight line back at least the span.
    var j = 0, fast = 0;
    double? before;
    for (var i = 1; i < s.length; i++) {
      while (j + 1 < i && s[i].ms - s[j + 1].ms >= kHsSpeedSpanMs) {
        j++;
      }
      if (s[i].ms - s[j].ms < kHsSpeedSpanMs) continue;
      final mps = _metres(s[j], s[i]) / ((s[i].ms - s[j].ms) / 1000);
      if (before != null) top = math.max(top, math.min(before, mps));
      before = mps;
      fast = mps >= kHsSprintMps ? fast + 1 : 0;
      if (fast == 2) sprints++;
    }
  }
  return HsMove(
    metres: metres,
    sprints: sprints,
    topMps: top,
    coveredMs: covered,
    sparse: steps > 0 && covered / steps > 1500,
  );
}
