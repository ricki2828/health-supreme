// WHOOP importer extensions (additive, no schema bump): skin temp, sleep
// need/debt/consistency/performance, average/max HR and workout HR zones, all
// under vendor-prefixed series keys. SYNTHETIC fixtures only: every number
// below is made up for the test, none comes from a real export.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/import/whoop_import.dart';

const _cycleHeader =
    'Cycle start time,Cycle end time,Cycle timezone,Recovery score %,'
    'Resting heart rate (bpm),Heart rate variability (ms),Skin temp (celsius),'
    'Blood oxygen %,Day Strain,Energy burned (cal),Max HR (bpm),'
    'Average HR (bpm),Sleep onset,Wake onset,Sleep performance %,'
    'Respiratory rate (rpm),Asleep duration (min),In bed duration (min),'
    'Light sleep duration (min),Deep (SWS) duration (min),REM duration (min),'
    'Awake duration (min),Sleep need (min),Sleep debt (min),'
    'Sleep efficiency %,Sleep consistency %';

// The pre-extension column set: no skin temp, avg/max HR, need, debt,
// performance or consistency.
const _oldCycleHeader =
    'Cycle start time,Cycle end time,Cycle timezone,Recovery score %,'
    'Resting heart rate (bpm),Heart rate variability (ms),Blood oxygen %,'
    'Day Strain,Energy burned (cal),Sleep onset,Wake onset,'
    'Respiratory rate (rpm),Asleep duration (min),In bed duration (min),'
    'Light sleep duration (min),Deep (SWS) duration (min),REM duration (min),'
    'Awake duration (min),Sleep efficiency %';

// Eleven made-up values for the new columns, in header order, for a night
// that ends on [wakeDate] (UTC+00:00).
String _cycleRow(
  String wakeDate, {
  String zone = 'UTC+00:00',
  String skin = '33.4',
  String need = '480',
  String debt = '35',
  String perf = '88',
  String cons = '71',
  String avg = '66',
  String max = '151',
}) {
  return '${wakeDate}T00:00:00Z,${wakeDate}T23:59:00Z,$zone,64,52,70,$skin,'
      '96,10.2,2300,$max,$avg,${wakeDate}T00:00:00Z,${wakeDate}T08:00:00Z,'
      '$perf,15.1,420,470,220,90,110,50,$need,$debt,89,$cons';
}

String _oldCycleRow(String wakeDate) =>
    '${wakeDate}T00:00:00Z,${wakeDate}T23:59:00Z,UTC+00:00,64,52,70,96,10.2,'
    '2300,${wakeDate}T00:00:00Z,${wakeDate}T08:00:00Z,15.1,420,470,220,90,'
    '110,50,89';

const _workoutHeader =
    'Cycle start time,Cycle end time,Cycle timezone,Workout start time,'
    'Workout end time,Duration (min),Activity name,Activity Strain,'
    'Energy burned (cal),Max HR (bpm),Average HR (bpm),HR Zone 1 %,'
    'HR Zone 2 %,HR Zone 3 %,HR Zone 4 %,HR Zone 5 %';

const _oldWorkoutHeader =
    'Cycle start time,Cycle end time,Cycle timezone,Workout start time,'
    'Workout end time,Activity name,Activity Strain,Max HR (bpm)';

