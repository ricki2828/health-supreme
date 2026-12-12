// The usual grid's figures: honest bands, dashes, building states. Synthetic only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/progress_view.dart';
import 'package:openstrap_edge/hs/today_usual.dart';
import 'package:openstrap_edge/hs/today_usual_view.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:openstrap_edge/ui2/trend.dart' show UsualRange;
import 'package:supreme_visuals/supreme_visuals.dart' show DeltaTone, signed;

import 'today_usual_fixture.dart';

List<double?> flat(int n, double v) => List<double?>.filled(n, v);

HsUsualTile tileOf(HsUsualView v, HsUsualKey k) =>
    v.tiles.firstWhere((t) => t.key == k);

void main() {
  final today = DateTime(2026, 12, 9);

  test('quartile band: under 14 readings there is none, with the count', () {
    final few = hsQuartileBand([for (var i = 0; i < 13; i++) i.toDouble()]);
    expect(few.band, isNull);
    expect(few.have, 13);
    final b = hsQuartileBand([for (var i = 1; i <= 20; i++) i.toDouble()]);
    expect(b.band!.lo, 5.75);
    expect(b.band!.hi, 15.25);
    expect(b.median, 10.5);
  });

  test('own usual leaves today out', () {
    final s = [...flat(28, 60), 99.0];
    final u = hsOwnUsual(s);
    expect(u.band!.hi, 60);
    expect(u.have, 28);
  });

  test('recovery above your usual reads better, with a signed gap', () {
    final s = HsProgressSeries(
      recovery: [for (var i = 0; i < 39; i++) 60.0 + (i % 5) * 2, 80],
    );
    final t = tileOf(hsUsualViewOf(s, today), HsUsualKey.recovery);
    expect(t.valueText, '80');
    expect(t.tone, DeltaTone.better);
    expect(t.deltaText, startsWith('+'));
    expect(t.usualText, startsWith('Usual '));
    expect(t.building, isNull);
  });

  test('resting HR under your range is better, and is a true minus', () {
    final s = HsProgressSeries(
      rhr: [...flat(39, 55), 48],
      rhrBand: const UsualRange(50, 60),
    );
    final t = tileOf(hsUsualViewOf(s, today), HsUsualKey.rhr);
    expect(t.tone, DeltaTone.better);
    expect(t.deltaText, signed('7', -7));
    expect(t.usualText, 'Usual 50–60 bpm');
    expect(t.semantic, contains('48 bpm'));
    expect(t.semantic, contains('better than usual'));
  });

  test('inside your range is neutral', () {
    final s = HsProgressSeries(
      hrv: [...flat(39, 56), 58],
      hrvBand: const UsualRange(46, 64),
    );
    final t = tileOf(hsUsualViewOf(s, today), HsUsualKey.hrv);
    expect(t.tone, DeltaTone.neutral);
    expect(t.semantic, contains('inside your range'));
  });

  test('no reading today is a dash, never a zero, and has no delta', () {
    final s = HsProgressSeries(
      hrv: [...flat(39, 56), null],
      hrvBand: const UsualRange(46, 64),
    );
    final t = tileOf(hsUsualViewOf(s, today), HsUsualKey.hrv);
    expect(t.value, isNull);
    expect(t.valueText, '—');
    expect(t.deltaText, isNull);
    expect(t.semantic, contains('no reading today'));
  });

  test('early days: building, counted, and no invented band', () {
    final t = tileOf(hsUsualViewOf(earlyDays(), today), HsUsualKey.recovery);
    expect(t.lo, isNull);
    expect(t.building, 'Building usual · 9/14');
    expect(t.deltaText, isNull);
    expect(t.usualText, isEmpty);
  });

  test('sleep is written as hours and minutes', () {
    final s = HsProgressSeries(sleepMin: [...flat(39, 440), 444]);
    final t = tileOf(hsUsualViewOf(s, today), HsUsualKey.sleep);
    expect(t.valueText, '7h 24m');
    expect(t.usualText, 'Usual 7.3–7.3 h');
  });

  test('strain week: the total, the usual, seven columns', () {
    final w = hsUsualViewOf(HsProgressSeries(strain: flat(40, 10)), today).week;
    expect(w.weekText, '70.0');
    expect(w.chipText, '100% of usual');
    expect(w.usualDay, 10.0);
    expect(w.values, flat(7, 10));
    expect(w.labels, ['T', 'F', 'S', 'S', 'M', 'T', 'W']);
  });

  test('a day with no strap is a ghost rail, not a quiet day', () {
    final w = hsUsualViewOf(
      HsProgressSeries(strain: [...flat(37, 10), null, null, null]),
      today,
    ).week;
    expect(w.values.sublist(4), [0, 0, 0]);
  });

  test('nothing recorded draws nothing', () {
    expect(hsUsualViewOf(const HsProgressSeries(), today).isEmpty, isTrue);
    expect(hsUsualViewOf(goodMorning(), today).isEmpty, isFalse);
  });

  test('progress view carries your own usual score, or says how few days', () {
    final full = HsProgressSeries(
      recovery: flat(40, 70),
      strain: flat(40, 10),
      rhr: flat(40, 55),
      hrv: flat(40, 60),
      sleepMin: flat(40, 480),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(50, 70),
    );
    final v = hsProgressViewOf(full, today);
    expect(v.usualHave, 28);
    expect(v.usualLo, isNotNull);
    expect(v.usualLo!, lessThanOrEqualTo(v.usualHi!));
    final early = hsProgressViewOf(earlyDays(), today);
    expect(early.usualLo, isNull);
    expect(early.usualHave, lessThan(14));
  });

  Widget host(Widget w, {bool still = true}) => MaterialApp(
    theme: buildTheme(Brightness.light),
    builder: (c, child) => MediaQuery(
      data: MediaQuery.of(c).copyWith(disableAnimations: still),
      child: child!,
    ),
    home: Scaffold(body: ListView(children: [w])),
  );

  testWidgets('the grid: five visuals, each read out as one line', (t) async {
    final sem = t.ensureSemantics();
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      host(
        HsTodayUsualGrid(
          series: goodMorning(),
          today: today,
          stages: stagesSample,
        ),
      ),
    );
    for (final k in [
      'RECOVERY',
      'SLEEP',
      'OVERNIGHT HRV',
      'RESTING HR',
      '7-DAY STRAIN',
    ]) {
      expect(find.text(k), findsOneWidget);
    }
    expect(
      find.bySemanticsLabel(RegExp('^resting heart rate, 52 bpm')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('stages approximate')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^7-day strain')), findsOneWidget);
    sem.dispose();
  });

  testWidgets('a tile opens its own screen', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final opened = <HsUsualKey>[];
    var strain = 0;
    await t.pumpWidget(
      host(
        HsTodayUsualGrid(
          series: goodMorning(),
          today: today,
          onOpen: opened.add,
          onOpenStrain: () => strain++,
        ),
      ),
    );
    await t.tap(find.text('RESTING HR'));
    await t.tap(find.text('RECOVERY'));
    await t.tap(find.text('7-DAY STRAIN'));
    expect(opened, [HsUsualKey.rhr, HsUsualKey.recovery]);
    expect(strain, 1);
  });

  testWidgets('reduce motion: final figures at once, nothing ticking', (
    t,
  ) async {
    await t.pumpWidget(
      host(HsTodayUsualGrid(series: goodMorning(), today: today)),
    );
    expect(find.text('74'), findsOneWidget);
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('with motion the figure counts up once and ends on the reading', (
    t,
  ) async {
    await t.pumpWidget(
      host(HsTodayUsualGrid(series: goodMorning(), today: today), still: false),
    );
    expect(find.text('74'), findsNothing);
    await t.pump(const Duration(milliseconds: 900));
    expect(find.text('74'), findsOneWidget);
    await t.pumpAndSettle();
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('nothing recorded: the grid is not there', (t) async {
    await t.pumpWidget(
      host(HsTodayUsualGrid(series: const HsProgressSeries(), today: today)),
    );
    expect(find.text('RECOVERY'), findsNothing);
  });
}
