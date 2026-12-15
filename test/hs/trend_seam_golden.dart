// Run by the CI "goldens" job: the trend page where made-up imported nights
// (another vendor's export) meet made-up nights the band measured, at text 1.0
// and 1.3. Today is pinned to 24 Nov 2026. Imported nights sit near 80 and the
// band's near 50, so a usual that mixed them would be plain to see.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/trend_page.dart';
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

  for (final scale in const [1.0, 1.3]) {
    final tag = scale == 1.0 ? '' : '_x13';
    for (final range in const ['90D', 'ALL']) {
      testWidgets(
        'seam, resting HR, $range, text $scale',
        (t) => shot(
          t,
          'trend_seam_${range.toLowerCase()}$tag',
          HsTrendPage(
            metricKey: 'resting_hr',
            data: {'resting_hr': fixtureSeam(own: 60, imported: 60)},
          ),
          scale: scale,
          after: () async {
            await t.tap(find.text(range));
            await t.pump();
          },
        ),
      );
    }
  }
}
