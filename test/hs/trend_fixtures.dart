// Made-up nights for the trend page tests and goldens. Not a real person's
// data: a seeded wave plus noise, ported from the mock-up kit so the goldens
// can be set beside the approved pictures. Today is pinned to 24 Nov 2026.
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;

/// The day the pictures are drawn for.
final DateTime kFixtureNow = DateTime(2026, 11, 24, 12);

T atFixtureDay<T>(T Function() body) =>
    withClock(Clock.fixed(kFixtureNow), body);

typedef _Shape = ({double mid, double amp, double drop, double s, int seed});

const Map<String, _Shape> _shapes = {
  'hrv': (mid: 60, amp: 2.5, drop: -8, s: 5, seed: 4),
  'resting_hr': (mid: 53, amp: .8, drop: 3, s: 1.6, seed: 9),
  'sleep': (mid: 428, amp: 8, drop: 0, s: 26, seed: 14),
  'readiness': (mid: 64, amp: 2, drop: -1, s: 8, seed: 22),
  'resp_rate': (mid: 14.6, amp: .08, drop: 0, s: .3, seed: 31),
};

/// The last [n] nights of [key], oldest first, ending today (24 Nov); null
/// where a night is missing. Slot 419 is today.
List<double?> fixtureNights(String key, int n, {Set<int> gaps = const {}}) {
  final m = _shapes[key]!;
  var s = m.seed * 7919;
  double r() {
    s = (s * 16807) % 2147483647;
    return s / 2147483647 - .5;
  }

  final a = <double?>[];
  for (var i = 0; i < 420; i++) {
    final b = 419 - i;
    var v =
        m.mid +
        m.amp * .55 * math.sin(i / 13 + m.seed) +
        m.s * 2.2 * r() +
        m.amp * .8 * math.sin(i / 61);
    if (b < 12) v += m.drop * (12 - b) / 12 * 1.25;
    a.add(v);
  }
  for (final g in const [16, 17, 31, 52, 53, 54, 90, 130, 131, 200, 260]) {
    a[419 - g] = null;
  }
  for (final g in gaps) {
    a[419 - g] = null;
  }
  if (key == 'sleep') a[419] = 416;
  return [for (var i = 0; i < 420; i++) 419 - i >= n ? null : a[i]];
}

/// [fixtureNights] as the repository hands them to a screen.
MetricData fixtureData(String key, int n, {Set<int> gaps = const {}}) =>
    fixtureFrom(fixtureNights(key, n, gaps: gaps), n);

/// Any 420 slots (slot 419 is today) as the repository hands them over.
MetricData fixtureFrom(List<double?> nights, int available) {
  final noon = kFixtureNow;
  return MetricData(
    series: [
      for (var i = 0; i < nights.length; i++)
        if (nights[i] != null)
          (
            t:
                DateTime(
                  noon.year,
                  noon.month,
                  noon.day - (419 - i),
                  12,
                ).millisecondsSinceEpoch ~/
                1000,
            v: nights[i]!,
          ),
    ],
    daysAvailable: available,
  );
}

/// All five measures with [n] nights each.
Map<String, MetricData> fixtureAll(int n, {Set<int> gaps = const {}}) => {
  for (final k in _shapes.keys) k: fixtureData(k, n, gaps: gaps),
};

/// [own] nights the band measured, ending today, with [imported] nights an
/// export supplied before them (a [gap] of empty days between the two). Made
/// up: the imported nights sit near [importedLevel], the band's near
/// [ownLevel], so a usual that mixes the two is plain to see. Returns the
/// repository's view of it, [MetricData.importedDays] filled.
MetricData fixtureSeam({
  required int own,
  required int imported,
  int gap = 0,
  double ownLevel = 50,
  double importedLevel = 80,
}) {
  final series = <({int t, double v})>[];
  final importedDays = <int>{};
  int stamp(int behind) =>
      DateTime(
        kFixtureNow.year,
        kFixtureNow.month,
        kFixtureNow.day - behind,
        12,
      ).millisecondsSinceEpoch ~/
      1000;
  for (var b = 0; b < own; b++) {
    series.add((t: stamp(b), v: ownLevel + 2.5 * math.sin(b / 3.0)));
  }
  for (var k = 0; k < imported; k++) {
    final b = own + gap + k;
    final t = stamp(b);
    series.add((t: t, v: importedLevel + 3 * math.sin(b / 2.0)));
    importedDays.add(t);
  }
  return MetricData(
    series: series,
    importedDays: importedDays,
    daysAvailable: own + gap + imported,
  );
}
