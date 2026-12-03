import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/match.dart';

/// Heart rate from (minutes, bpm) stretches, one reading a second.
List<HsBeat> beats(List<(int, int)> stretches, {int from = 1000000}) {
  var t = from;
  return [
    for (final (min, hr) in stretches)
      for (var i = 0; i < min * 60; i++) (sec: t++, hr: hr + (i % 7) - 3),
  ];
}

const match = [(12, 118), (5, 95), (15, 165), (2, 125), (15, 162), (8, 110), (15, 160), (2, 128), (15, 158), (6, 105)];

void main() {
  test('finds the four quarters after a warm-up', () {
    final b = beats(match);
    final m = hsFindQuarters(b)!;
    // Q1 starts after 17 minutes, Q3 after 17 + 15 + 2 + 15 + 8.
    expect(m.quarters, hasLength(4));
    for (final (i, min) in [(0, 17), (1, 34), (2, 57), (3, 74)]) {
      expect(m.quarters[i].start - b.first.sec, closeTo(min * 60, 60), reason: 'Q${i + 1}');
    }
    expect(m.contrast, greaterThan(30));
    expect(m.recoveryBpm, greaterThan(30));
  });

  test('steady work has no quarters', () {
    expect(hsFindQuarters(beats([(100, 140)])), isNull);
    expect(hsFindQuarters(beats([(30, 160)])), isNull);
    expect(hsFindQuarters(const []), isNull);
  });

  test('training with rests is not a match', () {
    // Interval drills, and rolling substitutions.
    expect(hsFindQuarters(beats([for (var i = 0; i < 14; i++) ...[(5, 165), (2, 118)]])), isNull);
    expect(hsFindQuarters(beats([for (var i = 0; i < 9; i++) ...[(8, 162), (4, 118)]])), isNull);
    // One water break in a long steady session.
    expect(hsFindQuarters(beats([(45, 155), (10, 105), (45, 155)])), isNull);
  });

  test('a short break with no heart rate does not count', () {
    final b = beats(match);
    final from = b.first.sec + 32 * 60, to = from + 2 * 60;
    expect(hsFindQuarters([for (final x in b) if (x.sec < from || x.sec >= to) x]), isNull);
  });

  test('stats and zones; unknown zones stay unknown', () {
    final b = beats([(1, 100), (1, 180)]);
    final s = hsStats(b, [90, 120, 140, 160, 175]);
    expect(s.avg, closeTo(140, 1));
    expect(s.peak, 183);
    expect(s.zoneSecs![0], 60);
    expect(s.z45Sec, 60);
    expect(hsStats(b, null).zoneSecs, isNull);
    expect(hsStats(const [], [90, 120, 140, 160, 175]).avg, isNull);
  });
}
