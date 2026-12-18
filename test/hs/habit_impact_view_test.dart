import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/habit_cliff.dart';
import 'package:openstrap_edge/hs/habit_impact.dart';
import 'package:openstrap_edge/hs/habit_impact_view.dart';
import 'package:openstrap_edge/hs/habit_ledger.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

import '../support/bundled_fonts.dart';

const _hrv = LedgerOutcome('rmssd', 'HRV', 'ms', true);

HabitEffect _eff(
  String h,
  HabitVerdict v, {
  double? d,
  double? lo,
  double? hi,
  int nw = 24,
  int no = 31,
}) => HabitEffect(
  habit: h,
  outcome: 'rmssd',
  nWith: nw,
  nWithout: no,
  nWithUsed: nw,
  nWithoutUsed: no,
  strataUsed: 2,
  delta: d,
  ciLow: lo,
  ciHigh: hi,
  p: d == null ? null : .01,
  q: d == null ? null : .02,
  verdict: v,
);

LedgerRow _row(String h, String label, HabitEffect e) => LedgerRow(
  habit: h,
  label: label,
  outcome: _hrv,
  effect: e,
  helped: e.delta == null ? null : e.delta! > 0,
);

Ledger _ledger() => Ledger(
  rows: [
    _row(
      'a',
      'Paced breathing before bed',
      _eff('a', HabitVerdict.proven, d: 6.2, lo: 2.1, hi: 10.3),
    ),
    _row(
      'b',
      'Magnesium',
      _eff('b', HabitVerdict.noClearEffect, d: .8, lo: -3, hi: 4.6),
    ),
    _row('c', 'Cold shower', _eff('c', HabitVerdict.tooSoon, nw: 3, no: 40)),
  ],
  cliffs: [
    CliffRow(
      habit: 'f',
      label: 'Caffeine',
      outcome: _hrv,
      helped: false,
      result: const CliffResult(
        state: CliffState.cliff,
        n: 41,
        cutoffMin: 14 * 60,
        nBefore: 22,
        nAfter: 19,
        meanBefore: 62,
        meanAfter: 53,
        delta: -9,
        p: .01,
      ),
    ),
    CliffRow(
      habit: 'g',
      label: 'Alcohol',
      outcome: _hrv,
      helped: null,
      result: const CliffResult(state: CliffState.tooSoon, n: 7),
    ),
  ],
);

Widget _frame(Widget child, double scale) => MediaQuery(
  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
  child: MaterialApp(
    theme: buildTheme(Brightness.light),
    home: Builder(
      builder: (c) => Scaffold(
        backgroundColor: P.of(c).bg,
        body: SafeArea(child: SingleChildScrollView(child: child)),
      ),
    ),
  ),
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts(aliases: const ['Menlo']);
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('forest plot and cliffs render without overflow at ${scale}x', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360 * 3, 1800 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _frame(HabitImpactSection(ledger: _ledger()), scale),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('PROVEN'), findsOneWidget);
      expect(find.text('NO CLEAR EFFECT'), findsOneWidget);
      expect(find.text('TOO SOON'), findsOneWidget);
      // Both sample sizes and the interval are printed on a finding.
      expect(
        find.textContaining('24 yes · 31 no · +6.2 ms (+2.1 ms to +10 ms)'),
        findsOneWidget,
      );
      // A refused row says what it needs instead of showing a number.
      expect(
        find.textContaining('3 yes · 40 no · needs $kHabitMinPerArm'),
        findsOneWidget,
      );
      expect(find.textContaining('your cutoff looks like'), findsOneWidget);
      expect(find.textContaining('too soon for a cutoff'), findsOneWidget);
    });
  }

  testWidgets('outcome selector switches the rows', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 1800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_frame(HabitImpactSection(ledger: _ledger()), 1));
    await tester.tap(find.byKey(const Key('habit-outcome-readiness')));
    await tester.pumpAndSettle();
    expect(find.text('PROVEN'), findsNothing);
    expect(find.text('No yes/no habits to compare yet'), findsOneWidget);
  });

  test('signedAmount keeps a real minus and one decimal under ten', () {
    expect(signedAmount(-9.04, 'ms'), '−9.0 ms');
    expect(signedAmount(12.4, ''), '+12');
  });
}
