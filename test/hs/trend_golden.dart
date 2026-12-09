// Run by the CI "goldens" job: the trend page on synthetic nights only.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/trend_chart.dart' show HsTrendChart;
import 'package:openstrap_edge/hs/trend_page.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';

/// [nights] days ending today; [gaps] are days back with no reading.
MetricData fixture(int nights, {Set<int> gaps = const {}, bool band = true}) {
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  final pts = <({int t, double v})>[
    for (var k = nights - 1; k >= 0; k--)
      if (!gaps.contains(k))
        (
          t: noon.subtract(Duration(days: k)).millisecondsSinceEpoch ~/ 1000,
          v:
              60 +
              9 * math.sin((nights - k) / 4.0) +
              ((nights - k) * 7 % 5 - 2) -
              (k < 4 ? 4 : 0),
        ),
  ];
  return MetricData(
    series: pts,
    daysAvailable: nights,
    baselines: band
        ? {
            'hrv': {'baseline': 61.0, 'spread': 6.0, 'n_valid': nights},
          }
        : null,
  );
}

void main() {
  setUpAll(loadFonts);

  Future<void> shot(
    WidgetTester t,
    String name,
    MetricData d, {
    double scale = 1.0,
    bool still = false,
    Future<void> Function()? after,
  }) async {
    t.view.physicalSize = const Size(360 * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: still,
          ),
          child: child!,
        ),
        home: HsTrendPage(data: d),
      ),
    );
    // The pulse never settles, so pump a fixed time, never pumpAndSettle.
    await t.pump(const Duration(milliseconds: 1300));
    if (after != null) await after();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets(
    'trend 30 nights',
    (t) => shot(t, 'trend', fixture(120, gaps: {9, 10, 11, 40})),
  );
  testWidgets(
    'trend x13',
    (t) =>
        shot(t, 'trend_x13', fixture(120, gaps: {9, 10, 11, 40}), scale: 1.3),
  );
  testWidgets(
    'trend still',
    (t) => shot(
      t,
      'trend_still',
      fixture(120, gaps: {9, 10, 11, 40}),
      still: true,
    ),
  );
  testWidgets(
    'trend under 14 nights: no band',
    (t) => shot(t, 'trend_short', fixture(9, band: false), still: true),
  );
  testWidgets(
    'trend scrubbed to a past night',
    (t) => shot(
      t,
      'trend_scrub',
      fixture(120, gaps: {9, 10, 11, 40}),
      still: true,
      after: () async {
        final tl = t.getTopLeft(find.byType(HsTrendChart));
        await t.tapAt(tl + const Offset(120, 100));
        await t.pump(const Duration(milliseconds: 100));
      },
    ),
  );
}
