// Imported WHOOP history stays out of the two other outbound paths (D3 review
// of #74): what the AI coach and the briefings are handed, and the database
// slice an issue report uploads. The user's own CSV and local screens keep the
// rows. SYNTHETIC data only (fixtures/whoop_synth.dart).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ai/briefing_engine.dart';
import 'package:openstrap_edge/coach/coach_db.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion;
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/data/recent_slice.dart';
import 'package:openstrap_edge/hs/timeline.dart';
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures/whoop_synth.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

const _bandDay = '2026-01-10';
const _whoopDay = '2023-06-02';

int _t(String date) =>
    DateTime.parse('$date 12:00:00').millisecondsSinceEpoch ~/ 1000;

/// A cross-day rollup shaped like `crossday_pipeline`'s: imported nights
/// (2023-06-01..03) and one band night. SYNTHETIC numbers.
final Map<String, Object?> _crossday = {
  'computed_at_marker': true,
  'n_days': 4,
  'recent': [
    for (final d in ['2023-06-01', '2023-06-02', _bandDay])
      {
        'date': d,
        'rhr': 50,
        'unsettled': false,
        'illness': false,
        'anomaly': false,
        'temp': false,
      },
  ],
  'regularity': {
    'value': {
      'value': 81.0,
      'pairs': [
        {'day_index': 1, 'prev_date': '2023-06-01', 'date': '2023-06-02'},
        {'day_index': 3, 'prev_date': '2026-01-09', 'date': _bandDay},
      ],
    },
  },
  'illness': {
    'value': {'state': 'green', 'since': '2023-06-03'},
  },
  'sleep_debt': {
    'value': {'minutes': 42},
  },
  'by_day': {'2023-06-03': 51, _bandDay: 52},
  'last_t': _t('2023-06-02'),
};

/// Every imported day this cell names: a YYYY-MM-DD label anywhere in a
/// string, or a unix time (seconds or ms) that falls on one.
List<String> _named(Object? cell, Set<String> days) {
  final out = <String>[];
  void walk(Object? v) {
    if (v is String) {
      for (final m in RegExp(r'\d{4}-\d{2}-\d{2}').allMatches(v)) {
        if (days.contains(m[0])) out.add(m[0]!);
      }
      final t = v.trimLeft();
      if (t.startsWith('{') || t.startsWith('[')) {
        try {
          walk(jsonDecode(v));
        } catch (_) {}
      }
    } else if (v is num) {
      final ms = v >= 1e9 && v < 4e9
          ? v * 1000
          : (v >= 1e12 && v < 4e12 ? v : null);
      if (ms != null) {
        final d = dayLabelOf(DateTime.fromMillisecondsSinceEpoch(ms.toInt()));
        if (days.contains(d)) out.add('$d (epoch $v)');
      }
    } else if (v is Map) {
      for (final e in v.entries) {
        walk('${e.key}');
        walk(e.value);
      }
    } else if (v is List) {
      v.forEach(walk);
    }
  }

  walk(cell);
  return out;
}

