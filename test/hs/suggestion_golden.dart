// Run by the CI "goldens" job: detected efforts on the Activity tab (H2) and
// the "why shown or hidden" list. All figures are made up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/suggest_policy.dart';
import 'package:openstrap_edge/hs/suggestion_cards.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/bundled_fonts.dart';

final _now = DateTime(2026, 12, 8, 21, 0);

HsBoutFacts _bout(
  String id,
  DateTime start,
  int minutes, {
  double covered = .96,
  double? elevated = .9,
  int? avg = 142,
  bool read = true,
}) => HsBoutFacts(
  read: read,
  suggestion: ActivitySuggestion(
    id: id,
    kind: ActivityKind.workout,
    startTs: start.millisecondsSinceEpoch ~/ 1000,
    endTs: start.add(Duration(minutes: minutes)).millisecondsSinceEpoch ~/ 1000,
    revision: 0,
  ),
  id: id,
  start: start,
  end: start.add(Duration(minutes: minutes)),
  covered: covered,
  elevated: elevated,
  avgBpm: avg,
  restingBpm: 54,
  maxBpm: 188,
  sport: id == 'strong' ? 'cycling' : null,
  trace: [
    for (var i = 0; i < minutes; i++)
      i == 20
          ? null
          : 96 +
                50 *
                    (i < 6
                        ? i / 6
                        : i > minutes - 6
                        ? (minutes - i) / 6
                        : 1) +
                i % 5,
  ],
);

final _placed = hsPlace([
  _bout('strong', DateTime(2026, 12, 8, 18, 10), 42),
  _bout('maybe', DateTime(2026, 12, 8, 12, 18), 15, elevated: .6, avg: 118),
  _bout('ghost', DateTime(2026, 12, 8, 4, 1), 30, covered: .18, avg: null),
  _bout('spike', DateTime(2026, 12, 8, 8, 15), 11, avg: 109),
  _bout('old', DateTime(2026, 12, 6, 9, 0), 30, read: false),
], _now);

void main() {
  setUpAll(loadFonts);
  // Two made-up dismissals near 07:15 on different days: one learned time.
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'hs_suggestion_routines': ['2026-12-05|430|a', '2026-12-06|440|b'],
    }),
  );

  final screens = <String, Widget Function()>{
    'section': () => Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(S.x4),
          child: HsSuggestionSection(
            placed: _placed,
            onLabel: (_) {},
            onDiscard: (_) async {},
          ),
        ),
      ),
    ),
    'why': () => HsSuggestionWhyScreen(placed: _placed, onReview: (_) async {}),
  };

  for (final screen in screens.entries) {
    for (final scale in [1.0, 1.3]) {
      final suffix = scale == 1 ? '' : '_x13';
      testWidgets('${screen.key}$suffix', (t) async {
        final tall = screen.key == 'why' ? 2400 : 1100;
        t.view.physicalSize = Size(360 * 2, tall * 2.0);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(Brightness.light),
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: screen.value(),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 200));
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/h2_${screen.key}$suffix.png'),
        );
      });
    }
  }
}
