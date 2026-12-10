// A day with nothing on it yet still carries the Progress card.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart' show todayLabel;
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart';
import 'package:openstrap_edge/ui2/theme.dart';

void main() {
  testWidgets('a bare today shows the Progress host', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: HomeScreen(data: HomeData(dayId: todayLabel()), hour: 9),
        ),
      ),
    );
    await t.pump();
    expect(find.byType(HsTodayProgressHost), findsOneWidget);
  });
}