class _Chart extends LocalRepository {
  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => {
    'points': [
      for (var d = 1; d <= 20; d++)
        {'t': _t('2026-09-${d.toString().padLeft(2, '0')}'), 'v': 50 + d % 3},
      {'t': _t('2026-10-01'), 'v': 55},
    ],
    'algo_breaks': const [],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  var n = 0;

  File file(String name, String body) =>
      File(p.join(tmp.path, '${n++}_$name'))..writeAsStringSync(body);

  Map<String, Object?> session(String id, String source, int startSec) => {
    'id': id,
    'start_ts': startSec,
    'end_ts': startSec + 2700,
    'type': 'run',
    'status': 'done',
    'source': source,
    'calories': 400.0,
    'created_at': DateTime.now().millisecondsSinceEpoch,
  };

  /// Three WHOOP nights, a WHOOP workout, a WHOOP day with curves, one band
  /// day, a band session and a WHOOP workout that sits on the band day.
  Future<void> seed() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await CoachDb.close();
    await LocalDb.close();
    LocalDb.dbName = 'openstrap_whoop_egress_${n++}.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    SharedPreferences.setMockInitialValues({});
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
    // A WHOOP day that carries curves, so v_series / v_hypnogram have rows.
    await LocalDb.putDayResult(
      dayId: '2023-06-09',
      algoVersion: kAlgoVersion,
      payloadJson: jsonEncode({
        'imported': true,
        'source': 'whoop_export',
        'series': {
          'hr_curve': [
            {'t': _t('2023-06-09'), 'v': 61},
            {'t': _t('2023-06-09') + 60, 'v': 62},
          ],
          'hypnogram': [
            {
              'start': _t('2023-06-09'),
              'end': _t('2023-06-09') + 600,
              'stage': 'deep',
            },
          ],
        },
      }),
      windowJson: '{}',
      finalized: true,
      source: 'whoop_export',
      rhr: 48,
      series: {'rhr': 48},
    );
    await LocalDb.putDayResult(
      dayId: _bandDay,
      algoVersion: kAlgoVersion,
      payloadJson: jsonEncode({
        'series': {
          'hr_curve': [
            {'t': _t(_bandDay), 'v': 70},
            {'t': _t(_bandDay) + 60, 'v': 71},
          ],
        },
      }),
      windowJson: '{}',
      finalized: true,
      source: 'band',
      rhr: 52,
      series: {'rhr': 52},
    );
    await LocalDb.putSession(session('band_1', 'band', _t(_bandDay)));
    final raw = await LocalDb.instance;
    for (final id in ['band_1', 'plain_whoop']) {
      await raw.insert('session_sensor', {'session_id': id, 'source': 'band'});
      await raw.insert('session_score_mask', {'session_id': id});
      await raw.insert('workout_split', {
        'session_id': id,
        'km': 1,
        'meters': 1000.0,
        'duration_sec': 300,
      });
    }
    for (final k in ['crossday_input', 'rolling_artifact', 'rolling']) {
      await raw.insert('baselines', {
        'key': k,
        'payload_json': '{}',
        'updated_at': 1,
      });
    }
    // The cross-day rollup in its real shape: per-date `recent` rows and
    // per-night `regularity.value.pairs` that name imported nights, a dated
    // leaf and an epoch on an imported day, next to band rows and aggregates.
    await raw.insert('baselines', {
      'key': 'crossday',
      'payload_json': jsonEncode(_crossday),
      'updated_at': 1,
    });
    await raw.insert('baselines', {
      'key': 'dated_value',
      'payload_json': jsonEncode({
        'value': {'on': '2023-06-01', 'v': 3},
        'n': 2,
      }),
      'updated_at': 1,
    });
    await raw.insert('baselines', {
      'key': 'movement_floor',
      'payload_json': jsonEncode({
        'floor_g': 0.012,
        'frozen_on': '2023-06-03',
        'days': 14,
      }),
      'updated_at': 1,
    });
    for (final d in ['2023-06-01', _bandDay]) {
      await raw.insert('notifications', {
        'id': 'n_$d',
        'kind': 'insight',
        'title': 't',
        'body': 'b',
        'date': d,
        'created_at': 1,
      });
    }
    await raw.insert('metric_series', {
      'date': _bandDay,
      'key': 'whoop_recovery',
      'value': 9,
    });
    await LocalDb.putSession(session('whoop_9', 'whoop', _t(_bandDay) + 7200));
    // Each way a row is recognised, alone: the id prefix with a band-looking
    // source, and the source with an id that has no prefix.
    await LocalDb.putSession(
      session('whoop_idonly', 'manual', _t(_bandDay) + 14400),
    );
    await LocalDb.putSession(
      session('plain_whoop', 'whoop', _t(_bandDay) + 21600),
    );
  }

