// Leftovers of the Supreme restyle: dialog titles, the profile button and the
// set number on the summary's Splits tab all take the Supreme type and accent.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/profile/profile.dart' show ProfileAvatar;
import 'package:openstrap_edge/ui2/ui2.dart';

Widget _app(Widget home) =>
    MaterialApp(theme: buildTheme(Brightness.light), home: home);

void main() {
  test('dialog titles use the app heading type', () {
    final d = buildTheme(Brightness.light).dialogTheme;
    expect(d.titleTextStyle?.fontFamily, F.head.fontFamily);
    expect(d.titleTextStyle?.fontSize, F.head.fontSize);
  });

  testWidgets('the profile button is Health lavender on every tab', (t) async {
    for (final accent in [C.domHome, C.domSleep, C.domHealth, C.domMove]) {
      await t.pumpWidget(
        _app(
          Scaffold(
            body: Center(child: ProfileAvatar(accent: accent)),
          ),
        ),
      );
      await t.pumpAndSettle();
      final box = t.widget<Container>(
        find.descendant(
          of: find.byType(ProfileAvatar),
          matching: find.byType(Container),
        ),
      );
      final p = P.of(t.element(find.byType(ProfileAvatar)));
      expect((box.decoration! as BoxDecoration).color, p.fill(C.health));
    }
  });

  testWidgets('set numbers on the Splits tab are lavender', (t) async {
    final at = DateTime(2026, 11, 24, 7);
    await t.pumpWidget(
      _app(
        ActivitySummary(
          ActivityResult(
            allActivities.firstWhere((a) => archOf(a) == Arch.strength),
            start: at,
            duration: const Duration(minutes: 30),
            strength: StrengthLog([
              LoggedSet('bench_press', 8, loadKg: 60, at: at),
            ]),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Splits'));
    await t.pumpAndSettle();
    final p = P.of(t.element(find.byType(ActivitySummary)));
    expect(t.widget<Text>(find.text('1')).style?.color, p.on(C.health));
  });
}
