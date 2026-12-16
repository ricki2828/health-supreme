// Home's "X of 14" counted the BEST input while readiness needs two, so it read
// 13 of 14 and then "Not scored". The count is corrected when the stored night
// is READ, so nothing persisted changes.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion, kMinPinWakeHour;
import 'package:openstrap_edge/compute/onehz_pipeline.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> _diag(int hrv, int rhr, int resp, [int temp = 0]) => {
  for (final e in {'hrv': hrv, 'rhr': rhr, 'resp': resp, 'temp': temp}.entries)
    e.key: {'value': true, 'baseline_n': e.value},
};

({int have, int need})? _ring(String note, Map<String, dynamic> diag) =>
    baselineCountsFromNote(readinessCalibrationNote(note, diag));

const _short = 'need_baseline:have=13,need=14';
const _oneFull = 'need_inputs:have=1,need=2';

void main() {
  test('one input at 14, the other at 9: 9 of 14', () {
    expect(_ring(_oneFull, _diag(0, 14, 9)), (have: 9, need: 14));
  });

  test('both short: the second best counts, not the best', () {
    expect(_ring(_short, _diag(0, 13, 9)), (have: 9, need: 14));
  });

  test('two full inputs: the note is left alone', () {
    expect(readinessCalibrationNote(_oneFull, _diag(14, 14, 3)), _oneFull);
  });

  test('a band with no beats counts skin temperature as its second', () {
    expect(_ring(_short, _diag(0, 13, 0, 6)), (have: 6, need: 14));
  });

  test('other notes, or no diagnostic, are left alone', () {
    expect(
      readinessCalibrationNote('unstable_baseline:z=6', _diag(1, 1, 1)),
      'unstable_baseline:z=6',
    );
    expect(readinessCalibrationNote(_short, null), _short);
  });

  group('getToday', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'readiness_calibrating_count_test.db';
      final dir = await databaseFactory.getDatabasesPath();
      await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    });

    tearDownAll(() async {
      await LocalDb.close();
      final dir = await databaseFactory.getDatabasesPath();
      await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    });

    test('serves the corrected count off the stored night', () async {
      var wake = DateTime.now().subtract(const Duration(hours: 13));
      if (wake.hour < kMinPinWakeHour) {
        wake = DateTime(wake.year, wake.month, wake.day - 1, 11);
      }
      final today = todayLabel();
      await LocalDb.putDayResult(
        dayId: today,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({
          'date': today,
          'scalars': {'rhr': 52.0},
          'sleep': {
            'accounting': {
              'value': {'tst_sec': 437 * 60, 'efficiency_pct': 91.0},
            },
          },
          'clinical': {
            'readiness_composite': {'note': _short},
          },
          'readiness_absent_diag': _diag(0, 13, 9),
        }),
        windowJson: jsonEncode({
          'offset_ms': wake.millisecondsSinceEpoch ~/ 1000 * 1000,
        }),
        finalized: true,
      );

      final repo = LocalRepositoryImpl(getProfileMap: () => null);
      final daily = (await repo.getToday())['daily'] as Map;
      expect(baselineCountsFromNote((daily['readiness'] as Map)['note']), (
        have: 9,
        need: 14,
      ));
    });
  });
}
