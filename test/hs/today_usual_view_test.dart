// The usual grid's figures: honest bands, dashes, building states. Synthetic only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/progress_score.dart' show HsProgress;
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
    expect(t.deltaText, '${signed('7', -7)} bpm');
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
    expect(t.usualText, 'Usual 7.3 h');
  });

  test('today is not in the strain week: a half day does not drag it down', () {
    final w = hsUsualViewOf(
      HsProgressSeries(strain: [...flat(39, 10), 1]),
      today,
    ).week;
    expect(w.values, flat(7, 10));
    expect(w.weekText, '70.0');
  });

  test('a read that failed says so, not "building"', () {
    final v = hsUsualViewOf(
      const HsProgressSeries(failed: {'hrv', 'strain'}),
      today,
    );
    final t = tileOf(v, HsUsualKey.hrv);
    expect(t.building, "Couldn't read");
    expect(t.semantic, contains("couldn't be read"));
    expect(v.week.building, "Couldn't read");
    expect(tileOf(v, HsUsualKey.rhr).building, startsWith('Building'));
  });

  test('units ride the delta chip where the tile has one', () {
    final s = HsProgressSeries(
      hrv: [...flat(39, 56), 62],
      hrvBand: const UsualRange(46, 64),
    );
    expect(tileOf(hsUsualViewOf(s, today), HsUsualKey.hrv).deltaText, '+7 ms');
  });

  test('provisional sleep: the number stays, quiet, with no delta', () {
    final s = HsProgressSeries(sleepMin: [...flat(39, 440), 421]);
    final t = tileOf(
      hsUsualViewOf(
        s,
        today,
        home: const HsHomeToday(sleepMin: 421, sleepProvisional: true),
      ),
      HsUsualKey.sleep,
    );
    expect(t.valueText, '7h 01m');
    expect(t.provisional, isTrue);
    expect(t.deltaText, isNull);
    expect(t.semantic, contains('still arriving'));
  });

  test('Home says no night today: a dash, whatever the series holds', () {
    final s = HsProgressSeries(
      recovery: [...flat(39, 60), 88],
      sleepMin: [...flat(39, 440), 444],
    );
    final v = hsUsualViewOf(s, today, home: const HsHomeToday());
    expect(tileOf(v, HsUsualKey.sleep).valueText, '—');
    expect(tileOf(v, HsUsualKey.recovery).valueText, '—');
    // Without Home's word the series' last slot is shown.
    expect(
      tileOf(hsUsualViewOf(s, today), HsUsualKey.recovery).valueText,
      '88',
    );
  });

  HsProgress parts({double? r, double? l, double? h}) => HsProgress(
    score: 70,
    parts: [r, l, h].where((e) => e != null).length,
    of: 3,
    coverage: 1,
    recovery: r,
    load: l,
    health: h,
  );

  test('a day missing Load is not a day missing Health', () {
    final noLoad = parts(r: 70, h: 70);
    final noHealth = parts(r: 70, l: 70);
    expect(noLoad.parts, noHealth.parts);
    expect(hsSameParts(noLoad, noHealth), isFalse);
    expect(hsSameParts(noLoad, parts(r: 60, h: 80)), isTrue);
  });

  test('a morning with no recovery has no comparable days, and says nothing '
      'misleading about it', () {
    final s = HsProgressSeries(
      recovery: [...flat(39, 70), null],
      strain: flat(40, 10),
      rhr: flat(40, 55),
      hrv: flat(40, 60),
      sleepMin: flat(40, 480),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(50, 70),
    );
    final v = hsProgressViewOf(s, today);
    expect(v.progress.score, isNotNull);
    expect(v.progress.recovery, isNull);
    expect(v.usualLo, isNull);
    expect(v.usualHave, 0);
    // Plenty of scored days, just not on this scale: no "0/14" note.
    expect(v.usualAnyScored, greaterThanOrEqualTo(14));
  });

  test("today's strain is shown apart from the week", () {
    final w = hsUsualViewOf(
      HsProgressSeries(strain: [...flat(39, 10), 11.4]),
      today,
    ).week;
    expect(w.todayText, 'Today 11.4 so far');
    expect(w.weekText, '70.0');
    expect(w.semantic, contains('Today 11.4 so far'));
    final h = hsUsualViewOf(
      HsProgressSeries(strain: flat(40, 10)),
      today,
      home: const HsHomeToday(),
    ).week;
    expect(h.todayText, isNull);
  });

  test('Home holds resting HR though the series read failed', () {
    final v = hsUsualViewOf(
      const HsProgressSeries(failed: {'resting_hr'}),
      today,
      home: const HsHomeToday(rhr: 52),
    );
    final t = tileOf(v, HsUsualKey.rhr);
    expect(t.valueText, '52');
    expect(t.building, "Usual couldn't be read");
    expect(t.deltaText, isNull);
    expect(v.isEmpty, isFalse);
    // Neither holds it: the plain "couldn't read".
    final none = tileOf(
      hsUsualViewOf(
        const HsProgressSeries(failed: {'resting_hr'}),
        today,
        home: const HsHomeToday(),
      ),
      HsUsualKey.rhr,
    );
    expect(none.valueText, '—');
    expect(none.building, "Couldn't read");
  });

  test('strain week: the total, the usual, seven columns', () {
    final w = hsUsualViewOf(HsProgressSeries(strain: flat(40, 10)), today).week;
    expect(w.weekText, '70.0');
    expect(w.chipText, '100% of usual');
    expect(w.usualDay, 10.0);
    expect(w.values, flat(7, 10));
    expect(w.labels, ['W', 'T', 'F', 'S', 'S', 'M', 'T']);
  });

  test(
    'a day with no strap is a ghost rail, not a quiet day (today is left out)',
    () {
      final w = hsUsualViewOf(
        HsProgressSeries(strain: [...flat(37, 10), null, null, null]),
        today,
      ).week;
      // Today (null too) is not one of the seven; the two before it are.
      expect(w.values.sublist(5), [0, 0]);
    },
  );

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
    // Only days scored from the same three parts count; the oldest have no
    // Load behind them.
    expect(v.usualHave, inInclusiveRange(14, 28));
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
      'HRV',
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

  testWidgets('a screen reader can open a tile', (t) async {
    final sem = t.ensureSemantics();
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
    await t.pump();
    t.semantics.tap(find.semantics.byLabel(RegExp('^resting heart rate')));
    t.semantics.tap(find.semantics.byLabel(RegExp('^7-day strain')));
    expect(opened, [HsUsualKey.rhr]);
    expect(strain, 1);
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
