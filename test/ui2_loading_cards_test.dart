// M5 (15-Dec-2026): grey card shapes instead of a spinner while a page loads.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

Widget _h({bool reduce = false, Widget child = const LoadingCards()}) =>
    MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (c, w) => MediaQuery(
        data: MediaQuery.of(c).copyWith(disableAnimations: reduce),
        child: w!,
      ),
      home: Scaffold(body: ListView(children: [child])),
    );

double _opacity(WidgetTester t) =>
    t.widget<Opacity>(find.descendant(
        of: find.byType(LoadingCards), matching: find.byType(Opacity))).opacity;

void main() {
  testWidgets('draws card shapes and no spinner', (t) async {
    await t.pumpWidget(_h());
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('loading-card-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('loading-card-2')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('fades in once, then rests (no endless ticker)', (t) async {
    await t.pumpWidget(_h());
    expect(_opacity(t), 0);
    await t.pump(const Duration(milliseconds: 90));
    expect(_opacity(t), inExclusiveRange(0, 1));
    await t.pumpAndSettle(); // would time out if it looped
    expect(_opacity(t), 1);
  });

  testWidgets('reduced motion shows the final state at once', (t) async {
    await t.pumpWidget(_h(reduce: true));
    expect(_opacity(t), 1);
  });

  testWidgets('count sets the number of shapes', (t) async {
    await t.pumpWidget(_h(child: const LoadingCards(count: 1)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('loading-card-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('loading-card-1')), findsNothing);
  });
}
