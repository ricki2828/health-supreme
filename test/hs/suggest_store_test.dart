// H2 through the store: the review reads the store's own database (real
// decoded_onehz and metric_series rows, made up here), the notification cap
// matches the list, and a broken filter fails the way each consumer needs.
// Synthetic data only.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/suggest_policy.dart';
import 'package:openstrap_edge/hs/suggest_review.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

int sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

/// Places nothing: every read throws.
class _Broken extends HsSuggestionReview {
  const _Broken();
  @override
  Future<List<HsPlaced>> place(
    Database db,
    List<ActivitySuggestion> all, {
    DateTime? at,
  }) async => throw const FormatException('bad profile: age=99 max_hr=201');
}

void main() {
  late Database db;
  late ActivityStore store;
  // A fixed local evening, so active hours hold in any CI timezone.
  final now = DateTime(2026, 12, 8, 21, 0);
  final nowTs = sec(now);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  Future<void> wipe() async {
    await LocalDb.close();
    await databaseFactory.deleteDatabase(
      p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      // Typed max HR 188, as #53's zones screen stores it.
      'local_profile_json': '{"age": 40, "max_hr": 188}',
    });
    LocalDb.dbName = 'hs_suggest_store_test.db';
    await wipe();
    db = await LocalDb.instance;
    await db.update('activity_review_meta', {
      'activated_at': nowTs - 7 * 86400,
    });
    await db.insert('metric_series', {
      'date': '2026-12-08',
      'key': 'rhr',
      'value': 55.0,
    });
    store = ActivityStore(db);
    ActivityStore.review = const HsSuggestionReview();
  });
  tearDown(() async {
    ActivityStore.review = null;
    await wipe();
  });

  var counter = 0;
  Future<void> beat(DateTime start, int minutes, int bpm) async {
    final b = db.batch();
    for (var t = sec(start); t < sec(start) + minutes * 60; t++) {
      b.insert('decoded_onehz', {
        'device_id': '',
        'ts_ms': t * 1000,
        'rec_ts': t,
        'counter': counter++,
        'hr': bpm,
      });
    }
    await b.commit(noResult: true);
  }

  Future<List<ActivitySuggestion>> detect(List<(DateTime, int)> bouts) =>
      store.reconcile(ActivityKind.workout, [
        for (final (s, m) in bouts)
          {
            'start': sec(s),
            'end': sec(s) + m * 60,
            'duration_min': m,
            'sport': 'other',
          },
      ]);

  test('reads heart rate and resting HR from the store database', () async {
    final at = DateTime(2026, 12, 8, 18, 10);
    await beat(at, 40, 142);
    await detect([(at, 40)]);
    final placed = await store.reviewed(nowTs: nowTs);
    final f = placed.single.verdict.facts;
    expect(f.covered, closeTo(1, .01));
    expect(f.restingBpm, 55);
    expect(f.maxBpm, 188);
    expect(f.avgBpm, 142);
    expect(placed.single.verdict.tier, HsTier.strong);
    expect(f.suggestion?.id, placed.single.id);
  });

  test('an expired bout is placed without its heart rate read', () async {
    final at = DateTime(2026, 12, 5, 18, 10);
    await beat(at, 40, 142);
    await detect([(at, 40)]);
    final p = (await store.reviewed(nowTs: nowTs)).single;
    expect(p.hidden, HsHidden.expired);
    expect(p.verdict.facts.read, isFalse);
    expect(p.verdict.facts.covered, 0, reason: 'never read');
  });

  test('the notification cap is the list cap: a third strong one that '
      'day is hidden, so it does not notify', () async {
    final a = DateTime(2026, 12, 8, 7, 0);
    final b = DateTime(2026, 12, 8, 12, 0);
    final c = DateTime(2026, 12, 8, 17, 0);
    await beat(a, 40, 150);
    await beat(b, 40, 150);
    // 15 min: half credit on duration, 3.5 of 4, still strong, but third.
    await beat(c, 15, 150);
    await detect([(a, 40), (b, 40)]);
    final third = await detect([(c, 15)]);
    expect(
      (await store.reviewed(nowTs: nowTs))
          .firstWhere((p) => p.id == third.single.id)
          .verdict
          .tier,
      HsTier.strong,
    );
    final placed = {
      for (final p in await store.reviewed(nowTs: nowTs)) p.id: p,
    };
    expect(placed[third.single.id]!.hidden, HsHidden.dailyCap);
    expect(await store.toAnnounce(third, nowTs: nowTs), isEmpty);
  });

  test('a strong one alone notifies', () async {
    final a = DateTime(2026, 12, 8, 18, 0);
    await beat(a, 40, 150);
    final created = await detect([(a, 40)]);
    expect((await store.toAnnounce(created, nowTs: nowTs)).map((s) => s.id), [
      created.single.id,
    ]);
  });

  test(
    'a broken filter: the list keeps everything, nothing notifies',
    () async {
      final a = DateTime(2026, 12, 8, 18, 0);
      await beat(a, 40, 150);
      final created = await detect([(a, 40)]);
      ActivityStore.review = const _Broken();
      final logged = <String>[];
      final print0 = debugPrint;
      debugPrint = (m, {wrapWidth}) => logged.add('$m');
      addTearDown(() => debugPrint = print0);
      expect((await store.pending(nowTs: nowTs)).map((s) => s.id), [
        created.single.id,
      ], reason: 'a broken filter must not empty the list');
      expect(
        await store.toAnnounce(created, nowTs: nowTs),
        isEmpty,
        reason: 'nor may it notify unfiltered bouts',
      );
      expect(logged.where((m) => m.startsWith('hs_suggest')), [
        startsWith('hs_suggest: list filter failed'),
        startsWith('hs_suggest: notify filter failed'),
      ], reason: 'a dead path leaves a trace');
      expect(
        logged.join('\n'),
        isNot(anyOf(contains('age=99'), contains('201'))),
        reason: "the error's text never reaches the log",
      );
    },
  );

  test('an unreadable profile: max HR is skipped, logged without its '
      'contents', () async {
    SharedPreferences.setMockInitialValues({
      'local_profile_json': '{"age": 99, "max_hr": 201, "weight": 8',
    });
    final logged = <String>[];
    final print0 = debugPrint;
    debugPrint = (m, {wrapWidth}) => logged.add('$m');
    addTearDown(() => debugPrint = print0);
    final b = await const HsSuggestionReview().baselines(db, now);
    expect(b.rhr, 55);
    expect(logged, ['hs_suggest: max HR read failed (FormatException)']);
  });
}
