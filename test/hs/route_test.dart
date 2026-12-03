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
    expect(m.metres, closeTo(240 + 35 + 24, 8));
    expect(m.sprints, 2);
    expect(m.topMps, closeTo(7, 0.1));
    expect(m.coveredMs, 129000);
  });

  test('one fast second is not a sprint', () {
    expect(hsMove(track([(10, 2), (1, 7), (10, 2)])).sprints, 0);
  });

  test('ten minutes of wobble while stood is no distance and no sprint', () {
    final m = hsMove([
      for (var i = 0; i < 600; i++)
        (
          ms: i * 1000,
          lat: -36.85 + ((i * 7 % 13) - 6) / 2 / 111195,
          lng: 174.76 + ((i * 5 % 11) - 5) * 0.4 / 89000,
          accuracy: 8.0,
        ),
    ]);
    expect(m.metres, lessThan(20));
    expect(m.sprints, 0);
  });

  test('one stray fix makes no sprint and no top speed', () {
    final b = track([(30, 2)]);
    final stray = [...b]..[15] = (ms: b[15].ms, lat: b[15].lat + 8 / 111195, lng: b[15].lng, accuracy: 8);
    expect(hsMove(stray).sprints, 0);
    expect(hsMove(stray).topMps, closeTo(2, 0.5));
  });

  test('a fix every five seconds: one fast step is not a sprint, several are', () {
    List<HsFix> slow(List<(int, double)> s) => [for (final f in track(s)) if (f.ms % 5000 == 0) f];
    expect(hsMove(slow([(20, 2), (5, 7), (20, 2)])).sprints, 0);
    expect(hsMove(slow([(20, 2), (20, 7), (20, 2)])).sprints, 1);
    expect(hsMove(slow([(60, 2)])).sparse, isTrue);
    expect(hsMove(track([(60, 2)])).sparse, isFalse);
  });

  test('ten fixes a second reads like one', () {
    final tenth = [
      for (var i = 0; i < 600; i++)
        (ms: i * 100, lat: -36.85 + (i * 0.2 + (i % 3 - 1) * 0.8) / 111195, lng: 174.76, accuracy: 4.0),
    ];
    final m = hsMove(tenth);
    expect(m.metres, closeTo(120, 10));
    expect(m.sprints, 0);
    expect(m.topMps, lessThan(3));
  });

  test('jumps, bad fixes and gaps are not movement', () {
    final base = track([(20, 2)]);
    final jumped = [...base]..[10] = (ms: base[10].ms, lat: base[10].lat + 0.005, lng: base[10].lng, accuracy: 4);
    expect(hsMove(jumped).metres, lessThan(41));
    expect(hsMove(jumped).sprints, 0);
    final vague = [...base]..[10] = (ms: base[10].ms, lat: base[10].lat + 0.005, lng: base[10].lng, accuracy: 80);
    expect(hsMove(vague).metres, closeTo(40, 8));
    final gap = [...track([(10, 2)]), ...track([(10, 2)], fromMs: 600000)];
    expect(hsMove(gap).coveredMs, 20000);
    expect(hsMove(gap).metres, closeTo(40, 12));
  });

  test('only the window asked for', () {
    final m = hsMove(track([(60, 2), (60, 4)]), fromMs: 60000, toMs: 121000);
    expect(m.metres, closeTo(240, 8));
    expect(hsMove(const []).metres, 0);
  });
}
