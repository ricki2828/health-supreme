// Imported WHOOP history never leaves the app (D3): not to Health Connect, not
// to intervals.icu, not to the Health Supreme server, and not inside the
// Progress score that goes there. Each outbound path below has its own test so
// that taking one guard out fails exactly one test. SYNTHETIC data only (see
// fixtures/whoop_synth.dart): every number is made up for the test.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/data/whoop_source.dart';
import 'package:openstrap_edge/gps/route_models.dart';
import 'package:openstrap_edge/health/health_export.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/readiness_brief.dart';
import 'package:openstrap_edge/hs/start.dart' show hsRepository;
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/hs/workouts.dart' show hsUploadSource;
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:openstrap_edge/integrations/intervals_icu.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures/whoop_synth.dart';

const _channel = MethodChannel('flutter_health');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  var n = 0;
  final calls = <String>[];

  File file(String name, String body) =>
      File(p.join(tmp.path, '${n++}_$name'))..writeAsStringSync(body);

  /// What reached the platform health store: deletes and writes only.
  List<String> outbound() => [
    for (final c in calls)
      if (c == 'delete' || c.startsWith('write')) c,
  ];

  Future<void> freshDb() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await LocalDb.close();
    LocalDb.dbName = 'openstrap_whoop_guard_${n++}.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    calls.clear();
    SharedPreferences.setMockInitialValues({'health_sync': true});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call.method);
          return true;
        });
  }

  /// Three WHOOP nights from 2023-06-01 and one workout on 2023-06-02.
  Future<void> importWhoop() async {
    await WhoopImporter.importFiles([
      file(
        'physiological_cycles.csv',
        synthCyclesCsv(synthNights('2023-06-01', 3)),
      ).path,
      file(
        'workouts.csv',
        synthWorkoutsCsv([
          const SynthWorkout('2023-06-02 18:00:00', '2023-06-02 19:00:00'),
        ]),
      ).path,
    ]);
  }

  Map<String, Object?> session(String id, String source, DateTime start) => {
    'id': id,
    'start_ts': start.millisecondsSinceEpoch ~/ 1000,
    'end_ts':
        start.add(const Duration(minutes: 45)).millisecondsSinceEpoch ~/ 1000,
    'type': 'run',
    'status': 'done',
    'source': source,
    'calories': 400.0,
    'created_at': DateTime.now().millisecondsSinceEpoch,
  };

  Future<void> bandDay(String day) => LocalDb.putDayResult(
    dayId: day,
    algoVersion: kAlgoVersion,
    payloadJson: '{"scalars":{}}',
    windowJson: '{}',
    source: 'band',
  );

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('openstrap_whoop_guard');
  });

  tearDownAll(() async {
    await LocalDb.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  group('Health Connect', () {
    test(
      'exportAll sends nothing for imported WHOOP days and workouts',
      () async {
        await freshDb();
        // A first pass over an empty database: its one-off housekeeping delete
        // is not what this test is about and does not repeat on the next pass.
        await HealthExporter().exportAll(reset: true);
        calls.clear();

        await importWhoop();
        // The fixture really made WHOOP rows, or this proves nothing.
        expect(await LocalDb.whoopImportedDayIds(), isNotEmpty);
        final rows = await LocalDb.sessionsInRange(0, 4102444800);
        expect(rows.where((r) => r['source'] == 'whoop'), isNotEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        calls.clear();

        await HealthExporter().exportAll(reset: true);
        expect(
          outbound(),
          isEmpty,
          reason: 'a WHOOP day or workout reached the health store',
        );
      },
    );

    test(
      'control: the same pass does write a band day with a manual workout',
      () async {
        await freshDb();
        await bandDay('2023-07-10');
        await LocalDb.putSession(
          session('m1', 'manual', DateTime(2023, 7, 10, 12)),
        );
        await HealthExporter().exportAll(reset: true);
        expect(outbound(), contains('writeWorkoutData'));
      },
    );

    test(
      'a band day that also holds a WHOOP workout writes only the band one',
      () async {
        await freshDb();
        await bandDay('2023-07-10');
        await LocalDb.putSession(
          session('m1', 'manual', DateTime(2023, 7, 10, 9)),
        );
        await LocalDb.putSession(
          session('whoop_1', 'whoop', DateTime(2023, 7, 10, 15)),
        );
        await HealthExporter().exportAll(reset: true);
        expect(
          outbound().where((c) => c == 'writeWorkoutData'),
          hasLength(1),
          reason: 'the day pass wrote the WHOOP workout too',
        );
      },
    );

    test(
      'exportWorkout refuses a WHOOP row before it deletes anything',
      () async {
        await freshDb();
        final e = HealthExporter();
        final start = DateTime(2023, 7, 10, 12);
        expect(
          await e.exportWorkout(session('whoop_9', 'whoop', start)),
          isFalse,
        );
        // The id alone is enough: an edit that rewrote `source` must not unlock it.
        expect(
          await e.exportWorkout(session('whoop_9', 'manual', start)),
          isFalse,
        );
        expect(
          outbound(),
          isEmpty,
          reason: 'even a delete of the window is an outbound call',
        );
        // Control.
        expect(await e.exportWorkout(session('m9', 'manual', start)), isTrue);
        expect(outbound(), contains('writeWorkoutData'));
      },
    );

    test(
      'importing a workout does not start a Health Connect export',
      () async {
        await freshDb();
        await importWhoop();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(outbound(), isEmpty);
        final rows = await LocalDb.sessionsInRange(0, 4102444800);
        final id =
            rows.firstWhere((r) => r['source'] == 'whoop')['id'] as String;
        expect(await HealthExporter.exportWorkoutId(id), isFalse);
        expect(outbound(), isEmpty);
      },
    );
  });

  group('other outbound paths', () {
    test('the workout upload to the HS server skips WHOOP rows', () {
      Map<String, dynamic> row(String id, String source) => {
        'id': id,
        'source': source,
        'status': 'done',
      };
      expect(hsUploadSource(row('whoop_1', 'whoop')), isNull);
      // Id prefix alone.
      expect(hsUploadSource(row('whoop_1', 'manual')), isNull);
      expect(hsUploadSource(row('m1', 'manual')), 'manual');
    });

    test('intervals.icu upload skips a WHOOP workout, takes a manual one', () async {
      await freshDb();
      await LocalDb.putSession(
        session('whoop_2', 'whoop', DateTime(2023, 7, 10, 12)),
      );
      await LocalDb.putSession(
        session('m2', 'manual', DateTime(2023, 7, 10, 15)),
      );
      var sent = 0;
      final i = IntervalsIcu(
        client: MockClient.streaming((r, body) async {
          sent++;
          await body.drain<void>();
          return http.StreamedResponse(const Stream.empty(), 200);
        }),
        auth: const IntervalsAuth('i1', 'k', apiKey: true),
      );
      // A route for every id, so a skipped session is skipped by the guard and
      // not because it has nothing to upload.
      Future<WorkoutRoute?> route(String id) async => WorkoutRoute(
        sessionId: id,
        points: [
          for (var s = 0; s < 3; s++)
            RoutePoint(
              seq: s,
              tsMs: DateTime(2023, 7, 10, 12).millisecondsSinceEpoch + s * 1000,
              lat: 10 + s / 1000,
              lng: 20,
            ),
        ],
        hr: const [],
        distanceMeters: 300,
        movingSec: 60,
        splitsKm: const [],
        splitsMi: const [],
      );
      expect(await i.uploadWorkout('whoop_2', routeOf: route), isFalse);
      expect(sent, 0);
      expect(await i.uploadWorkout('m2', routeOf: route), isTrue);
      expect(sent, 1);
    });

    test('the read Health Supreme uses for the server score leaves imported days out', () async {
      await freshDb();
      // Three imported nights ending a few days ago: inside the 40-day window.
      final first = DateTime.now().subtract(const Duration(days: 6));
      String two(int v) => v.toString().padLeft(2, '0');
      await WhoopImporter.importFiles([
        file(
          'physiological_cycles.csv',
          synthCyclesCsv(
            synthNights(
              '${first.year}-${two(first.month)}-${two(first.day)}',
              3,
            ),
          ),
        ).path,
      ]);
      final ids = await LocalDb.whoopImportedDayIds();
      expect(ids, isNotEmpty);
      final repo = _DatedRepo([
        for (final id in ids)
          DateTime(
            int.parse(id.substring(0, 4)),
            int.parse(id.substring(5, 7)),
            int.parse(id.substring(8, 10)),
            12,
          ),
      ]);
      // Control: unguarded, the same chart puts values in the window.
      expect(
        (await hsProgressSeriesOf(repo)).recovery.whereType<double>(),
        isNotEmpty,
      );
      final out = await hsServerProgressSeries(repo);
      expect(out.recovery.whereType<double>(), isEmpty);
      expect(out.hrv.whereType<double>(), isEmpty);
    });

    test("Run and Gym's brief leaves an imported day out of its score", () async {
      SharedPreferences.setMockInitialValues({});
      await freshDb();
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final first = DateTime(now.year, now.month, now.day - 2);
      await WhoopImporter.importFiles([
        file(
          'physiological_cycles.csv',
          synthCyclesCsv(
            synthNights('${first.year}-${two(first.month)}-${two(first.day)}', 3),
          ),
        ).path,
      ]);
      final repo = _DatedRepo([
        for (final id in await LocalDb.whoopImportedDayIds())
          DateTime.parse('$id 12:00:00'),
      ]);
      // Control: unguarded, the imported days do count.
      final all = hsProgressAt(await hsProgressSeriesOf(repo), 0);
      expect(all.parts, greaterThan(0));
      expect((await HsReadinessBrief.readScore(repo))!.parts, 0);
    });

    test('an imported night puts nothing of its own in the brief', () async {
      SharedPreferences.setMockInitialValues({});
      await freshDb();
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final first = DateTime(now.year, now.month, now.day - 2);
      await WhoopImporter.importFiles([
        file(
          'physiological_cycles.csv',
          synthCyclesCsv(
            synthNights('${first.year}-${two(first.month)}-${two(first.day)}', 3),
          ),
        ).path,
      ]);
      final whoopDays = await LocalDb.whoopImportedDayIds();
      final today = '${now.year}-${two(now.month)}-${two(now.day)}';
      expect(whoopDays, contains(today));
      // Control: the stored rows are there for the taking.
      expect(
        (await LocalDb.metricSeries('rhr')).map((r) => r['date']),
        contains(today),
      );
      final was = hsRepository;
      addTearDown(() => hsRepository = was);
      hsRepository = _BriefRepo(today);
      final b = (await HsReadinessBrief.readStored(
        now.millisecondsSinceEpoch ~/ 1000,
      ))!;
      expect(
        [b.recovery, b.hrvMs, b.sleepMin, b.restingHr, b.strainToday, b.illness, b.sleepDebtMin],
        everyElement(isNull),
      );
    });

    test('sleep debt is left out while imported nights can be in it', () async {
      SharedPreferences.setMockInitialValues({});
      await freshDb();
      final now = DateTime.now();
      String label(int back) {
        final d = DateTime(now.year, now.month, now.day - back);
        String two(int v) => v.toString().padLeft(2, '0');
        return '${d.year}-${two(d.month)}-${two(d.day)}';
      }

      for (var i = 0; i < 7; i++) {
        await bandDay(label(i));
      }
      final was = hsRepository;
      addTearDown(() => hsRepository = was);
      hsRepository = _BriefRepo(label(0));
      Future<double?> debt() async => (await HsReadinessBrief.readStored(
        now.millisecondsSinceEpoch ~/ 1000,
      ))!.sleepDebtMin;
      expect(await debt(), 90, reason: 'control: band nights only');
      await WhoopImporter.importFiles([
        file(
          'physiological_cycles.csv',
          synthCyclesCsv(synthNights(label(20), 3)),
        ).path,
      ]);
      expect(await LocalDb.whoopImportedDayIds(), isNot(contains(label(0))));
      expect(await debt(), isNull);
    });

    test('start.dart builds the server score through that guarded read', () {
      final src = File('lib/hs/start.dart').readAsStringSync();
      expect(src, contains('hsServerProgressSeries('));
      expect(src, isNot(contains('hsProgressSeriesOf(')));
    });

    test('the Progress score for the server leaves WHOOP days out', () async {
      final now = DateTime.now();
      final days = [
        for (var b = 0; b < 40; b++) DateTime(now.year, now.month, now.day - b),
      ];
      String label(DateTime d) =>
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      // The newest ten days are WHOOP's.
      final whoopDays = {for (final d in days.take(10)) label(d)};
      final repo = _Repo(days);
      final all = await hsProgressSeriesOf(repo);
      final kept = await hsProgressSeriesOf(repo, excludeDays: whoopDays);
      // Newest slot last: control has values there, the guarded read has none.
      expect(all.recovery.last, isNotNull);
      expect(
        kept.recovery.sublist(kept.recovery.length - 10),
        everyElement(isNull),
      );
      expect(kept.recovery[kept.recovery.length - 11], isNotNull);
      expect(kept.hrv.sublist(kept.hrv.length - 10), everyElement(isNull));
    });
  });

  test('whoopImportedDayIds: WHOOP days only, not band days', () async {
    await freshDb();
    await importWhoop();
    await bandDay('2023-07-10');
    final ids = await LocalDb.whoopImportedDayIds();
    expect(ids, isNotEmpty);
    expect(ids, isNot(contains('2023-07-10')));
  });

  test('the shared recogniser', () {
    expect(isWhoopImportedSession({'source': 'whoop'}), isTrue);
    expect(
      isWhoopImportedSession({'id': 'whoop_5', 'source': 'manual'}),
      isTrue,
    );
    expect(isWhoopImportedSession({'id': 'm5', 'source': 'manual'}), isFalse);
    expect(isWhoopImportedSession(const {}), isFalse);
  });

  group('legacy window move', () {
    // An export read in the wrong zone left a WHOOP row at the wrong instant;
    // re-importing moves it. The old Health sample at that instant is removed
    // only when nothing of the user's own sits there.
    Future<void> legacyImport({required bool ownOverlap}) async {
      await freshDb();
      final legacyStart =
          DateTime(2023, 6, 2, 18).millisecondsSinceEpoch ~/ 1000;
      await LocalDb.putSession(
        session('whoop_$legacyStart', 'whoop', DateTime(2023, 6, 2, 18))
          ..['end_ts'] = legacyStart + 3600,
      );
      if (ownOverlap) {
        await LocalDb.putSession(
          session('own_1', 'band', DateTime(2023, 6, 2, 18, 10)),
        );
      }
      calls.clear();
      await WhoopImporter.importFiles([
        file(
          'physiological_cycles.csv',
          synthCyclesCsv(synthNights('2023-06-01', 3)),
        ).path,
        file(
          'workouts.csv',
          synthWorkoutsCsv([
            const SynthWorkout(
              '2023-06-02 18:00:00',
              '2023-06-02 19:00:00',
              zone: 'UTC+05:00',
            ),
          ]),
        ).path,
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }

    test('removes the stale sample when nothing of the user\'s is there',
        () async {
      await legacyImport(ownOverlap: false);
      expect(outbound(), contains('delete'));
    });

    test('leaves the user\'s own workout alone', () async {
      await legacyImport(ownOverlap: true);
      expect(outbound(), isEmpty);
    });
  });
}

/// Forty days of recovery, strain, resting HR, HRV and sleep. The values step by
/// age so a day's WHOOP-ness shows in the band; all invented.
class _Repo extends LocalRepository {
  _Repo(this.days);
  final List<DateTime> days;

  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => {
    'points': [
      for (var b = 0; b < days.length; b++)
        {
          't':
              DateTime(
                days[b].year,
                days[b].month,
                days[b].day,
                12,
              ).millisecondsSinceEpoch ~/
              1000,
          // WHOOP-era days (b < 10) read very differently from the rest.
          'v': b < 10 ? 90.0 + b : 50.0 + b % 7,
        },
    ],
  };

  @override
  Future<List<String>> availableDays() async => const [];
  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<Map<String, dynamic>> getJournalInsights({
    String range = '90d',
  }) async => const {};
  @override
  Future<Map<String, dynamic>> getDayHeart(String date) async => const {};
  @override
  Future<Map<String, dynamic>> getProfile() async => const {};
}

/// One value per date given, same on every metric.
class _DatedRepo extends LocalRepository {
  _DatedRepo(this.dates);
  final List<DateTime> dates;

  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => {
    'points': [
      for (final d in dates) {'t': d.millisecondsSinceEpoch ~/ 1000, 'v': 55.0},
    ],
  };

  @override
  Future<List<String>> availableDays() async => const [];
  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<Map<String, dynamic>> getJournalInsights({
    String range = '90d',
  }) async => const {};
  @override
  Future<Map<String, dynamic>> getDayHeart(String date) async => const {};
  @override
  Future<Map<String, dynamic>> getProfile() async => const {};
}

/// Today, with a settled night whose readiness is pinned.
class _BriefRepo extends LocalRepository {
  _BriefRepo(this.today);
  final String today;
  @override
  Future<Map<String, dynamic>> getToday() async => {
    'status': {'today': today, 'overnight_state': 'ready'},
    'daily': {
      'readiness': {'value': 77},
    },
  };
  @override
  Future<Map<String, dynamic>> getInsights() async => {
    'built_for_day': today,
    'illness': {'state': 'red', 'cusum': 6.0, 'date': today},
    'sleep_debt': {
      'value': {'debt_hours': 1.5},
    },
  };
}