void main() {
  late Directory tmp;
  var n = 0;

  File csv(String name, String header, List<String> rows) =>
      File(p.join(tmp.path, '${n++}_$name'))
        ..writeAsStringSync('$header\n${rows.join('\n')}\n');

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
      final f = csv('physiological_cycles.csv', _cycleHeader, [
        _cycleRow('2023-05-10'),
      ]);
      final res = await WhoopImporter.importFiles([f.path]);
      expect(res.days, 1);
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
      // the existing keys still carry the existing values
      expect(s['rhr'], 52);
      expect(s['readiness'], 64);
    });

    test('a blank cell is absent, never a 0', () async {
      final f = csv('physiological_cycles.csv', _cycleHeader, [
        _cycleRow(
          '2023-05-11',
          skin: '',
          need: '',
          debt: '',
          perf: '',
          cons: '',
          avg: '',
          max: '',
        ),
      ]);
      await WhoopImporter.importFiles([f.path]);
      final s = await seriesOf('2023-05-11');
      expect(s.keys.where((k) => k.startsWith('whoop_')), isEmpty);
      expect(s['rhr'], 52);
    });

    test('zero sleep debt is a real reading, zero skin temp is not', () async {
      final f = csv('physiological_cycles.csv', _cycleHeader, [
        _cycleRow('2023-05-12', debt: '0', skin: '0'),
      ]);
      await WhoopImporter.importFiles([f.path]);
      final s = await seriesOf('2023-05-12');
      expect(s['whoop_sleep_debt_min'], 0);
      expect(s.containsKey('whoop_skin_temp_c'), isFalse);
    });

    test(
      'an old-shape export imports exactly the keys it always did',
      () async {
        final f = csv('physiological_cycles.csv', _oldCycleHeader, [
          _oldCycleRow('2023-05-13'),
        ]);
        final res = await WhoopImporter.importFiles([f.path]);
        expect(res.days, 1);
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
      },
    );

    test('re-importing the same file changes nothing', () async {
      final f = csv('physiological_cycles.csv', _cycleHeader, [
        _cycleRow('2023-05-14'),
      ]);
      await WhoopImporter.importFiles([f.path]);
      final first = await seriesOf('2023-05-14');
      final db = await LocalDb.instance;
      final before = await db.query('metric_series');
      await WhoopImporter.importFiles([f.path]);
      expect(await seriesOf('2023-05-14'), first);
      expect((await db.query('metric_series')).length, before.length);
    });

    test('extras survive a later import of a file that lacks them', () async {
      final cycles = csv('physiological_cycles.csv', _cycleHeader, [
        _cycleRow('2023-05-15'),
      ]);
      await WhoopImporter.importFiles([cycles.path]);
      final sleeps = csv(
        'sleeps.csv',
        'Cycle start time,Cycle end time,Cycle timezone,Sleep onset,'
            'Wake onset,Asleep duration (min),In bed duration (min),Nap',
        [
          '2023-05-15T00:00:00Z,2023-05-15T23:59:00Z,UTC+00:00,'
              '2023-05-15T00:00:00Z,2023-05-15T08:00:00Z,420,470,false',
        ],
      );
      await WhoopImporter.importFiles([sleeps.path]);
      final s = await seriesOf('2023-05-15');
      expect(s['whoop_skin_temp_c'], 33.4);
      expect(s['whoop_sleep_need_min'], 480);
      expect(s['whoop_avg_hr'], 66);
    });

    test('a UTC++ row files under its own zone date', () async {
      // 23:30 local on the 19th at +08:00 is 15:30 UTC; the wake onset is the
      // 20th at 07:00 local. Under the phone-zone fallback the date could slip.
      final f = csv('physiological_cycles.csv', _cycleHeader, [
        '2023-05-19 23:00:00,2023-05-20 23:00:00,UTC++08:00,64,52,70,33.4,96,'
            '10.2,2300,151,66,2023-05-19 23:30:00,2023-05-20 07:00:00,88,15.1,'
            '420,470,220,90,110,50,480,35,89,71',
      ]);
      await WhoopImporter.importFiles([f.path]);
      final row = await LocalDb.dayResult('2023-05-20');
      expect(row, isNotNull);
      final win = jsonDecode(row!['window_json'] as String) as Map;
      expect(
        win['onset_ms'],
        DateTime.utc(2023, 5, 19, 15, 30).millisecondsSinceEpoch,
      );
      expect(
        win['offset_ms'],
        DateTime.utc(2023, 5, 19, 23, 0).millisecondsSinceEpoch,
      );
    });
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

    test('avg HR and zone minutes come from the export', () async {
      final f = csv('workouts.csv', _workoutHeader, [
        '2023-06-01 05:00:00,2023-06-02 05:00:00,UTC+00:00,'
            '2023-06-01 18:00:00,2023-06-01 19:00:00,60,Running,11.2,'
            '600,171,142,10,20,30,25,15',
      ]);
      final res = await WhoopImporter.importFiles([f.path]);
      expect(res.workouts, 1);
      final r = await sessionAt('2023-06-01T18:00:00Z');
      expect(r['avg_hr'], 142);
      final zones = (jsonDecode(r['zone_min_json'] as String) as List)
          .map((e) => (e as num).toDouble())
          .toList();
      expect(zones, hasLength(5));
      const want = [6.0, 12.0, 18.0, 15.0, 9.0];
      for (var i = 0; i < 5; i++) {
        expect(zones[i], closeTo(want[i], 0.01), reason: 'zone ${i + 1}');
      }
    });

    test('blank zones stay null, they are not five zero zones', () async {
      final f = csv('workouts.csv', _workoutHeader, [
        '2023-06-02 05:00:00,2023-06-03 05:00:00,UTC+00:00,'
            '2023-06-02 18:00:00,2023-06-02 19:00:00,60,Running,11.2,'
            '600,171,,,,,,',
      ]);
      await WhoopImporter.importFiles([f.path]);
      final r = await sessionAt('2023-06-02T18:00:00Z');
      expect(r['zone_min_json'], isNull);
      expect(r['avg_hr'], isNull);
    });

    test('a partly filled zone set is not guessed', () async {
      final f = csv('workouts.csv', _workoutHeader, [
        '2023-06-03 05:00:00,2023-06-04 05:00:00,UTC+00:00,'
            '2023-06-03 18:00:00,2023-06-03 19:00:00,60,Running,11.2,'
            '600,171,140,10,20,,25,15',
      ]);
      await WhoopImporter.importFiles([f.path]);
      final r = await sessionAt('2023-06-03T18:00:00Z');
      expect(r['zone_min_json'], isNull);
      expect(r['avg_hr'], 140);
    });

    test('an old-shape workout export imports as it did', () async {
      final f = csv('workouts.csv', _oldWorkoutHeader, [
        '2023-06-04 05:00:00,2023-06-05 05:00:00,UTC+00:00,'
            '2023-06-04 18:00:00,2023-06-04 18:45:00,Running,9.4,168',
      ]);
      final res = await WhoopImporter.importFiles([f.path]);
      expect(res.workouts, 1);
      final r = await sessionAt('2023-06-04T18:00:00Z');
      expect(r['avg_hr'], isNull);
      expect(r['zone_min_json'], isNull);
      expect(r['max_hr'], 168);
      expect(r['duration_min'], 45);
      expect(r['source'], 'whoop');
    });

    test('re-import leaves the workout row alone', () async {
      final f = csv('workouts.csv', _workoutHeader, [
        '2023-06-05 05:00:00,2023-06-06 05:00:00,UTC+00:00,'
            '2023-06-05 18:00:00,2023-06-05 19:00:00,60,Running,11.2,'
            '600,171,142,10,20,30,25,15',
      ]);
      await WhoopImporter.importFiles([f.path]);
      final first = await sessionAt('2023-06-05T18:00:00Z');
      final again = await WhoopImporter.importFiles([f.path]);
      expect(again.workouts, 0);
      expect(await sessionAt('2023-06-05T18:00:00Z'), first);
    });
  });
}
