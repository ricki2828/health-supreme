// What a GPS track says about a stretch of a session: distance, sprints and top
// speed. Coordinates stay on the phone; nothing here stores or sends them.
library;

import 'dart:math' as math;

/// One GPS fix. [accuracy] is the horizontal error in metres, when known.
typedef HsFix = ({int ms, double lat, double lng, double? accuracy});

/// A sprint is at least [kHsSprintMps] held for [kHsSprintMs].
const double kHsSprintMps = 5.5; // 19.8 km/h
const int kHsSprintMs = 2000;

/// Fixes worse than this are dropped.
const double _maxErrorM = 20;

/// Faster than this is a GPS jump, slower than [_minMps] is drift while stood.
const double _maxMps = 11, _minMps = 0.5;

/// Fixes further apart than this are a gap: nothing is assumed in between.
const int _gapMs = 5000;

class HsMove {
  const HsMove({required this.metres, required this.sprints, required this.topMps, required this.coveredMs});
  final double metres, topMps;
  final int sprints;

  /// Time the track actually covers.
  final int coveredMs;
}

double _metres(HsFix a, HsFix b) {
  const r = 6371000.0, d = math.pi / 180;
  final x = (b.lng - a.lng) * d * math.cos((a.lat + b.lat) * d / 2), y = (b.lat - a.lat) * d;
  return math.sqrt(x * x + y * y) * r;
}

/// The fixes within [fromMs, toMs), which must be in time order.
HsMove hsMove(Iterable<HsFix> fixes, {int fromMs = 0, int toMs = 1 << 62}) {
  var metres = 0.0, top = 0.0, covered = 0, fast = 0, sprints = 0;
  var counted = false;
  HsFix? last;
  for (final f in fixes) {
    if (f.ms < fromMs || f.ms >= toMs) continue;
    if ((f.accuracy ?? 0) > _maxErrorM) continue;
    final a = last;
    if (a != null && f.ms <= a.ms) continue;
    last = f;
    if (a == null) continue;
    final ms = f.ms - a.ms, m = _metres(a, f), mps = m / (ms / 1000);
    if (ms > _gapMs || mps > _maxMps) {
      fast = 0;
      counted = false;
      continue;
    }
    covered += ms;
    if (mps >= _minMps) metres += m;
    if (mps > top) top = mps;
    if (mps >= kHsSprintMps) {
      fast += ms;
      if (!counted && fast >= kHsSprintMs) {
        sprints++;
        counted = true;
      }
    } else {
      fast = 0;
      counted = false;
    }
  }
  return HsMove(metres: metres, sprints: sprints, topMps: top, coveredMs: covered);
}
