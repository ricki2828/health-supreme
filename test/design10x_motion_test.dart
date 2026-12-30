// Design-10x motion: compositor-only sub-tab pill, tab reveal + hairline in the
// shell, and the one-shot number roll. Every piece is instant under reduced
// motion and safe to dispose mid-flight.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/health_age_tile.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:supreme_kit/supreme_kit.dart'
    show LaneIcon, LaneIconData, LaneIcons;

Widget _app(Widget home, {bool reduce = false, bool rtl = false}) =>
    MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(disableAnimations: reduce),
        child: child!,
      ),
      home: rtl
          ? Directionality(textDirection: TextDirection.rtl, child: home)
          : home,
    );

Widget _shell({bool reduce = false, bool rtl = false}) => _app(
  AppShell(builder: (_, d) => Text('tab-${d.name}')),
  reduce: reduce,
  rtl: rtl,
);

final _pill = find.byKey(const ValueKey('subtabs-pill'));
final _indicator = find.byKey(const ValueKey('shell-tab-indicator'));

Widget _tabs(int i, {bool reduce = false}) => _app(
  Scaffold(body: Center(child: SubTabs(const ['a', 'bb', 'ccc'], i, (_) {}))),
  reduce: reduce,
);

double _opacity(WidgetTester t) => t
    .widget<FadeTransition>(
      find
          .descendant(
            of: find.byType(Scaffold),
            matching: find.byType(FadeTransition),
          )
          .first,
    )
    .opacity
    .value;

