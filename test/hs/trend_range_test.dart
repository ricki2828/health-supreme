// Year on the x axis, the custom range, and the 90-night average. Synthetic
// nights only; today is pinned to 24 Nov 2026.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderCustomPaint;
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/trend_chart.dart' show HsTrendChart;
import 'package:openstrap_edge/hs/trend_measure.dart';
import 'package:openstrap_edge/hs/trend_page.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:provider/provider.dart';

import 'trend_fixtures.dart';

AppState? _app;

Widget host(Widget page) => ChangeNotifierProvider<AppState>.value(
  value: _app!,
  child: ChangeNotifierProvider<ThemeController>.value(
    value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
    child: MaterialApp(theme: buildTheme(Brightness.light), home: page),
  ),
);

HsTrendChart chart(WidgetTester t) =>
    t.widget<HsTrendChart>(find.byType(HsTrendChart));

Future<void> open(WidgetTester t, Map<String, MetricData> data) async {
  t.view.physicalSize = const Size(412, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(host(HsTrendPage(metricKey: 'hrv', data: data)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() => _app = AppState.forTesting());
  tearDown(() => _app?.dispose());

  group('year on the axis', () {
    test(
      'needed only when the first and last night are in different years',
      () {
        expect(
          hsAxisNeedsYear(DateTime(2025, 12, 30), DateTime(2026, 1, 2)),
          true,
        );
        expect(
          hsAxisNeedsYear(DateTime(2026, 1, 1), DateTime(2026, 11, 24)),
          false,
        );
        expect(
          hsAxisNeedsYear(DateTime(2022, 4, 1), DateTime(2026, 11, 24)),
          true,
        );
      },
    );

    testWidgets('ALL over 420 nights names the year; 7D does not', (t) async {
      await atFixtureDay(() async {
        await open(t, fixtureAll(420));
        await t.tap(find.text('ALL'));
        await t.pump();
        final all = chart(t).xLabel!(0);
        expect(all, contains('2025'), reason: all);
        await t.tap(find.text('7D'));
        await t.pump();
        final week = chart(t).xLabel!(0);
        expect(week, isNot(contains('202')), reason: week);
      });
    });
  });

  group('90-night average', () {
    test('mean of the nights up to each slot; null under the minimum', () {
      final s = <double?>[for (var i = 0; i < 40; i++) i.toDouble()];
      final a = hsMovingAverage(s);
      expect(a[8], isNull); // 9 nights: under the minimum of 10
      expect(a[9], 4.5); // 0..9
      expect(a[39], closeTo(19.5, 1e-9)); // 0..39: under 90 nights, all of them
    });

    test('the window is 90 nights', () {
      expect(kHsLongAvgNights, 90);
      final s = <double?>[for (var i = 0; i < 200; i++) i.toDouble()];
      final a = hsMovingAverage(s);
      expect(a[99], closeTo(54.5, 1e-9)); // 10..99
      expect(a[199], closeTo(154.5, 1e-9)); // 110..199, not 170..199
    });

    test('a short visible range is warmed up from the nights before it', () {
      atFixtureDay(() {
        final d = fixtureData('hrv', 300);
        final all = hsMovingAverage(
          HsTrendView(HsMeasure.of('hrv'), d, 300).full,
        );
        for (final days in [7, 30, 90]) {
          final v = HsTrendView(HsMeasure.of('hrv'), d, days);
          // The first visible night already averages 90 nights, most of them
          // before the range: it equals the average over the whole history.
          expect(v.avg90.first, isNotNull, reason: '${days}D');
          expect(v.avg90.first, all[all.length - days], reason: '${days}D');
        }
        // A custom range ending before today is warmed the same way.
        final past = HsTrendView(HsMeasure.of('hrv'), d, 10, endBack: 5);
        expect(past.avg90.first, isNotNull);
        expect(past.avg90.first, all[all.length - 5 - 10]);
      });
    });

    test('a missing night is skipped, not zero', () {
      final s = <double?>[for (var i = 0; i < 12; i++) i == 5 ? null : 10.0];
      expect(hsMovingAverage(s)[11], 10.0);
    });

    testWidgets('off by default, on from the switch', (t) async {
      await atFixtureDay(() async {
        await open(t, fixtureAll(120));
        expect(chart(t).avg90, isNull);
        RenderCustomPaint paintBox() => t.renderObject<RenderCustomPaint>(
          find.descendant(
            of: find.byType(HsTrendChart),
            matching: find.byType(CustomPaint),
          ),
        );
        final before = paintBox().painter!;
        await t.tap(find.byKey(const ValueKey('hs-avg90')));
        await t.pump();
        // The switch alone must repaint: nothing else about the chart moves.
        expect((paintBox().painter! as dynamic).shouldRepaint(before), true);
        final a = chart(t).avg90!;
        expect(a.length, chart(t).raw.length);
        expect(a.last, isNotNull);
        await t.tap(find.byKey(const ValueKey('hs-avg90')));
        await t.pump();
        expect(chart(t).avg90, isNull);
      });
    });
  });

  group('custom range', () {
    test('a view ending before today stops at that night', () {
      atFixtureDay(() {
        final d = fixtureData('hrv', 120);
        final now = HsTrendView(HsMeasure.of('hrv'), d, 10);
        final past = HsTrendView(HsMeasure.of('hrv'), d, 10, endBack: 5);
        expect(past.raw.length, 10);
        expect(past.raw.last, now.full[now.full.length - 1 - 5]);
        expect(past.line.length, 10);
        expect(past.avg90.length, 10);
      });
    });

    testWidgets('picking two days draws just those nights', (t) async {
      await atFixtureDay(() async {
        // The stock calendar's header row overflows by 10 px under the test
        // font; that is the Material dialog, not this page. Anything else
        // still fails the test.
        final was = FlutterError.onError;
        FlutterError.onError = (d) {
          if (d.exceptionAsString().contains('overflowed')) return;
          was?.call(d);
        };
        addTearDown(() => FlutterError.onError = was);
        final sem = t.ensureSemantics();
        await open(t, fixtureAll(120));
        await t.tap(find.text('CUSTOM'));
        await t.pumpAndSettle();
        await t.tap(find.bySemanticsLabel(RegExp(r'^3, .*November 3, 2026')));
        await t.pump();
        await t.tap(find.bySemanticsLabel(RegExp(r'^10, .*November 10, 2026')));
        await t.pump();
        await t.tap(find.text('Save'));
        await t.pumpAndSettle();
        // 3 to 10 Nov 2026 inclusive: eight nights, ending 14 days ago.
        expect(chart(t).raw.length, 8);
        expect(chart(t).endsToday, false);
        expect(chart(t).xLabel!(7), '10 Nov');
        expect(find.text('3 Nov 2026 to 10 Nov 2026'), findsOneWidget);
        sem.dispose();
      });
    });
  });
}
