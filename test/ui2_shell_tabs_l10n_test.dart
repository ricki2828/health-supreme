// The tab bar speaks the user's language, visibly and to a screen reader.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

import 'support/bundled_fonts.dart';

Future<void> _pump(WidgetTester tester, Locale locale) =>
    tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AppShell(builder: (c, d) => const SizedBox.shrink()),
    ));

void main() {
  testWidgets('a German user gets a German tab bar', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, const Locale('de'));
    await tester.pumpAndSettle();
    for (final de in ['Heute', 'Schlaf', 'Aktivität', 'Gesundheit']) {
      expect(find.text(de), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^${RegExp.escape(de)}')),
          findsWidgets);
    }
    expect(find.text('Today'), findsNothing);
    expect(find.text('Activity'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Today|Activity')), findsNothing);
    semantics.dispose();
  });

  testWidgets('no two tabs share a label in any locale', (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      await _pump(tester, locale);
      await tester.pumpAndSettle();
      final c = tester.element(find.byType(AppShell));
      final labels = ShellDomain.values.map((d) => d.title(c)).toList();
      expect(labels.toSet().length, ShellDomain.values.length,
          reason: '$locale: $labels');
    }
  });

  // The bar has a fixed height and a pill of fixed width: a long word in any
  // language, at large text, must stay in it, on one line, and stay readable.
  for (final width in <double>[320, 360]) {
    for (final scale in <double>[1.0, 1.3, 2.0]) {
      testWidgets('every tab label sits in the pill: $width dp x$scale',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        // Real files: outside the test clock, or it never finishes.
        await tester.runAsync(loadFonts);
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final pill = find.byKey(const ValueKey('shell-tab-indicator'));
        for (final locale in AppLocalizations.supportedLocales) {
          await tester.pumpWidget(const SizedBox());
          await _pump(tester, locale);
          await tester.pumpAndSettle();
          final c = tester.element(find.byType(AppShell));
          for (final d in ShellDomain.values) {
            final label = find.text(d.title(c));
            await tester.tap(label);
            await tester.pumpAndSettle();
            final outer = tester.getRect(pill);
            // getRect includes any FittedBox shrink.
            final text = tester.getRect(label);
            final why = '$locale ${d.name}';
            expect(text.left, greaterThanOrEqualTo(outer.left), reason: why);
            expect(text.right, lessThanOrEqualTo(outer.right), reason: why);
            expect(text.bottom, lessThanOrEqualTo(outer.bottom), reason: why);
            // One line, and never tiny: 12 or more on the narrowest phone.
            final size =
                tester.widget<Text>(label).textScaler!.scale(13);
            expect(text.height, lessThan(size * 1.7), reason: why);
            expect(size, greaterThanOrEqualTo(12), reason: '$why: $size');
          }
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('grey pill; the picked tab is ink and bold, not purple',
      (tester) async {
    await _pump(tester, const Locale('en'));
    await tester.pumpAndSettle();
    final p = P.of(tester.element(find.text('Today')));
    final box = tester
        .widget<DecoratedBox>(find.byKey(const ValueKey('shell-tab-indicator')))
        .decoration as BoxDecoration;
    expect(box.color, p.card2);
    final on = tester.widget<Text>(find.text('Today')).style!;
    final off = tester.widget<Text>(find.text('Sleep')).style!;
    expect((on.color, on.fontWeight), (p.ink, FontWeight.w700));
    expect((off.color, off.fontWeight), (p.ink3, FontWeight.w600));
  });
}
