// H2: facts read from synthetic 1 Hz heart rate, and the filter every
// suggestion consumer goes through. No real health data.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:openstrap_edge/hs/suggest_policy.dart';
import 'package:openstrap_edge/hs/suggest_review.dart';
import 'package:openstrap_edge/hs/suggestion_cards.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

int sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

class _Review extends HsSuggestionReview {
  _Review(this.rows, {required DateTime now}) : super(now: () => now);
  final Map<String, List<Map<String, dynamic>>> rows;
  @override
  Future<({int? rhr, int? max})> baselines() async => (rhr: 55, max: 188);
  @override
  Future<List<Map<String, dynamic>>> hr(int start, int end) async =>
      rows['$start'] ?? const [];
  @override
  Future<List<int>> routines() async => const [];
}

/// One sample a second over [from]..[to] at [bpm], none in [gaps].
List<Map<String, dynamic>> samples(
  int from,
  int to,
  int bpm, {
  bool Function(int s)? gap,
}) => [
  for (var t = from; t < to; t++)
    if (gap == null || !gap(t - from)) {'rec_ts': t, 'hr': bpm},
];

ActivitySuggestion sug(String id, DateTime start, int minutes) =>
    ActivitySuggestion(
      id: id,
      kind: ActivityKind.workout,
      startTs: sec(start),
      endTs: sec(start) + minutes * 60,
      revision: 0,
    );

void main() {
  final now = DateTime(2026, 12, 8, 21, 0);
  final evening = DateTime(2026, 12, 8, 18, 10);
  final night = DateTime(2026, 12, 8, 4, 1);

  test('facts: cover, elevated share and average from the samples', () async {
    final s = sug('e', evening, 40);
    // Half the seconds missing; of those present, 3 in 4 at 140, 1 in 4 at 90.
    final rows = samples(s.startTs, s.endTs, 140, gap: (i) => i.isOdd)
      ..asMap().forEach((i, r) {
        if (i % 4 == 0) r['hr'] = 90;
      });
    final f = await _Review({
      '${s.startTs}': rows,
    }, now: now).facts(s, rhr: 55, max: 188);
    expect(
      f.covered,
      closeTo(.5, .01),
      reason: 'a 1 Hz stream with every other second missing',
    );
    expect(f.elevated, closeTo(.75, .01));
    expect(f.avgBpm, 128);
    expect(f.trace, hasLength(40));
  });

  test('a ghost with 18% cover is kept out; the strong one stays', () async {
    final strong = sug('strong', evening, 42);
    final ghost = sug('ghost', night, 30);
    final r = _Review({
      '${strong.startTs}': samples(strong.startTs, strong.endTs, 142),
      '${ghost.startTs}': samples(ghost.startTs, ghost.startTs + 324, 150),
    }, now: now);
    final nap = ActivitySuggestion(
      id: 'nap',
      kind: ActivityKind.nap,
      startTs: 1,
      endTs: 2,
      revision: 0,
    );
    final kept = await r.keep([strong, ghost, nap]);
    expect([for (final s in kept) s.id], ['strong', 'nap']);
  });

  test('a "Maybe" is listed but never notifies', () async {
    final maybe = sug('maybe', DateTime(2026, 12, 8, 5, 0), 42);
    final r = _Review({
      '${maybe.startTs}': samples(maybe.startTs, maybe.endTs, 142),
    }, now: now);
    expect((await r.keep([maybe])).map((s) => s.id), ['maybe']);
    expect(await r.keep([maybe], strongOnly: true), isEmpty);
  });

  group('section', () {
    HsPlaced placed(String id, DateTime start, {int minutes = 42}) => hsPlace([
      HsBoutFacts(
        id: id,
        start: start,
        end: start.add(Duration(minutes: minutes)),
        covered: .96,
        elevated: .9,
        avgBpm: 142,
        restingBpm: 55,
        maxBpm: 188,
        trace: [for (var i = 0; i < minutes; i++) 120.0 + i % 9],
      ),
    ], now).single;

    Future<List<String>> pump(WidgetTester t, List<HsPlaced> list) async {
      final discarded = <String>[];
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: HsSuggestionSection(
                placed: list,
                onLabel: (_) {},
                onDiscard: (id) async => discarded.add(id),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      return discarded;
    }

    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('Not a workout: hidden, filter learned, undo restores both', (
      t,
    ) async {
      final discarded = await pump(t, [placed('a', evening)]);
      expect(find.text('42 min of raised heart rate'), findsOneWidget);
      await t.tap(find.text('Not a workout'));
      await t.pumpAndSettle();
      expect(find.text('42 min of raised heart rate'), findsNothing);
      expect(await hsRoutines(), [18 * 60 + 10]);
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
      expect(find.text('42 min of raised heart rate'), findsOneWidget);
      expect(await hsRoutines(), isEmpty);
      expect(discarded, isEmpty);
    });

    testWidgets('Not a workout: discarded once the 4 s undo runs out', (
      t,
    ) async {
      final discarded = await pump(t, [placed('a', evening)]);
      await t.tap(find.text('Not a workout'));
      await t.pump();
      for (var i = 0; i < 50; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      await t.pumpAndSettle();
      expect(discarded, ['a']);
      expect(await hsRoutines(), [18 * 60 + 10]);
    });

    testWidgets('hidden ones: a count, and a why list with every check', (
      t,
    ) async {
      final ghost = hsPlace([
        HsBoutFacts(
          id: 'g',
          start: night,
          end: night.add(const Duration(minutes: 30)),
          covered: .18,
          elevated: .5,
        ),
      ], now).single;
      await pump(t, [placed('a', evening), ghost]);
      await t.tap(find.text('1 weak signal hidden'));
      await t.pumpAndSettle();
      expect(find.byType(HsSuggestionWhyScreen), findsOneWidget);
      expect(find.text('Hidden: Band signal under 50%'), findsOneWidget);
      expect(find.text('Band signal ≥ 80%: 18%'), findsOneWidget);
      expect(find.text('Shown as a card'), findsOneWidget);
    });
  });
}