void main() {
  testWidgets('sub-tab pill glides by Transform, layout box is static', (
    t,
  ) async {
    await t.pumpWidget(_tabs(0));
    await t.pump();
    await t.pump();
    expect(
      find.ancestor(of: _pill, matching: find.byType(Transform)),
      findsWidgets,
    );
    expect(find.byType(AnimatedPositioned), findsNothing);
    await t.pumpWidget(_tabs(2));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    // Layout position is already the target; only the paint moves.
    final slot = find.ancestor(of: _pill, matching: find.byType(Positioned));
    final layoutLeft = t.widget<Positioned>(slot.first).left!;
    expect(layoutLeft, greaterThan(0)); // already at the target slot
    final mid = t.getRect(_pill).left;
    final end = t.getRect(_pill).left;
    expect(t.widget<Positioned>(slot.first).left, layoutLeft);
    await t.pumpAndSettle();
    expect(end, lessThan(t.getRect(_pill).left));
    expect(mid, lessThan(t.getRect(_pill).left));
  });

  testWidgets('sub-tab pill snaps under reduced motion, disposes mid-glide', (
    t,
  ) async {
    await t.pumpWidget(_tabs(0, reduce: true));
    await t.pump();
    await t.pump();
    await t.pumpWidget(_tabs(2, reduce: true));
    await t.pump();
    await t.pump();
    final now = t.getRect(_pill);
    await t.pumpAndSettle();
    expect(now, t.getRect(_pill));

    // Dispose while gliding: no ticker leak, no exception.
    await t.pumpWidget(_tabs(0));
    await t.pump();
    await t.pump();
    await t.pumpWidget(_tabs(2));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pumpWidget(const SizedBox());
    expect(t.takeException(), isNull);
  });

  testWidgets('shell: tab change fades in over 150 ms, lazy build kept', (
    t,
  ) async {
    await t.pumpWidget(_shell());
    expect(_opacity(t), 1);
    expect(find.text('tab-sleep', skipOffstage: false), findsNothing);
    await t.tap(find.text('Sleep'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 40));
    expect(_opacity(t), lessThan(1));
    expect(find.text('tab-activity', skipOffstage: false), findsNothing);
    await t.pump(const Duration(milliseconds: 200));
    expect(_opacity(t), 1);
    expect(find.text('tab-sleep'), findsOneWidget);
  });

  testWidgets(
    'shell: the pill glides to the tapped slot, instant when reduced',
    (t) async {
      await t.pumpWidget(_shell());
      final w = t.getSize(find.byType(AppShell)).width;
      expect(t.getCenter(_indicator).dx, closeTo(w / 8, 1));
      await t.tap(find.text('Health'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      final mid = t.getCenter(_indicator).dx;
      expect(mid, greaterThan(w / 8));
      expect(mid, lessThan(w * 7 / 8));
      await t.pumpAndSettle();
      expect(t.getCenter(_indicator).dx, closeTo(w * 7 / 8, 1));

      await t.pumpWidget(_shell(reduce: true));
      await t.tap(find.text('Sleep'));
      await t.pump();
      expect(_opacity(t), 1);
      expect(t.getCenter(_indicator).dx, closeTo(w * 3 / 8, 1));
    },
  );

  testWidgets('shell: the chosen tab runs one lap, none when reduced', (
    t,
  ) async {
    LaneIcon icon(LaneIconData d) => t.widget<LaneIcon>(
      find.byWidgetPredicate((w) => w is LaneIcon && w.icon == d),
    );

    await t.pumpWidget(_shell());
    expect(icon(LaneIcons.home).on, isTrue);
    expect(icon(LaneIcons.home).lap, 1, reason: 'already there: no lap');
    await t.tap(find.text('Sleep'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(icon(LaneIcons.sleep).on, isTrue);
    expect(icon(LaneIcons.sleep).lap, inExclusiveRange(0, 1));
    expect(icon(LaneIcons.home).on, isFalse);
    await t.pumpAndSettle();
    expect(icon(LaneIcons.sleep).lap, 1);

    await t.pumpWidget(_shell(reduce: true));
    await t.tap(find.text('Activity'));
    await t.pump();
    expect(icon(LaneIcons.strength).on, isTrue);
    expect(icon(LaneIcons.strength).lap, 1);
  });

  testWidgets('shell: the pill mirrors under RTL', (t) async {
    await t.pumpWidget(_shell(rtl: true));
    final w = t.getSize(find.byType(AppShell)).width;
    expect(t.getCenter(_indicator).dx, closeTo(w * 7 / 8, 1));
    await t.tap(find.text('Health'));
    await t.pumpAndSettle();
    expect(t.getCenter(_indicator).dx, closeTo(w / 8, 1));
  });

  testWidgets('shell: disposing mid-reveal is safe', (t) async {
    await t.pumpWidget(_shell());
    await t.tap(find.text('Activity'));
    await t.pump(const Duration(milliseconds: 30));
    await t.pumpWidget(const SizedBox());
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'number roll: first build exact, change rolls once, reduced snaps',
    (t) async {
      Widget roll(double v, {bool reduce = false}) => _app(
        Scaffold(
          body: HsRollNumber(value: v, format: (x) => x.toStringAsFixed(1)),
        ),
        reduce: reduce,
      );
      await t.pumpWidget(roll(40));
      expect(find.text('40.0'), findsOneWidget);
      await t.pumpWidget(roll(44));
      await t.pump();
      await t.pump(const Duration(milliseconds: 80));
      final mid = double.parse((t.widget<Text>(find.byType(Text)).data ?? '0'));
      expect(mid, greaterThan(40));
      expect(mid, lessThan(44));
      await t.pumpAndSettle();
      expect(find.text('44.0'), findsOneWidget);

      await t.pumpWidget(roll(30, reduce: true));
      await t.pump();
      expect(find.text('30.0'), findsOneWidget);
    },
  );

  group('ring day-scrub roll', () {
    Metric m(num v) => Metric(value: v, confidence: .8, tier: MetricTier.high);
    HomeData day(num strain) => HomeData(
      dayId: '2026-10-04',
      readiness: m(80),
      sleepMin: m(450),
      sleepNeedMin: m(480),
      strain: m(strain),
    );
    Widget rings(num strain, {bool reduce = false}) => _app(
      Scaffold(
        body: SingleChildScrollView(child: RingTrio(d: day(strain))),
      ),
      reduce: reduce,
    );
    List<double> arcs(WidgetTester t) => [
      for (final w in t.widgetList<CustomPaint>(find.byType(CustomPaint)))
        if (w.painter is Ring) (w.painter as Ring).v,
    ];

    testWidgets('first build exact; a new day rolls once to the new arc', (
      t,
    ) async {
      await t.pumpWidget(rings(4));
      final first = arcs(t);
      expect(first, isNotEmpty);
      await t.pumpWidget(rings(16));
      await t.pump();
      await t.pump(const Duration(milliseconds: 90));
      final mid = arcs(t);
      await t.pumpAndSettle();
      final end = arcs(t);
      expect(end, isNot(first));
      final i = [
        for (var k = 0; k < end.length; k++)
          if (end[k] != first[k]) k,
      ].first;
      expect(mid[i], greaterThan(first[i]));
      expect(mid[i], lessThan(end[i]));
    });

    testWidgets('reduced motion: new arc on the very next frame', (t) async {
      await t.pumpWidget(rings(4, reduce: true));
      final first = arcs(t);
      await t.pumpWidget(rings(16, reduce: true));
      await t.pump();
      final now = arcs(t);
      await t.pumpAndSettle();
      expect(now, arcs(t));
      expect(now, isNot(first));
    });
  });
}
