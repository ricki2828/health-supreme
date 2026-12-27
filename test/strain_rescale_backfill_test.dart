// One-shot backfill of stored strain onto the recalibrated 0–21 scale.
//
// Days without raw data have no per-second HR or step-cadence spans left to
// re-derive from (their walking part cannot be recovered). This backfill maps
// each stored non-imported day's 0–21 strain once via `oldStrainToNew` and
// maps its stored `strain_curve` points by the same function, leaving imported
// WHOOP days untouched and never mapping any day twice.
// Synthetic data only.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion, rawRetentionDays;
import 'package:openstrap_edge/compute/strain_backfill.dart';
import 'package:openstrap_edge/compute/strain_scale.dart' show oldStrainToNew;
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/series_codec.dart';

Future<void> seedDay(
  String day, {
  required double? strain,
  double? trimp = 150.0,
  int curvePoints = 10,
  bool finalized = true,
  bool imported = false,
  int algoVersion = 144,
}) async {
  await LocalDb.putDayResult(
    dayId: day,
    algoVersion: algoVersion,
    payloadJson: jsonEncode({
      'date': day,
      if (imported) 'imported': true,
      if (imported) 'source': 'whoop_export',
      'scalars': {
        'trimp': trimp,
        'strain': strain,
      },
      'clinical': {
        'strain': {
          'value': strain ?? '—',
          'confidence': strain == null ? 0 : 0.6,
        },
      },
      if (!imported)
        'series': {
          'hr_curve': [
            {'t': 1893456000, 'v': 68},
          ],
          if (curvePoints > 0 && strain != null)
            'strain_curve': [
              for (var i = 0; i < curvePoints; i++)
                {
                  't': 1893456000 + i * 60,
                  'v': strain * (i + 1) / curvePoints,
                },
            ],
        },
    }),
    windowJson: '{}',
    finalized: finalized,
    source: imported ? 'whoop_export' : 'band',
    series: {
      if (trimp != null) 'trimp': trimp,
      'strain': strain,
    },
  );
}

Future<double?> seriesValue(String key, String day) async {
  final rows = await LocalDb.metricSeries(key);
  for (final r in rows) {
    if (r['date'] == day) return (r['value'] as num?)?.toDouble();
  }
  return null;
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_strain_backfill_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  tearDownAll(() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  group('rescaledStrain — pure old-to-new map', () {
    test('maps old-scale figures monotonically onto 0–21', () {
      expect(rescaledStrain(0.0), 0.0);
      expect(rescaledStrain(21.0), 21.0);
      final s10 = rescaledStrain(10.0)!;
      final s14 = rescaledStrain(14.0)!;
      expect(s10, closeTo(oldStrainToNew(10.0), 1e-12));
      expect(s14, closeTo(oldStrainToNew(14.0), 1e-12));
      expect(s14, greaterThan(s10));
      expect(s14, lessThan(21.0));
    });

    test('abstains on null or non-finite inputs rather than returning 0', () {
      expect(rescaledStrain(null), isNull);
      expect(rescaledStrain(double.nan), isNull);
      expect(rescaledStrain(double.infinity), isNull);
    });
  });

  group('backfillStrainScale — the stored history', () {
    test('an empty store is left UNMARKED for a later restore', () async {
      final r = await backfillStrainScale(female: false);
      expect(r.didWork, isFalse);
      expect(await LocalDb.computeFreshness(kStrainRescaleKey), isNull);
    });

    test('rescales a raw-pruned historical day in series, bundle and curve',
        () async {
      const oldVal = 10.0;
      final expected = oldStrainToNew(oldVal);
      await seedDay('2030-07-05', strain: oldVal, trimp: 160.0);
      // Imported WHOOP day in the same period: must never be rescaled.
      await seedDay('2030-07-06', strain: 12.2, imported: true);
      // Data edge inside retention window: left for a real re-derive.
      await seedDay('2030-07-25', strain: 13.0, finalized: false);

      final r = await backfillStrainScale(female: false);
      expect(r.seriesDays, 1);
      expect(r.bundleDays, 1);

      expect(await seriesValue('strain', '2030-07-05'), closeTo(expected, 1e-9));
      final row = await LocalDb.dayResult('2030-07-05');
      expect((row!['algo_version'] as num).toInt(), kAlgoVersion);
      final payload = SeriesCodec.decodePayloadJson(row['payload_json'])!;
      final scalars = payload['scalars'] as Map;
      expect((scalars['strain'] as num).toDouble(), closeTo(expected, 1e-9));
      // Stored TRIMP stays untouched.
      expect((scalars['trimp'] as num).toDouble(), closeTo(160.0, 1e-9));
      // Stored intraday curve is mapped onto the same scale and ends on the
      // new headline.
      final series = payload['series'] as Map;
      final curve = (series['strain_curve'] as List).cast<Map>();
      expect(curve, hasLength(10));
      expect((curve.last['v'] as num).toDouble(), closeTo(expected, 0.01));
      expect(series['hr_curve'], isNotNull);
    });

    test('leaves imported WHOOP days untouched', () async {
      expect(await seriesValue('strain', '2030-07-06'), closeTo(12.2, 1e-9));
      final row = await LocalDb.dayResult('2030-07-06');
      expect((row!['algo_version'] as num).toInt(), 144);
      final payload = jsonDecode(row['payload_json'] as String) as Map;
      expect(payload['imported'], isTrue);
      expect(payload['source'], 'whoop_export');
    });

    test('leaves days inside the raw-retention window for a real re-derive',
        () async {
      expect(await seriesValue('strain', '2030-07-25'), closeTo(13.0, 1e-9));
      final row = await LocalDb.dayResult('2030-07-25');
      expect((row!['algo_version'] as num).toInt(), 144);
    });

    test('is idempotent — a second run (even forced) rewrites nothing',
        () async {
      final expected = oldStrainToNew(10.0);
      final again = await backfillStrainScale(female: false);
      expect(again.seriesDays, 0);
      expect(again.bundleDays, 0);
      expect(await seriesValue('strain', '2030-07-05'), closeTo(expected, 1e-9));

      final forced = await backfillStrainScale(female: false, force: true);
      expect(forced.seriesDays, 0);
      expect(forced.bundleDays, 0);
      expect(await seriesValue('strain', '2030-07-05'), closeTo(expected, 1e-9));
    });

    test('maps a day even when its stored curve was already dropped', () async {
      await seedDay('2030-06-02', strain: 8.0, trimp: null, curvePoints: 0);
      final r = await backfillStrainScale(female: false, force: true);
      expect(r.bundleDays, 1);
      expect(
        await seriesValue('strain', '2030-06-02'),
        closeTo(oldStrainToNew(8.0), 1e-9),
      );
    });
  });

  group('strainRescaleCutoff — calendar days back from the data edge', () {
    test('counts calendar days across a spring-forward week', () {
      const edge = '2027-03-16';
      final expected = dayLabelOf(DateTime(2027, 3, 16 - rawRetentionDays));
      expect(strainRescaleCutoff(edge), expected);
    });

    test('a malformed edge label skips everything rather than throwing', () {
      expect(strainRescaleCutoff('bad'), 'bad');
    });
  });
}
