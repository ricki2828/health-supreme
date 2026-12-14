import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/simple_parts.dart';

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
    expect(h.hasFlag(SemanticsFlag.isHeader), isTrue);
    expect(find.byType(HsHeading), findsOneWidget);
    handle.dispose();
  });
}
