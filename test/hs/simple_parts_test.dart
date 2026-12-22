import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/simple_parts.dart';

import '../support/kit_icon_finder.dart';

Widget _app(Widget child, {double scale = 1.0}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(
      textScaler: TextScaler.linear(scale),
      size: const Size(360, 800),
    ),
    child: Scaffold(
      body: SizedBox(width: 360, child: SingleChildScrollView(child: child)),
    ),
  ),
);

void main() {
  testWidgets('a door is at least 48 high and fires its tap', (t) async {
    var taps = 0;
    await t.pumpWidget(
      _app(
        HsDoorList(
          doors: [
            HsDoor(key: const Key('a'), title: 'Steps', onTap: () => taps++),
            const HsDoor(title: 'Second', sub: 'sub'),
          ],
        ),
      ),
    );
    expect(
      t.getSize(find.byKey(const Key('a'))).height,
      greaterThanOrEqualTo(48),
    );
    await t.tap(find.byKey(const Key('a')));
    expect(taps, 1);
  });

  testWidgets('long title and sub wrap at 1.3, no ellipsis, no overflow', (
    t,
  ) async {
    const long = 'A rather long door title that has to wrap onto a second line';
    await t.pumpWidget(
      _app(
        const HsDoorList(
          doors: [HsDoor(title: long, sub: long)],
        ),
        scale: 1.3,
      ),
    );
    expect(t.takeException(), isNull);
    for (final w in t.widgetList<Text>(find.text(long))) {
      expect(w.overflow, isNot(TextOverflow.ellipsis));
      expect(w.maxLines, isNull);
    }
    expect(t.getSize(find.text(long).first).height, greaterThan(30));
  });

  testWidgets('hero card shows its child and taps through', (t) async {
    var taps = 0;
    await t.pumpWidget(
      _app(
        HsHeroCard(
          color: const Color(0xFF6D3FE0),
          semanticLabel: 'Progress 78',
          onTap: () => taps++,
          child: const Text('78'),
        ),
      ),
    );
    await t.tap(find.text('78'));
    expect(taps, 1);
  });

  testWidgets('heading is a semantics header', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(_app(const HsHeading('More')));
    final h = t.getSemantics(
      find.text('MORE').evaluate().isEmpty
          ? find.text('More')
          : find.text('MORE'),
    );
    expect(h.flagsCollection.isHeader, isTrue);
    expect(find.byType(HsHeading), findsOneWidget);
    handle.dispose();
  });

  testWidgets('no chevron on a row that opens nothing', (t) async {
    await t.pumpWidget(
      _app(
        HsDoorList(
          doors: [
            const HsDoor(title: 'Plain'),
            HsDoor(title: 'Opens', onTap: () {}),
          ],
        ),
      ),
    );
    expect(findGlyph(Icons.chevron_right), findsOneWidget);
  });

  testWidgets('a trailing switch stays reachable by semantics', (t) async {
    final handle = t.ensureSemantics();
    var on = false;
    await t.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (c, set) => HsDoorList(
            doors: [
              HsDoor(
                title: 'Reminder',
                sub: 'Daily',
                trailing: Switch(
                  value: on,
                  onChanged: (v) => set(() => on = v),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(findGlyph(Icons.chevron_right), findsNothing);
    final sw = t.getSemantics(find.byType(Switch));
    expect(sw.flagsCollection.isToggled, isNot(Tristate.none));
    expect(find.bySemanticsLabel('Reminder, Daily'), findsOneWidget);
    await t.tap(find.byType(Switch));
    await t.pump();
    expect(on, isTrue);
    handle.dispose();
  });

  testWidgets('hero label is read once, the child text is not read again', (
    t,
  ) async {
    final handle = t.ensureSemantics();
    var taps = 0;
    await t.pumpWidget(
      _app(
        HsHeroCard(
          color: const Color(0xFF6D3FE0),
          semanticLabel: 'Progress 78 out of 100',
          onTap: () => taps++,
          child: const Text('78'),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Progress 78 out of 100'), findsOneWidget);
    expect(find.bySemanticsLabel('78'), findsNothing);
    t.semantics.tap(find.semantics.byLabel('Progress 78 out of 100'));
    expect(taps, 1);
    handle.dispose();
  });

  testWidgets('a tap shows a ripple: the card is a Material', (t) async {
    await t.pumpWidget(
      _app(
        HsDoorList(
          doors: [HsDoor(title: 'A', onTap: () {})],
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(HsDoorList),
        matching: find.byType(Material),
      ),
      findsWidgets,
    );
    expect(find.byType(InkWell), findsOneWidget);
  });
}
