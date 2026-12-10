// Run by the CI "goldens" job: Today's Progress card on synthetic series only.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/progress_view.dart';
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:openstrap_edge/ui2/trend.dart' show UsualRange;

import '../support/bundled_fonts.dart';

List<double?> wave(
  int n,
  double mid,
  double amp, {
  Set<int> gaps = const {},
  bool nullLast = false,
  double? last,
}) => [
  for (var i = 0; i < n; i++)
    if (gaps.contains(n - 1 - i))
      null
    else
      mid + amp * math.sin(i / 3.0) + ((i * 7) % 5 - 2),
]..[n - 1] = nullLast ? null : (last ?? mid);

HsProgressSeries series({int n = 40, bool recoveryToday = true}) =>
    HsProgressSeries(
      recovery: wave(
        n,
        66,
        8,
        gaps: {3, 12},
        last: 68,
        nullLast: !recoveryToday,
      ),
      strain: wave(n, 10, 3, gaps: {1, 5}),
      rhr: wave(n, 55, 2),
      hrv: wave(n, 60, 6),
      sleepMin: wave(n, 440, 40, gaps: {2}),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(52, 70),
    );

void main() {
  setUpAll(loadFonts);

  Future<void> shot(
    WidgetTester t,
    String name,
    HsProgressSeries s, {
    double scale = 1.0,
    bool still = false,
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
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              HsTodayProgress(view: hsProgressViewOf(s, DateTime(2026, 12, 9))),
            ],
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 1600));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('today progress', (t) => shot(t, 'today_progress', series()));
  testWidgets(
    'today progress x13',
    (t) => shot(t, 'today_progress_x13', series(), scale: 1.3),
  );
  testWidgets(
    'today progress still',
    (t) => shot(t, 'today_progress_still', series(), still: true),
  );
  testWidgets(
    'today progress two parts',
    (t) => shot(
      t,
      'today_progress_two',
      series(recoveryToday: false),
      still: true,
    ),
  );
  testWidgets(
    'today progress dash',
    (t) => shot(
      t,
      'today_progress_dash',
      HsProgressSeries(recovery: wave(10, 66, 8), strain: wave(10, 10, 3)),
      still: true,
    ),
  );
  HsProgressSeries stale() {
    List<double?> cut(List<double?>? v) => [
      ...v!.take(35),
      ...List<double?>.filled(5, null),
    ];
    final s = series();
    return HsProgressSeries(
      recovery: cut(s.recovery),
      strain: cut(s.strain),
      rhr: cut(s.rhr),
      hrv: cut(s.hrv),
      sleepMin: cut(s.sleepMin),
      rhrBand: s.rhrBand,
      hrvBand: s.hrvBand,
    );
  }

  testWidgets(
    'today progress last',
    (t) => shot(t, 'today_progress_last', stale(), still: true),
  );
  testWidgets(
    'today progress last x13',
    (t) => shot(t, 'today_progress_last_x13', stale(), scale: 1.3, still: true),
  );
}
