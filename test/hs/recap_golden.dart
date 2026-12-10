// Run by the CI "goldens" job: the weekly recap on synthetic weeks only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/recap_screen.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';
import 'recap_fixtures.dart';

void main() {
  setUpAll(loadFonts);

  Future<void> shot(
    WidgetTester t,
    String name, {
    int page = 0,
    double scale = 1,
    bool still = false,
    HsRecapData Function() week = fullWeek,
    String? tab,
    bool open = false,
    double drag = 0,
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
        home: HsRecapScreen(initialPage: page, loader: () async => week()),
      ),
    );
    await t.runAsync(() async {
      for (final a in kHsRecapArt) {
        await precacheImage(AssetImage(a), t.element(find.byType(Scaffold)));
      }
    });
    await t.pumpAndSettle();
    if (tab != null) await t.tap(find.text(tab));
    if (open) await t.tap(find.text('Show the days'));
    await t.pumpAndSettle();
    TestGesture? held;
    if (drag != 0) {
      // Between two chapters, finger still down.
      held = await t.startGesture(const Offset(180, 600));
      await held.moveBy(Offset(0, -drag));
      await t.pump();
    }
    // Big figures stay big: a scale-down would hide tiny text without failing.
    if (page < 4 && drag == 0) {
      expect(
        t.getRect(find.byKey(ValueKey('recap-number-$page'))).height,
        greaterThan(80),
      );
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await held?.up();
  }

  const names = ['run', 'gym', 'sleep', 'together', 'end'];
  for (var i = 0; i < names.length; i++) {
    testWidgets(
      'recap ${names[i]}',
      (t) => shot(t, 'recap_${names[i]}', page: i),
    );
    testWidgets(
      'recap ${names[i]} x13',
      (t) => shot(t, 'recap_${names[i]}_x13', page: i, scale: 1.3),
    );
  }
  testWidgets(
    'recap between chapters',
    (t) => shot(t, 'recap_between', drag: 380),
  );
  testWidgets(
    'recap still',
    (t) => shot(t, 'recap_still', page: 1, still: true),
  );
  testWidgets(
    'recap days run',
    (t) => shot(t, 'recap_days_run', page: 4, open: true),
  );
  testWidgets(
    'recap days sleep x13',
    (t) => shot(
      t,
      'recap_days_sleep_x13',
      page: 4,
      scale: 1.3,
      tab: 'Sleep',
      open: true,
    ),
  );
  testWidgets(
    'recap empty run',
    (t) => shot(t, 'recap_empty_run', week: emptyWeek),
  );
  testWidgets(
    'recap sparse run',
    (t) => shot(t, 'recap_sparse_run', week: sparseWeek),
  );
  testWidgets(
    'recap sparse sleep x13',
    (t) => shot(
      t,
      'recap_sparse_sleep_x13',
      page: 2,
      scale: 1.3,
      week: sparseWeek,
    ),
  );
}
