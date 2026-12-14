// Run by the CI "goldens" job: the trend page and list on made-up nights, at
// text 1.0 and 1.3. Today is pinned to 24 Nov 2026 so the dates and numbers
// can be set beside the approved pictures.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/trend_chart.dart' show HsTrendChart;
import 'package:openstrap_edge/hs/trend_page.dart';
import 'package:openstrap_edge/hs/trends_list.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';
import 'trend_fixtures.dart';

void main() {
  setUpAll(loadFonts);

  Future<void> shot(
    WidgetTester t,
    String name,
    Widget page, {
    double scale = 1.0,
    Future<void> Function()? after,
  }) async {
    t.view.physicalSize = const Size(360 * 2, 1500 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await atFixtureDay(() async {
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: AppState.forTesting(),
          child: ChangeNotifierProvider<ThemeController>.value(
            value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(Brightness.light),
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: page,
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      if (after != null) await after();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }

  Widget list(Map<String, MetricData> d) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [HsTrendsList(data: d)],
      ),
    ),
  );

  for (final scale in const [1.0, 1.3]) {
    final tag = scale == 1.0 ? '' : '_x13';
    final all = fixtureAll(90);

    for (final key in const [
      'hrv',
      'resting_hr',
      'sleep',
      'readiness',
      'resp_rate',
    ]) {
      testWidgets(
        'trend $key 90 nights, text $scale',
        (t) => shot(
          t,
          'trend_${key}_90$tag',
          HsTrendPage(metricKey: key, data: all),
          scale: scale,
        ),
      );
    }

    testWidgets(
      'trend hrv 11 nights, text $scale',
      (t) => shot(
        t,
        'trend_hrv_11$tag',
        HsTrendPage(metricKey: 'hrv', data: fixtureAll(11)),
        scale: scale,
      ),
    );

    testWidgets(
      'trend hrv 1Y locked, text $scale',
      (t) => shot(
        t,
        'trend_hrv_1y_locked$tag',
        HsTrendPage(metricKey: 'hrv', data: fixtureAll(120)),
        scale: scale,
        after: () async {
          await t.tap(find.text('1Y'));
          await t.pump();
        },
      ),
    );

    testWidgets(
      'trend hrv 1Y filled, text $scale',
      (t) => shot(
        t,
        'trend_hrv_1y$tag',
        HsTrendPage(metricKey: 'hrv', data: fixtureAll(420)),
        scale: scale,
        after: () async {
          await t.tap(find.text('1Y'));
          await t.pump();
        },
      ),
    );

    testWidgets(
      'trend hrv a gap this week, text $scale',
      (t) => shot(
        t,
        'trend_hrv_gap$tag',
        HsTrendPage(
          metricKey: 'hrv',
          data: {
            'hrv': fixtureData('hrv', 90, gaps: {3, 4, 5}),
          },
        ),
        scale: scale,
      ),
    );

    testWidgets(
      'trend hrv dragged to an earlier night, text $scale',
      (t) => shot(
        t,
        'trend_hrv_drag$tag',
        HsTrendPage(metricKey: 'hrv', data: all),
        scale: scale,
        after: () async {
          final tl = t.getTopLeft(find.byType(HsTrendChart));
          await t.tapAt(tl + const Offset(120, 100));
          await t.pump();
        },
      ),
    );

    testWidgets(
      'trend how this is worked out, text $scale',
      (t) => shot(
        t,
        'trend_how_hrv$tag',
        HsTrendPage(metricKey: 'hrv', data: all),
        scale: scale,
        after: () async {
          await t.tap(find.text('How this is worked out'));
          await t.pump();
          await t.pump(const Duration(milliseconds: 500));
        },
      ),
    );

    testWidgets(
      'trend all the detail, text $scale',
      (t) => shot(
        t,
        'trend_detail_hrv$tag',
        HsTrendPage(metricKey: 'hrv', data: all),
        scale: scale,
        after: () async {
          await t.tap(find.text('All the detail'));
          await t.pump();
          await t.pump(const Duration(milliseconds: 500));
        },
      ),
    );

    testWidgets(
      'trend recovery with no nights keeps its links, text $scale',
      (t) => shot(
        t,
        'trend_readiness_empty$tag',
        HsTrendPage(
          metricKey: 'readiness',
          data: {'readiness': const MetricData()},
        ),
        scale: scale,
      ),
    );

    testWidgets(
      'trends list, text $scale',
      (t) => shot(t, 'trends_list$tag', list(all), scale: scale),
    );
  }
}
