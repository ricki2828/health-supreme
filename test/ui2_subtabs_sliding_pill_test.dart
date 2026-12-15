// The active sub-tab wash is one pill that slides to the chosen tab
// (motion pass M6, 15-Dec-2026): 220 ms ease-out, no overshoot, placed
// without animation on first show, and a straight cut under reduced motion.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

Widget _harness(int index, {bool reduce = false}) => MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(disableAnimations: reduce),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: SubTabs(const ['7 days', '30 days', '90 days'], index, (_) {}),
        ),
      ),
    );

final _pill = find.byKey(const ValueKey('subtabs-pill'));

double _left(WidgetTester t) => t.getTopLeft(_pill).dx;

void main() {
  testWidgets('first show is already under the active tab', (t) async {
    await t.pumpWidget(_harness(1));
    await t.pump(); // post-frame measure
    await t.pump();
    final tab = t.getTopLeft(find.text('30 days')).dx;
    expect(_pill, findsOneWidget);
    expect(_left(t), lessThanOrEqualTo(tab));
    expect(_left(t), greaterThan(tab - 40)); // under it, not at tab 0
  });

  testWidgets('index change slides: mid-flight is between, end is on target',
      (t) async {
    await t.pumpWidget(_harness(0));
    await t.pump();
    await t.pump();
    final start = _left(t);
    await t.pumpWidget(_harness(2));
    await t.pump(); // measure target
    await t.pump(const Duration(milliseconds: 100));
    final mid = _left(t);
    await t.pumpAndSettle();
    final end = _left(t);
    expect(mid, greaterThan(start));
    expect(mid, lessThan(end));
    final tab = t.getTopLeft(find.text('90 days')).dx;
    expect(end, lessThanOrEqualTo(tab));
    expect(end, greaterThan(tab - 40));
  });

  testWidgets('no overshoot: never passes the target', (t) async {
    await t.pumpWidget(_harness(0));
    await t.pump();
    await t.pump();
    await t.pumpWidget(_harness(2));
    await t.pump();
    var max = 0.0;
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 15));
      if (_left(t) > max) max = _left(t);
    }
    await t.pumpAndSettle();
    expect(max, lessThanOrEqualTo(_left(t) + 0.01));
  });

  testWidgets('reduced motion cuts straight to the target', (t) async {
    await t.pumpWidget(_harness(0, reduce: true));
    await t.pump();
    await t.pump();
    await t.pumpWidget(_harness(2, reduce: true));
    await t.pump(); // measure
    await t.pump(); // apply
    final now = _left(t);
    await t.pumpAndSettle();
    expect(_left(t), now);
  });
}
