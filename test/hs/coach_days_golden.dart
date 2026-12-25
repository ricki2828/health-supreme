// Run by the CI "goldens" job: other sports for the coach.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/activities.dart';
import 'package:openstrap_edge/hs/fixed_days.dart';
import 'package:openstrap_edge/hs/suggest_policy.dart';
import 'package:openstrap_edge/hs/suggestion_cards.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../packages/supreme_overlay/test/fixtures.dart';
import '../support/bundled_fonts.dart';
import 'coach_fakes.dart';
import 'hs_fakes.dart';

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final server = CoachServer()
    ..fixed = [
      {...kCoachDay, 'missed': <String>[]},
      {'slot_id': 'club', 'weekday': 2, 'time': '19:00', 'title': 'Hockey', 'match': false, 'kind': 'hockey'},
      {'slot_id': 'swim', 'weekday': 5, 'time': '09:00', 'title': 'Swim', 'match': false, 'kind': 'swim'},
    ]
    ..slots = [slot('fx-legs-20261123', '2026-11-23', 'fixed', 'Gym', '60 min')];
  final at = DateTime(2026, 11, 23, 19, 5);
  final placed = hsPlace([
    HsBoutFacts(
      id: 'a', start: at, end: at.add(const Duration(minutes: 70)), covered: .97, elevated: .9,
      avgBpm: 142, restingBpm: 55, maxBpm: 188, trace: [for (var i = 0; i < 70; i++) 120.0 + i % 9],
    ),
  ], kNow);

  for (final screen in ['what', 'played', 'days', 'edit']) {
    for (final scale in [1.0, 1.3]) {
      final name = 'coach_$screen${scale == 1 ? '' : '_x13'}';
      testWidgets(name, (t) async {
        t.view.physicalSize = const Size(360 * 2, 860 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final host = hostFor(server, MemoryTokens('tok'));
        late HsActivities model;
        await t.runAsync(() async {
          await host.load();
          model = HsActivities(host: host, strap: CoachRows(), now: () => kNow);
        });
        Widget page(Widget w) => Scaffold(
            body: SafeArea(child: ListView(padding: const EdgeInsets.all(S.x4), children: [w])));
        await t.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.dark),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
            child: child!,
          ),
          home: switch (screen) {
            'what' => page(HsSuggestionSection(
                placed: placed, onLabel: (_) {}, onDiscard: (_) async {}, onName: (_, _, _) async {})),
            'played' => page(HsCoachDays(host: host, model: model)),
            _ => HsFixedDaysScreen(host: host),
          },
        ));
        await t.pumpAndSettle();
        if (screen == 'what') {
          await t.tap(find.text('Hockey'));
          await t.tap(find.text('Hard'));
        } else if (screen == 'edit') {
          await t.tap(find.text('Gym, legs'));
        }
        await t.pumpAndSettle();
        if (screen == 'played') expect(find.text('Did you go to the gym yesterday?'), findsOneWidget);
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
      });
    }
  }
}
