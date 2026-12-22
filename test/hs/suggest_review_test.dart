// H2: facts read from synthetic 1 Hz heart rate, and the filter every
// suggestion consumer goes through. No real health data.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:sqflite/sqflite.dart' show Database;

import 'package:openstrap_edge/hs/suggest_policy.dart';
import 'package:openstrap_edge/hs/suggest_review.dart';
import 'package:openstrap_edge/hs/suggestion_cards.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

import '../support/kit_icon_finder.dart';

int sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

/// Prefs whose reads wait for [gate].
class _Gated extends SharedPreferencesStorePlatform {
  _Gated(this.inner, this.gate);
  final SharedPreferencesStorePlatform inner;
  final Future<void> gate;
  @override
  Future<Map<String, Object>> getAll() => getAllWithParameters(
    GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')),
  );

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    await gate;
    return inner.getAllWithParameters(parameters);
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      inner.setValue(valueType, key, value);
  @override
  Future<bool> remove(String key) => inner.remove(key);
  @override
  Future<bool> clear() => clearWithParameters(
    ClearParameters(filter: PreferencesFilter(prefix: 'flutter.')),
  );
  @override
  Future<bool> clearWithParameters(ClearParameters parameters) =>
      inner.clearWithParameters(parameters);
}

/// Never touched: the fake review below answers every read itself.
class _NoDb implements Database {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

final _db = _NoDb();

class _Review extends HsSuggestionReview {
  _Review(this.rows, {required DateTime now}) : super(now: () => now);
  final Map<String, List<Map<String, dynamic>>> rows;
  @override
  Future<({int? rhr, int? max})> baselines(Database db, DateTime at) async =>
      (rhr: 55, max: 188);
  @override
  Future<List<Map<String, dynamic>>> hr(
    Database db,
    int start,
    int end,
  ) async => rows['$start'] ?? const [];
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
    }, now: now).facts(_db, s, rhr: 55, max: 188);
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
    final kept = await r.keep(_db, [strong, ghost, nap]);
    expect([for (final s in kept) s.id], ['strong', 'nap']);
  });

  test('a "Maybe" is listed but never notifies', () async {
    // 15 min with HR elevated for 60% of it: half credit twice, 3 of 4.
    final maybe = sug('maybe', evening, 15);
    final r = _Review({
      '${maybe.startTs}': samples(maybe.startTs, maybe.endTs, 142)
        ..asMap().forEach((i, row) {
          if (i % 5 >= 3) row['hr'] = 80;
        }),
    }, now: now);
    expect((await r.keep(_db, [maybe])).map((s) => s.id), ['maybe']);
    expect(await r.announce(_db, [maybe], [maybe]), isEmpty);
  });

  group('section', () {
    HsPlaced placed(
      String id,
      DateTime start, {
      int minutes = 42,
      double elevated = .9,
    }) => hsPlace([
      HsBoutFacts(
        id: id,
        start: start,
        end: start.add(Duration(minutes: minutes)),
        covered: .96,
        elevated: elevated,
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

    /// The SnackBar is up (its copy waits on one prefs read).
    Future<void> snack(WidgetTester t) async {
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
    }

    Future<void> runOut(WidgetTester t) async {
      for (var i = 0; i < 25; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      await t.pumpAndSettle();
    }

    testWidgets('Not a workout: hidden at once; undo stores nothing', (
      t,
    ) async {
      final discarded = await pump(t, [placed('a', evening)]);
      expect(find.text('42 min of raised heart rate'), findsOneWidget);
      await t.tap(find.text('Not a workout'));
      await t.pumpAndSettle();
      expect(find.text('42 min of raised heart rate'), findsNothing);
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
      expect(find.text('42 min of raised heart rate'), findsOneWidget);
      expect(await hsDismissals(), isEmpty);
      expect(discarded, isEmpty);
    });

    testWidgets('one dismissal is recorded once the undo runs out, and '
        'teaches no time', (t) async {
      final discarded = await pump(t, [placed('a', evening)]);
      await t.tap(find.text('Not a workout'));
      await snack(t);
      expect(
        find.textContaining('One more around 18:10 on another day'),
        findsOneWidget,
      );
      await runOut(t);
      expect(discarded, ['a']);
      expect([for (final d in await hsDismissals()) d.id], ['a']);
      expect(await hsLearned(), isEmpty);
    });

    testWidgets('a second day near the same time teaches it: "won\'t notify"', (
      t,
    ) async {
      SharedPreferences.setMockInitialValues({
        kHsSugRoutinesPref: ['2026-12-07|1095|old'],
      });
      await pump(t, [placed('a', evening)]);
      await t.tap(find.text('Not a workout'));
      await snack(t);
      expect(
        find.textContaining(
          "won't notify you now. They can still show as a Maybe",
        ),
        findsOneWidget,
      );
      await runOut(t);
      // 18:10 and 18:15: the learned time is their middle, rounded.
      expect([for (final l in await hsLearned()) l.minute], [18 * 60 + 13]);
    });

    testWidgets('the section goes away before the SnackBar: the tap stands', (
      t,
    ) async {
      final discarded = await pump(t, [placed('a', evening)]);
      // Holds the dismissal-list read the SnackBar copy waits on.
      final inner = SharedPreferencesStorePlatform.instance;
      final gate = Completer<void>();
      SharedPreferencesStorePlatform.instance = _Gated(inner, gate.future);
      addTearDown(() => SharedPreferencesStorePlatform.instance = inner);
      await t.tap(find.text('Not a workout'));
      await t.pump();
      expect(discarded, isEmpty, reason: 'fixture: still waiting on the read');
      await t.pumpWidget(const SizedBox());
      gate.complete();
      await t.pumpAndSettle();
      expect(discarded, ['a']);
      expect([for (final d in await hsDismissals()) d.id], ['a']);
    });

    testWidgets('the Maybe x dismisses and teaches nothing', (t) async {
      final maybe = placed('m', evening, minutes: 15, elevated: .6);
      expect(maybe.verdict.tier, HsTier.moderate);
      final discarded = await pump(t, [maybe]);
      await t.tap(findGlyph(LucideIcons.x));
      await snack(t);
      expect(find.text('Dismissed.'), findsOneWidget);
      await runOut(t);
      expect(discarded, ['m']);
      expect(await hsDismissals(), isEmpty);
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
      await t.tap(find.text('1 hidden'));
      await t.pumpAndSettle();
      expect(find.byType(HsSuggestionWhyScreen), findsOneWidget);
      expect(find.text('Hidden: Band signal under 50%'), findsOneWidget);
      expect(find.text('Band signal ≥ 80%: 18%'), findsOneWidget);
      expect(find.text('Shown as a card'), findsOneWidget);
    });

    testWidgets('why list: learned times can be removed; hidden ones can be '
        'reviewed anyway; an expired one shows no checks', (t) async {
      SharedPreferences.setMockInitialValues({
        kHsSugRoutinesPref: ['2026-12-06|430|x', '2026-12-07|440|y'],
      });
      final ghost = hsPlace([
        HsBoutFacts(
          id: 'g',
          start: night,
          end: night.add(const Duration(minutes: 30)),
          covered: .18,
          elevated: .5,
          suggestion: sug('g', night, 30),
        ),
        HsBoutFacts(
          id: 'old',
          start: DateTime(2026, 12, 5, 9),
          end: DateTime(2026, 12, 5, 9, 40),
          covered: 0,
          elevated: null,
          read: false,
          suggestion: sug('old', DateTime(2026, 12, 5, 9), 40),
        ),
      ], now);
      final reviewed = <String>[];
      var reloads = 0;
      // Tall enough that the lazy list builds every row.
      t.view.physicalSize = const Size(800, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: HsSuggestionWhyScreen(
            placed: ghost,
            onReview: (p) async => reviewed.add(p.id),
            reload: () async {
              reloads++;
              return ghost;
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Around 07:15 · 2 days'), findsOneWidget);
      expect(find.text('Hidden: older than 48 h'), findsOneWidget);
      expect(
        find.text('Heart rate not read: too old to ask about.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Duration ≥'),
        findsOneWidget,
        reason: 'the ghost only',
      );
      await t.tap(find.text('Review anyway').first);
      await t.pumpAndSettle();
      expect(reviewed, ['g']);
      await t.tap(find.text('Remove'));
      await t.pumpAndSettle();
      expect(await hsLearned(), isEmpty);
      expect(await hsDismissals(), isEmpty, reason: 'or the time re-forms');
      expect(find.text('Around 07:15 · 2 days'), findsNothing);
      expect(reloads, 2);
    });
  });
}
