// WHOOP importer extensions (additive, no schema bump): skin temp, sleep
// need/debt/consistency/performance, average/max HR and workout HR zones, all
// under vendor-prefixed series keys. SYNTHETIC fixtures only (see
// fixtures/whoop_synth.dart): every number is made up for the test.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/data/csv_export.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/series_codec.dart';
import 'package:openstrap_edge/import/whoop_import.dart';

import 'fixtures/whoop_synth.dart';

void main() {
  late Directory tmp;
  var n = 0;

  File file(String name, String body) =>
      File(p.join(tmp.path, '${n++}_$name'))..writeAsStringSync(body);

  Future<void> importCycles(List<SynthNight> nights, {bool old = false}) async {
    await WhoopImporter.importFiles([
      file(
        'physiological_cycles.csv',
        synthCyclesCsv(nights, oldShape: old),
      ).path,
    ]);
  }

  Future<Map<String, double?>> seriesOf(String date) async {
    final db = await LocalDb.instance;
    final rows = await db.query(
      'metric_series',
      where: 'date = ?',
      whereArgs: [date],
    );
    return {
      for (final r in rows)
        r['key'] as String: (r['value'] as num?)?.toDouble(),
    };
  }

  Future<Map> scalarsOf(String date) async {
    final row = await LocalDb.dayResult(date);
    final payload = SeriesCodec.decodePayloadJson(row!['payload_json'])!;
    return payload['scalars'] as Map;
  }

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_whoop_extras_test.db';
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    tmp = Directory.systemTemp.createTempSync('openstrap_whoop_extras');
  });

  tearDownAll(() async {
    await LocalDb.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('zoneOffset', () {
    test('accepts the doubled sign API-era rows carry', () {
      expect(WhoopImporter.zoneOffset('UTC++08:00'), const Duration(hours: 8));
      expect(WhoopImporter.zoneOffset('UTC+-05:00'), const Duration(hours: -5));
      expect(
        WhoopImporter.zoneOffset('UTC++0530'),
        const Duration(hours: 5, minutes: 30),
      );
    });

    test('the plain forms still read as before', () {
      expect(WhoopImporter.zoneOffset('UTC+01:00'), const Duration(hours: 1));
      expect(WhoopImporter.zoneOffset('-03:00'), const Duration(hours: -3));
      expect(WhoopImporter.zoneOffset('UTC'), Duration.zero);
      expect(WhoopImporter.zoneOffset('Europe/Paris'), isNull);
      expect(WhoopImporter.zoneOffset('UTC++25:00'), isNull);
    });
  });

  group('day extras', () {
    test('new columns land under vendor-prefixed keys only', () async {
      await importCycles([const SynthNight('2023-05-10')]);
      final s = await seriesOf('2023-05-10');
      expect(s['whoop_skin_temp_c'], 33.4);
      expect(s['whoop_sleep_need_min'], 480);
      expect(s['whoop_sleep_debt_min'], 35);
      expect(s['whoop_sleep_performance_pct'], 88);
      expect(s['whoop_sleep_consistency_pct'], 71);
      expect(s['whoop_avg_hr'], 66);
      expect(s['whoop_max_hr'], 151);
      // the app's own keys are neither written nor overwritten
      expect(s.containsKey('sleep_need_min'), isFalse);
      expect(s.containsKey('sleep_debt_min'), isFalse);
      expect(s.containsKey('skin_temp_c'), isFalse);
      expect(s['rhr'], 52);
      expect(s['readiness'], 64);
    });

    test('a blank cell is absent, never a 0', () async {
      const blank = {
        'Skin temp (celsius)': '',
        'Sleep need (min)': '',
        'Sleep debt (min)': '',
        'Sleep performance %': '',
        'Sleep consistency %': '',
        'Average HR (bpm)': '',
        'Max HR (bpm)': '',
      };
      await importCycles([const SynthNight('2023-05-11', cells: blank)]);
      final s = await seriesOf('2023-05-11');
      expect(s.keys.where((k) => k.startsWith('whoop_')), isEmpty);
      expect(s['rhr'], 52);
    });

    test('range guards: out-of-range cells are no reading', () async {
      // each night breaks one rule; the other six extras stay valid
      Future<Map<String, double?>> one(
        String date,
        Map<String, String> c,
      ) async {
        await importCycles([SynthNight(date, cells: c)]);
        return seriesOf(date);
      }

      var s = await one('2023-07-01', {
        'Average HR (bpm)': '19',
        'Max HR (bpm)': '251',
      });
      expect(s.containsKey('whoop_avg_hr'), isFalse);
      expect(s.containsKey('whoop_max_hr'), isFalse);
      s = await one('2023-07-02', {
        'Average HR (bpm)': '20',
        'Max HR (bpm)': '250',
      });
      expect(s['whoop_avg_hr'], 20);
      expect(s['whoop_max_hr'], 250);

      s = await one('2023-07-03', {'Sleep need (min)': '0'});
      expect(s.containsKey('whoop_sleep_need_min'), isFalse);
      s = await one('2023-07-04', {'Sleep need (min)': '-5'});
      expect(s.containsKey('whoop_sleep_need_min'), isFalse);

      s = await one('2023-07-05', {
        'Sleep performance %': '0',
        'Sleep consistency %': '101',
      });
      expect(s.containsKey('whoop_sleep_performance_pct'), isFalse);
      expect(s.containsKey('whoop_sleep_consistency_pct'), isFalse);
      s = await one('2023-07-06', {
        'Sleep performance %': '100',
        'Sleep consistency %': '1',
      });
      expect(s['whoop_sleep_performance_pct'], 100);
      expect(s['whoop_sleep_consistency_pct'], 1);

      s = await one('2023-07-07', {'Sleep debt (min)': '-1'});
      expect(s.containsKey('whoop_sleep_debt_min'), isFalse);
      s = await one('2023-07-08', {
        'Sleep debt (min)': '0',
        'Skin temp (celsius)': '0',
      });
      expect(s['whoop_sleep_debt_min'], 0);
      expect(s.containsKey('whoop_skin_temp_c'), isFalse);
    });

    test(
      'an old-shape export imports exactly the keys it always did',
      () async {
        await importCycles([const SynthNight('2023-05-13')], old: true);
        final s = await seriesOf('2023-05-13');
        expect(s.keys.toSet(), {
          'rhr',
          'rmssd',
          'readiness',
          'strain',
          'resp_rate',
          'calories_total',
          'calories',
          'spo2',
          'tst_min',
          'rem_min',
          'deep_min',
          'light_min',
          'efficiency',
        });
        expect(s['rhr'], 52);
        expect(s['rmssd'], 70);
        expect(s['tst_min'], 420);
        expect(
          (await scalarsOf('2023-05-13')).keys
              .where((k) => k.startsWith('whoop_')),
          isEmpty,
        );
      },
    );

    test('re-importing the same file changes nothing', () async {
      final nights = synthNights('2023-08-01', 30, seed: 7);
      await importCycles(nights);
      final db = await LocalDb.instance;
      final before = await db.query('metric_series', orderBy: 'date, key');
      await importCycles(nights);
      expect(await db.query('metric_series', orderBy: 'date, key'), before);
      expect(
        before.where(
          (r) =>
              (r['date'] as String).startsWith('2023-08-') &&
              (r['key'] as String).startsWith('whoop_'),
        ),
        hasLength(30 * 7),
      );
    });

    test('a later file for the SAME night keeps the extras', () async {
      await importCycles([const SynthNight('2023-05-15')]);
      await WhoopImporter.importFiles([
        file(
          'sleeps.csv',
          synthSleepsCsv([const SynthNight('2023-05-15')]),
        ).path,
      ]);
      final sc = await scalarsOf('2023-05-15');
      expect(sc['whoop_skin_temp_c'], 33.4);
      expect(sc['whoop_sleep_need_min'], 480);
      expect(sc['whoop_sleep_debt_min'], 35);
      expect(sc['whoop_sleep_consistency_pct'], 71);
      expect(sc['whoop_sleep_performance_pct'], 88);
      expect(sc['whoop_avg_hr'], 66);
      final s = await seriesOf('2023-05-15');
      expect(s['whoop_sleep_need_min'], 480);
      expect(s['whoop_avg_hr'], 66);
    });

    test(
      'a later file for a DIFFERENT night does not inherit its sleep extras',
      () async {
        await importCycles([const SynthNight('2023-05-16')]);
        // same wake date, different window (later bedtime, later wake)
        await WhoopImporter.importFiles([
          file(
            'sleeps.csv',
            synthSleepsCsv([
              const SynthNight(
                '2023-05-16',
                onsetClock: '01:30:00',
                wakeClock: '09:30:00',
              ),
            ]),
          ).path,
        ]);
        final sc = await scalarsOf('2023-05-16');
        for (final k in [
          'whoop_sleep_need_min',
          'whoop_sleep_debt_min',
          'whoop_sleep_consistency_pct',
          'whoop_sleep_performance_pct',
        ]) {
          expect(sc.containsKey(k), isFalse, reason: k);
        }
        final s = await seriesOf('2023-05-16');
        expect(
          s.containsKey('whoop_sleep_need_min'),
          isFalse,
          reason: 'a stale row of the other night is cleared',
        );
        // day-level values are not about the night's window and stay
        expect(sc['whoop_avg_hr'], 66);
      },
    );

    test(
      'a UTC++ row files under its own zone, whatever the host zone',
      () async {
        // +05:45 so the host's own zone can't make the fallback agree.
        // Wake 03:00 local on the 20th is 21:15 UTC on the 19th.
        await importCycles([
          const SynthNight(
            '2023-05-20',
            zone: 'UTC++05:45',
            onsetClock: '19:30:00',
            wakeClock: '03:00:00',
          ),
        ]);
        final row = await LocalDb.dayResult('2023-05-20');
        expect(row, isNotNull, reason: 'filed under the local wake date');
        final win = jsonDecode(row!['window_json'] as String) as Map;
        expect(
          win['offset_ms'],
          DateTime.utc(2023, 5, 19, 21, 15).millisecondsSinceEpoch,
        );
        expect(
          win['onset_ms'],
          DateTime.utc(2023, 5, 19, 13, 45).millisecondsSinceEpoch,
        );
      },
    );
  });

  group('coach and export do not see whoop_ keys', () {
    test(
      'v_metric and the metrics CSV set omit them; metric_series has them',
      () async {
        await importCycles([const SynthNight('2023-09-01')]);
        final db = await LocalDb.instance;
        final raw = await db.rawQuery(
          "SELECT key FROM metric_series WHERE date = '2023-09-01'",
        );
        expect(raw.map((r) => r['key']), contains('whoop_skin_temp_c'));

        final view = await db.rawQuery(
          "SELECT key FROM v_metric WHERE date = '2023-09-01'",
        );
        expect(view, isNotEmpty);
        expect(
          view.map((r) => r['key']).where((k) => '$k'.startsWith('whoop_')),
          isEmpty,
        );
        expect(view.map((r) => r['key']), contains('rhr'));

        final metrics = kCsvExportSets.firstWhere((s) => s.name == 'metrics');
        final exported = await db.rawQuery(metrics.sql);
        expect(exported, isNotEmpty);
        expect(
          exported.where((r) => '${r['key']}'.startsWith('whoop_')),
          isEmpty,
        );
      },
    );
  });

  group('workout extras', () {
    Future<Map<String, dynamic>> sessionAt(String startUtc) async {
      final start = DateTime.parse(startUtc).millisecondsSinceEpoch ~/ 1000;
      final db = await LocalDb.instance;
      final rows = await db.query(
        'sessions',
        where: 'id = ?',
        whereArgs: ['whoop_$start'],
      );
      expect(rows, hasLength(1));
      return rows.single;
    }

    Future<Map<String, dynamic>> run(
      String day,
      Map<String, String> cells, {
      String end = '19:00:00',
    }) async {
      await WhoopImporter.importFiles([
        file(
          'workouts.csv',
          synthWorkoutsCsv([
            SynthWorkout(
              '$day 18:00:00',
              end.isEmpty ? '' : '$day $end',
              cells: cells,
            ),
          ]),
        ).path,
      ]);
      return sessionAt('${day}T18:00:00Z');
    }

    List<double>? zonesOf(Map<String, dynamic> r) {
      final j = r['zone_min_json'];
      return j == null
          ? null
          : (jsonDecode(j as String) as List)
                .map((e) => (e as num).toDouble())
                .toList();
    }

    test('avg HR and zone minutes come from the export', () async {
      final r = await run('2023-06-01', {});
      expect(r['avg_hr'], 142);
      final zones = zonesOf(r)!;
      const want = [6.0, 12.0, 18.0, 15.0, 9.0];
      expect(zones, hasLength(5));
      for (var i = 0; i < 5; i++) {
        expect(zones[i], closeTo(want[i], 0.01), reason: 'zone ${i + 1}');
      }
    });

    test('blank zones stay null, they are not five zero zones', () async {
      final r = await run('2023-06-02', {
        for (var z = 1; z <= 5; z++) 'HR Zone $z %': '',
        'Average HR (bpm)': '',
      });
      expect(r['zone_min_json'], isNull);
      expect(r['avg_hr'], isNull);
    });

    test('a partly filled zone set is not guessed', () async {
      final r = await run('2023-06-03', {'HR Zone 3 %': ''});
      expect(r['zone_min_json'], isNull);
      expect(r['avg_hr'], 142);
    });

    test(
      'zones that add to more than 101 % are dropped, 100 is kept',
      () async {
        var r = await run('2023-06-10', {
          'HR Zone 1 %': '40',
          'HR Zone 2 %': '40',
          'HR Zone 3 %': '40',
          'HR Zone 4 %': '0',
          'HR Zone 5 %': '0',
        });
        expect(zonesOf(r), isNull);
        r = await run('2023-06-11', {
          'HR Zone 1 %': '50',
          'HR Zone 2 %': '50',
          'HR Zone 3 %': '0',
          'HR Zone 4 %': '0',
          'HR Zone 5 %': '0',
        });
        expect(zonesOf(r), [30.0, 30.0, 0.0, 0.0, 0.0]);
        r = await run('2023-06-12', {
          for (var z = 1; z <= 5; z++) 'HR Zone $z %': '0',
        });
        expect(zonesOf(r), isNull, reason: 'all zeros is no split');
        r = await run('2023-06-13', {'HR Zone 2 %': '120'});
        expect(zonesOf(r), isNull, reason: 'one cell over 100');
      },
    );

    test('with no end time the Duration column sizes the zones', () async {
      var r = await run('2023-06-14', {
        'Duration (min)': '40',
        'HR Zone 1 %': '50',
        'HR Zone 2 %': '50',
        'HR Zone 3 %': '0',
        'HR Zone 4 %': '0',
        'HR Zone 5 %': '0',
      }, end: '');
      expect(zonesOf(r), [20.0, 20.0, 0.0, 0.0, 0.0]);
      r = await run('2023-06-15', {'Duration (min)': ''}, end: '');
      expect(zonesOf(r), isNull, reason: 'no end and no duration');
    });

    test('an implausible average HR is no reading', () async {
      expect(
        (await run('2023-06-16', {'Average HR (bpm)': '300'}))['avg_hr'],
        isNull,
      );
      expect(
        (await run('2023-06-17', {'Average HR (bpm)': '19'}))['avg_hr'],
        isNull,
      );
    });

    test('an old-shape workout export imports as it did', () async {
      final res = await WhoopImporter.importFiles([
        file(
          'workouts.csv',
          synthWorkoutsCsv([
            const SynthWorkout(
              '2023-06-04 18:00:00',
              '2023-06-04 18:45:00',
              cells: {'Activity Strain': '9.4', 'Max HR (bpm)': '168'},
            ),
          ], oldShape: true),
        ).path,
      ]);
      expect(res.workouts, 1);
      final r = await sessionAt('2023-06-04T18:00:00Z');
      expect(r['avg_hr'], isNull);
      expect(r['zone_min_json'], isNull);
      expect(r['max_hr'], 168);
      expect(r['duration_min'], 45);
      expect(r['source'], 'whoop');
    });

    test('re-import leaves the workout row alone', () async {
      final f = file(
        'workouts.csv',
        synthWorkoutsCsv([
          const SynthWorkout('2023-06-05 18:00:00', '2023-06-05 19:00:00'),
        ]),
      );
      await WhoopImporter.importFiles([f.path]);
      final first = await sessionAt('2023-06-05T18:00:00Z');
      final again = await WhoopImporter.importFiles([f.path]);
      expect(again.workouts, 0);
      expect(await sessionAt('2023-06-05T18:00:00Z'), first);
    });
  });
}