  Future<List<String>> coach(
    String sql,
    String col, {
    ({String day, num? readiness})? today,
  }) async {
    final out = jsonDecode(
      await CoachDb.runCoachSql(sql, today: today),
    ) as Map<String, dynamic>;
    expect(out['error'], isNull, reason: '$out');
    return [for (final r in out['rows'] as List) '${(r as Map)[col]}'];
  }

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('openstrap_whoop_egress');
  });

  tearDownAll(() async {
    await CoachDb.close();
    await LocalDb.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('AI coach', () {
    test('control: the local views still hold the WHOOP rows', () async {
      await seed();
      final db = await LocalDb.instance;
      final days = [
        for (final r in await db.rawQuery('SELECT date FROM v_daily'))
          r['date'],
      ];
      expect(days, contains(_whoopDay));
      expect(days, contains(_bandDay));
      final ids = [
        for (final r in await db.rawQuery('SELECT id FROM v_sessions')) r['id'],
      ];
      expect(ids, contains('whoop_9'));
    });

    test('v_daily and v_metric serve no imported day', () async {
      await seed();
      final daily = await coach('SELECT date FROM v_daily', 'date');
      expect(daily, [_bandDay]);
      final metric = await coach(
        "SELECT DISTINCT date FROM v_metric WHERE key = 'rhr'",
        'date',
      );
      expect(metric, [_bandDay]);
    });

    test('v_series and v_hypnogram serve no imported day', () async {
      await seed();
      final db = await LocalDb.instance;
      // control: the full view does hold the WHOOP day's curves
      expect(
        (await db.rawQuery(
          "SELECT 1 FROM v_series WHERE date = '2023-06-09' LIMIT 1",
        )).length,
        1,
      );
      expect(await coach('SELECT DISTINCT date FROM v_series', 'date'), [
        _bandDay,
      ]);
      expect(await coach('SELECT date FROM v_hypnogram', 'date'), isEmpty);
    });

    test('v_sessions drops WHOOP workouts, even on a band day', () async {
      await seed();
      expect(await coach('SELECT id FROM v_sessions ORDER BY id', 'id'), [
        'band_1',
      ]);
    });

    test('the pinned-today path serves the same filtered rows', () async {
      await seed();
      final daily = await coach(
        'SELECT date FROM v_daily ORDER BY date',
        'date',
        today: (day: _bandDay, readiness: 70),
      );
      expect(daily, [_bandDay]);
      final metric = await coach(
        "SELECT DISTINCT date FROM v_metric WHERE key = 'rhr'",
        'date',
        today: (day: _bandDay, readiness: 70),
      );
      expect(metric, [_bandDay]);
    });

    test('no coach view names an imported day, in any column', () async {
      await seed();
      final days = await LocalDb.whoopImportedDayIds();
      expect(days, containsAll(['2023-06-01', '2023-06-02', '2023-06-03']));
      // control: the stored rows do name them
      final db = await LocalDb.instance;
      expect(
        _named(await db.rawQuery('SELECT * FROM baselines'), days),
        isNotEmpty,
      );
      expect(
        _named(await db.rawQuery('SELECT * FROM notifications'), days),
        isNotEmpty,
      );
      for (final today in [null, (day: _bandDay, readiness: 70)]) {
        for (final v in CoachDb.allowedViews) {
          final out = jsonDecode(
            await CoachDb.runCoachSql('SELECT * FROM $v', today: today),
          ) as Map<String, dynamic>;
          expect(out['error'], isNull, reason: '$v $out');
          expect(_named(out['rows'], days), isEmpty, reason: '$v today=$today');
        }
      }
      // The band's own rows still reach it.
      expect(await coach('SELECT date FROM v_insights', 'date'), [_bandDay]);
      // A row stays when what the view serves of it is undated: the rollup's
      // dated lists are not among its columns.
      expect(
        await coach('SELECT key FROM v_baselines', 'key'),
        containsAll(['crossday', 'rolling']),
      );
      expect(
        await coach('SELECT key FROM v_baselines', 'key'),
        isNot(contains('dated_value')),
      );
    });

    test('raw tables are still refused after the views are shadowed', () async {
      await seed();
      final out = jsonDecode(
        await CoachDb.runCoachSql('SELECT * FROM metric_series_version'),
      ) as Map<String, dynamic>;
      expect(out['error'], isNotNull);
    });
  });

  group('briefing', () {
    test('control: without an exclusion the sweep reads every day', () async {
      final s = await collectSweepSeries(_Chart(), DateTime(2026, 10, 1, 12));
      expect(s.first.history.length, 20);
    });

    test('imported days are not in the sweep history', () async {
      final s = await collectSweepSeries(
        _Chart(),
        DateTime(2026, 10, 1, 12),
        excludeDays: {'2026-09-03', '2026-09-04'},
      );
      expect(s.first.history.length, 18);
    });

    test('the engine hands the imported days to the inputs', () async {
      // generate() builds the inputs; a missing hand-off there is what this
      // pins, read from the source because the real engine needs a model.
      final src = File('lib/ai/briefing_engine.dart').readAsStringSync();
      final call = src.substring(
        src.indexOf('await collectBriefingInputs(repo, period'),
      );
      expect(
        call.substring(0, 200),
        contains('excludeDays: await importedDays()'),
      );
      expect(
        src,
        contains('importedDays =\n      LocalDb.whoopImportedDayIds'),
      );
    });
  });

  group('issue report slice', () {
    test('drops WHOOP days and workouts, keeps the rest', () async {
      await seed();
      final dir = await Directory.systemTemp.createTemp('whoop_slice_');
      final provider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(dir.path);
      try {
        final path = await exportRecentSlice(now: DateTime(2026, 1, 12));
        final out = await databaseFactory.openDatabase(
          path,
          options: OpenDatabaseOptions(readOnly: true),
        );
        try {
          Future<List<Object?>> col(String sql) async => [
            for (final r in await out.rawQuery(sql)) r.values.first,
          ];
          expect(await col('SELECT day_id FROM day_result'), [_bandDay]);
          expect(await col('SELECT DISTINCT date FROM metric_series'), [
            _bandDay,
          ]);
          expect(await col('SELECT date FROM metric_series_version'), [
            _bandDay,
          ]);
          expect(await col('SELECT id FROM sessions'), ['band_1']);
          for (final t in [
            'session_sensor',
            'session_score_mask',
            'workout_split',
          ]) {
            expect(await col('SELECT session_id FROM $t'), [
              'band_1',
            ], reason: t);
          }
          expect(await col('SELECT key FROM baselines ORDER BY key'), [
            'crossday',
            'dated_value',
            'movement_floor',
            'rolling',
          ]);
          expect(
            await col("SELECT key FROM metric_series WHERE key LIKE 'whoop%'"),
            isEmpty,
          );
        } finally {
          await out.close();
        }
        // The live database keeps everything.
        final live = await LocalDb.instance;
        expect(
          (await live.rawQuery("SELECT 1 FROM sessions WHERE id = 'whoop_9'"))
              .length,
          1,
        );
      } finally {
        PathProviderPlatform.instance = provider;
        await dir.delete(recursive: true);
      }
    });
  });

  group('issue report slice, every column', () {
    test('no table names an imported day, not even in free pages', () async {
      await seed();
      final days = await LocalDb.whoopImportedDayIds();
      expect(days, containsAll(['2023-06-01', '2023-06-02', '2023-06-03']));
      final dir = await Directory.systemTemp.createTemp('whoop_slice_all_');
      final provider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(dir.path);
      try {
        final path = await exportRecentSlice(now: DateTime(2026, 1, 12));
        final out = await databaseFactory.openDatabase(
          path,
          options: OpenDatabaseOptions(readOnly: true),
        );
        try {
          final tables = [
            for (final r in await out.rawQuery(
              "SELECT name FROM sqlite_master WHERE type = 'table' "
              "AND name NOT LIKE 'sqlite_%'",
            ))
              r['name'] as String,
          ];
          for (final t in tables) {
            expect(
              _named(await out.rawQuery('SELECT * FROM "$t"'), days),
              isEmpty,
              reason: t,
            );
          }
          // The rollup is scrubbed, not dropped: band rows and aggregates stay.
          final cd = jsonDecode(
            (await out.rawQuery(
                  "SELECT payload_json FROM baselines WHERE key = 'crossday'",
                )).single['payload_json']
                as String,
          ) as Map<String, dynamic>;
          expect([for (final r in cd['recent'] as List) r['date']], [_bandDay]);
          final reg = cd['regularity']['value'] as Map;
          expect(reg['value'], 81.0);
          expect([for (final p in reg['pairs'] as List) p['date']], [_bandDay]);
          expect(cd['illness']['value'], {'state': 'green'});
          expect(cd['sleep_debt'], {
            'value': {'minutes': 42},
          });
          expect(cd['n_days'], 4);
          expect(cd.containsKey('last_t'), isFalse);
          expect(cd['by_day'], {_bandDay: 52});
        } finally {
          await out.close();
        }
        // Nothing left behind in the file's free pages either.
        final bytes = latin1.decode(await File(path).readAsBytes());
        for (final d in days) {
          expect(bytes.contains(d), isFalse, reason: 'bytes name $d');
        }
      } finally {
        PathProviderPlatform.instance = provider;
        await dir.delete(recursive: true);
      }
    });
  });

  group('whoopImportedDayIds', () {
    for (final json in [true, false]) {
      test(
        'an unstamped day is found by its bundle, a band seed is not (JSON1 $json)',
        () async {
          await seed();
          LocalDb.debugJson1 = json;
          addTearDown(() => LocalDb.debugJson1 = null);
          // Written before metric_series_version carried a source.
          await LocalDb.putDayResult(
            dayId: '2023-07-01',
            algoVersion: kAlgoVersion,
            payloadJson: jsonEncode({
              'imported': true,
              'source': 'whoop_export',
            }),
            windowJson: '{}',
            finalized: true,
            rhr: 50,
            series: {'rhr': 50},
          );
          // A band day that merely carries WHOOP baselines as its seed.
          await LocalDb.putDayResult(
            dayId: '2026-01-11',
            algoVersion: kAlgoVersion,
            payloadJson: jsonEncode({
              'baseline_seed': {'source': 'whoop_export'},
            }),
            windowJson: '{}',
            finalized: true,
            source: 'band',
            rhr: 51,
            series: {'rhr': 51},
          );
          final ids = await LocalDb.whoopImportedDayIds();
          expect(ids, contains('2023-07-01'));
          expect(ids, contains(_whoopDay));
          expect(ids, isNot(contains('2026-01-11')));
          expect(ids, isNot(contains(_bandDay)));
        },
      );
    }
  });

  group('workouts tracked', () {
    test('counts the band sessions, not imported WHOOP ones', () async {
      await seed();
      await LocalDb.putSession(
        session('plain_id', 'whoop', _t(_bandDay) + 9000),
      );
      expect(await LocalDb.finishedSessionCount(), 1);
    });
  });

  group('HS timeline', () {
    Map<String, dynamic> row(String id, String source) => {
      ...session(id, source, _t(_bandDay)),
      'strain': 12.5,
    };

    test('a WHOOP row is its own source and carries no strain', () {
      for (final r in [row('whoop_1', 'whoop'), row('plain', 'whoop')]) {
        final s = hsStrapSession(r)!;
        expect(s.from, HsFrom.whoop);
        expect(s.strain, isNull);
      }
    });

    test('control: the phone\'s own row keeps its source and strain', () {
      final s = hsStrapSession(row('own_1', 'band'))!;
      expect(s.from, HsFrom.strap);
      expect(s.strain, 12.5);
    });
  });
}
