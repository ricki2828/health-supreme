import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overnight_nights.dart';
import 'package:openstrap_edge/hs/overnight_policy.dart';

/// Synthetic: an hour awake at 72, eight hours near 52, an hour awake at 75.
/// Beats alternate 1130/1170 ms, so RMSSD is exactly 40.
List<HrSample> night(int from) => [
  for (var i = 0; i < 10 * 3600; i++)
    if (i < 3600)
      HrSample(from + i, 72)
    else if (i < 9 * 3600)
      HrSample(from + i, i ~/ 3600 == 4 ? 48 : 52, [i.isEven ? 1130 : 1170])
    else
      HrSample(from + i, 75),
];

void main() {
  final from = DateTime(2026, 12, 3, 22).millisecondsSinceEpoch ~/ 1000;

  HrOnlyNight? read(List<HrSample> samples) {
    final (a, b) = overnightSpan('2026-12-04', OvernightWindow.fallback);
    return hrOnlyNightFrom(samples, fromSec: a, toSec: b);
  }

  test('finds the dip, its resting rate, HRV and coverage', () {
    final n = read(night(from))!;
    expect(n.onsetSec, closeTo(from + 3600, 300));
    expect(n.offsetSec, closeTo(from + 9 * 3600, 300));
    expect((n.offsetSec - n.onsetSec) / 60, closeTo(480, 10));
    expect(n.rhr, 48);
    expect(n.hrvMs, closeTo(40, 0.5));
    // Ten of the window's thirteen hours.
    expect(n.coveragePct, closeTo(76.9, 0.2));
  });

  test('missing seconds lower the coverage', () {
    final thin = [
      for (final s in night(from))
        if (s.sec % 2 == 0) s,
    ];
    expect(read(thin)!.coveragePct, closeTo(38.5, 1));
  });

  test('a two-hour dropout stays one night and counts as missing', () {
    final holed = [
      for (final s in night(from))
        if (s.sec < from + 4 * 3600 || s.sec >= from + 6 * 3600) s,
    ];
    final n = read(holed)!;
    expect(n.onsetSec, closeTo(from + 3600, 300));
    expect(n.offsetSec, closeTo(from + 9 * 3600, 300));
    expect(n.coveragePct, closeTo(61.5, 1));
    expect(n.sendable, isTrue);
  });

  test('a night mostly missing is not sendable', () {
    final thin = [
      for (final s in night(from))
        if (s.sec % 2 == 0) s,
    ];
    expect(read(thin)!.sendable, isFalse);
  });

  test('a short night is not sendable however well covered', () {
    const n = HrOnlyNight(
      onsetSec: 0,
      offsetSec: 3 * 3600 - 1,
      rhr: 50,
      hrvMs: null,
      coveragePct: 90,
    );
    expect(n.sendable, isFalse);
  });

  test('a flat record and an empty one are not nights', () {
    final flat = [for (var i = 0; i < 6 * 3600; i++) HrSample(from + i, 70)];
    expect(read(flat), isNull);
    expect(read(const []), isNull);
  });

  test('the store files evening and morning under the wake date', () async {
    final dir = await Directory.systemTemp.createTemp('hs_overnight');
    addTearDown(() => dir.delete(recursive: true));
    final store = OvernightStore(dir);
    await store.add(night(from));
    File('${dir.path}/hr-2026-12-04.jsonl').writeAsStringSync(
      '\n[123,',
      mode: FileMode.append,
    );
    expect((await store.read('2026-12-04')).length, 10 * 3600);
    expect((await store.night('2026-12-04', OvernightWindow.fallback))!.rhr, 48);
    expect(
      await store.night('2026-12-03', OvernightWindow.fallback),
      isNull,
    );
  });
}
