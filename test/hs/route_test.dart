import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/route.dart';

/// One fix a second, heading north at (seconds, m/s) stretches.
List<HsFix> track(List<(int, double)> stretches, {int fromMs = 0}) {
  var ms = fromMs, north = 0.0;
  HsFix at() => (ms: ms, lat: -36.85 + north / 111195, lng: 174.76, accuracy: 4);
  return [
    at(),
    for (final (sec, mps) in stretches)
      for (var i = 0; i < sec; i++)
        () {
          ms += 1000;
          north += mps;
          return at();
        }(),
  ];
}

void main() {
  test('distance, sprints and top speed', () {
    final m = hsMove(track([(60, 2), (5, 7), (30, 2), (4, 6), (30, 2)]));
    expect(m.metres, closeTo(240 + 35 + 24, 2));
    expect(m.sprints, 2);
    expect(m.topMps, closeTo(7, 0.1));
    expect(m.coveredMs, 129000);
  });

  test('one fast second is not a sprint; standing drift adds nothing', () {
    expect(hsMove(track([(10, 2), (1, 7), (10, 2)])).sprints, 0);
    expect(hsMove(track([(120, 0.3)])).metres, 0);
  });

  test('jumps, bad fixes and gaps are not movement', () {
    final base = track([(20, 2)]);
    final jumped = [...base]..[10] = (ms: base[10].ms, lat: base[10].lat + 0.005, lng: base[10].lng, accuracy: 4);
    expect(hsMove(jumped).metres, lessThan(40));
    expect(hsMove(jumped).sprints, 0);
    final vague = [...base]..[10] = (ms: base[10].ms, lat: base[10].lat + 0.005, lng: base[10].lng, accuracy: 80);
    expect(hsMove(vague).metres, closeTo(40, 1));
    final gap = [...track([(10, 2)]), ...track([(10, 2)], fromMs: 600000)];
    expect(hsMove(gap).coveredMs, 20000);
    expect(hsMove(gap).metres, closeTo(40, 1));
  });

  test('only the window asked for', () {
    final m = hsMove(track([(60, 2), (60, 4)]), fromMs: 60000, toMs: 121000);
    expect(m.metres, closeTo(240, 2));
    expect(hsMove(const []).metres, 0);
  });
}
