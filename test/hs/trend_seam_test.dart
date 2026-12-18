// The trend page at the seam between nights a band measured and nights an
// export supplied (WHOOP import PR 2). Made-up nights only. The usual, the
// average and the line of the band's own nights are worked out from those
// nights alone; an import's nights are drawn as their own stretch, with no
// usual, and the seam between them is named.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/trend_measure.dart';
import 'package:openstrap_edge/hs/trend_rule.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart' show denseDays;
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;

import 'trend_fixtures.dart';

class _Repo extends LocalRepository {
  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => {
    'points': [
      {'t': 1000, 'v': 50},
      {'t': 2000, 'v': 80},
    ],
    'imported_days': [2000],
  };

  @override
  Future<List<String>> availableDays() async => ['a', 'b'];

  @override
  Future<Map<String, dynamic>> getDayHeart(String date) async => {};

  @override
  Future<Map<String, dynamic>> getInsights() async => {};

  @override
  Future<Map<String, dynamic>> getJournalInsights({
    String range = '90d',
  }) async => {};
}

void main() {
  test('MetricData.load carries the imported days from the chart', () async {
    final d = await MetricData.load(_Repo(), 'resting_hr');
    expect(d.importedDays, {2000});
  });

  HsTrendView view(MetricData d, int days) =>
      atFixtureDay(() => HsTrendView(HsMeasure.of('resting_hr'), d, days));

  List<double?> only(MetricData d, {required bool imported}) => atFixtureDay(
    () => denseDays([
      for (final p in d.series)
        if (d.importedDays.contains(p.t) == imported) p,
    ], 120),
  );

  test('no import: the line, the band and the seams are what they were', () {
    final d = fixtureData('resting_hr', 90);
    final v = view(d, 90);
    final full = atFixtureDay(() => denseDays(d.series, 90));
    final want = trendReadings(full, from: 0, step: trendStepFor('resting_hr'));
    expect(v.line, [for (final r in want) r.headline]);
    expect(
      [for (final b in v.bands) b?.lo],
      [for (final r in want) r.usual?.lo],
    );
    expect(
      [for (final b in v.bands) b?.hi],
      [for (final r in want) r.usual?.hi],
    );
    expect(v.seams, isEmpty);
    expect(v.imported.any((x) => x), isFalse);
  });

  test('the band of the band\'s own nights never reads an imported night', () {
    final d = fixtureSeam(own: 60, imported: 60);
    final v = view(d, 120);
    final ownOnly = only(d, imported: false);
    final want = trendReadings(
      ownOnly,
      from: 0,
      step: trendStepFor('resting_hr'),
    );
    for (var i = 60; i < 120; i++) {
      expect(v.bands[i]?.lo, want[i].usual?.lo, reason: 'slot $i');
      expect(v.bands[i]?.hi, want[i].usual?.hi, reason: 'slot $i');
      expect(v.line[i], want[i].headline, reason: 'slot $i');
    }
    // It exists by the end, and sits among the band's own nights (about 50),
    // nowhere near the imported ones (about 80).
    expect(v.bands.last, isNotNull);
    for (final b in v.bands.skip(60)) {
      if (b != null) expect(b.hi, lessThan(60));
    }
    // Straight after the seam there is no average yet, not one blended from
    // the nights before it.
    for (var i = 60; i < 60 + kTrendHeadlineMin - 1; i++) {
      expect(v.line[i], isNull, reason: 'slot $i');
    }
  });

  test('imported nights get a line of their own and no usual', () {
    final d = fixtureSeam(own: 60, imported: 60);
    final v = view(d, 120);
    final want = trendReadings(
      only(d, imported: true),
      from: 0,
      step: trendStepFor('resting_hr'),
    );
    for (var i = 0; i < 60; i++) {
      expect(v.bands[i], isNull, reason: 'slot $i');
      expect(v.line[i], want[i].headline, reason: 'slot $i');
      expect(v.imported[i], isTrue, reason: 'slot $i');
    }
    expect(v.line[10], isNotNull);
    expect(v.imported.skip(60).any((x) => x), isFalse);
  });

  test('the seam is the first night of the band, across a gap too', () {
    expect(view(fixtureSeam(own: 60, imported: 60), 120).seams, [60]);
    final gapped = fixtureSeam(own: 40, imported: 40, gap: 6);
    expect(view(gapped, 90).seams, [90 - 40]);
  });

  test('a range that holds only the band\'s nights shows no seam but keeps '
      'the band clean', () {
    final d = fixtureSeam(own: 60, imported: 60);
    final v = view(d, 30);
    expect(v.seams, isEmpty);
    expect(v.imported.any((x) => x), isFalse);
    final want = trendReadings(
      only(d, imported: false),
      from: 90,
      step: trendStepFor('resting_hr'),
    );
    for (var i = 0; i < 30; i++) {
      expect(v.bands[i]?.lo, want[i].usual?.lo, reason: 'slot $i');
      expect(v.bands[i]?.hi, want[i].usual?.hi, reason: 'slot $i');
    }
  });

  test('the verdict at the end reads the band\'s own usual', () {
    final v = view(fixtureSeam(own: 60, imported: 60), 120);
    expect(v.now.usual, isNotNull);
    expect(v.now.usual!.hi, lessThan(60));
    expect(v.now.side, TrendSide.inside);
  });

  test('the 90-night average runs over imported nights too, each source on '
      'its own', () {
    final d = fixtureSeam(own: 60, imported: 60);
    final v = view(d, 120);
    final imp = hsMovingAverage(only(d, imported: true));
    final own = hsMovingAverage(only(d, imported: false));
    expect(v.avg90.length, 120);
    // The import's stretch (slots 0-59) is drawn: not the null the band's
    // own series gives there.
    for (var i = 0; i < 60; i++) {
      expect(v.avg90[i], imp[i], reason: 'slot $i');
    }
    expect(v.avg90[59], isNotNull);
    expect(v.avg90[59]!, closeTo(80, 8));
    // The band's stretch reads its own nights only, never the import's.
    for (var i = 60; i < 120; i++) {
      expect(v.avg90[i], own[i], reason: 'slot $i');
    }
    expect(v.avg90.last!, lessThan(60));
  });
  test('90 nights of warm-up never cross the seam: a short view over it keeps '
      'each source on its own nights', () {
    final d = fixtureSeam(own: 100, imported: 100);
    final long = atFixtureDay(
      () => HsTrendView(HsMeasure.of('resting_hr'), d, 200),
    );
    final short = view(d, 40); // the last 40 nights: all the band's own
    final ownAll = atFixtureDay(
      () => denseDays([
        for (final p in d.series)
          if (!d.importedDays.contains(p.t)) p,
      ], 200),
    );
    final want = hsMovingAverage(ownAll);
    for (var i = 0; i < 40; i++) {
      expect(short.avg90[i], want[160 + i], reason: 'slot $i');
      expect(short.avg90[i], long.avg90[160 + i], reason: 'slot $i');
    }
    // Over the seam itself (view of 120 reaches back into the import).
    final across = view(d, 120);
    final impAll = hsMovingAverage(
      atFixtureDay(
        () => denseDays([
          for (final p in d.series)
            if (d.importedDays.contains(p.t)) p,
        ], 200),
      ),
    );
    expect(across.seams, [20]);
    expect(
      across.avg90[19],
      impAll[99],
    ); // last import night, import nights only
    // The first own nights have too few of their own readings to draw: the
    // import's nights, 90-night warm-up or not, are never borrowed.
    for (var k = 20; k < 29; k++) {
      expect(across.avg90[k], isNull, reason: 'slot $k');
    }
    expect(across.avg90[29], want[109]);
    expect(across.avg90[29]!, lessThan(60));
    expect(across.avg90[19]!, closeTo(80, 8));
  });
}
