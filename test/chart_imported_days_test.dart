// getChart tells the screens which days another vendor's export supplied, and
// puts the change of source in algo_breaks (WHOOP import PR 2). Made-up days.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

int _noon(String d) =>
    DateTime.parse('$d 12:00:00').millisecondsSinceEpoch ~/ 1000;

Future<void> _day(String date, double rhr, {required bool imported}) =>
    LocalDb.putDayResult(
      dayId: date,
      algoVersion: kAlgoVersion,
      payloadJson: jsonEncode({
        'date': date,
        if (imported) 'imported': true,
        if (imported) 'source': 'whoop_export',
      }),
      windowJson: '{}',
      finalized: true,
      source: imported ? 'whoop_export' : 'band',
      rhr: rhr,
      series: {'rhr': rhr},
    );

Future<void> _clear() async {
  final db = await LocalDb.instance;
  await db.delete('day_result');
  await db.delete('metric_series');
  await db.delete('metric_series_version');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_chart_imported_days_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  tearDownAll(() async {
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  setUp(_clear);

  final repo = LocalRepositoryImpl(getProfileMap: () => const {});

  test('no import: nothing imported and no break', () async {
    for (var d = 1; d <= 5; d++) {
      await _day('2026-01-0$d', 50.0 + d, imported: false);
    }
    final chart = await repo.getChart('rhr');
    expect(chart['imported_days'], isEmpty);
    expect(chart['algo_breaks'], isEmpty);
    expect((chart['points'] as List).length, 5);
  });

  test('imported days are named and the change of source is a break', () async {
    for (var d = 1; d <= 3; d++) {
      await _day('2026-01-0$d', 70.0 + d, imported: true);
    }
    for (var d = 4; d <= 6; d++) {
      await _day('2026-01-0$d', 50.0 + d, imported: false);
    }
    final chart = await repo.getChart('rhr');
    expect(chart['imported_days'], [
      _noon('2026-01-01'),
      _noon('2026-01-02'),
      _noon('2026-01-03'),
    ]);
    final breaks = [
      for (final b in chart['algo_breaks'] as List) (b as Map)['t'],
    ];
    expect(breaks, [_noon('2026-01-04')]);
    // The days themselves stay: the picture may be spliced, the seam is marked.
    expect((chart['points'] as List).length, 6);
  });

  test(
    'an algo-version change is still a break next to a source one',
    () async {
      await _day('2026-01-01', 70, imported: true);
      await _day('2026-01-02', 51, imported: false);
      await LocalDb.putDayResult(
        dayId: '2026-01-03',
        algoVersion: kAlgoVersion + 1,
        payloadJson: '{"date":"2026-01-03"}',
        windowJson: '{}',
        finalized: true,
        source: 'band',
        rhr: 52,
        series: {'rhr': 52},
      );
      final chart = await repo.getChart('rhr');
      final breaks = [
        for (final b in chart['algo_breaks'] as List) (b as Map)['t'],
      ];
      expect(breaks, [_noon('2026-01-02'), _noon('2026-01-03')]);
    },
  );

  test(
    'version_breaks ignore an imported day written under another version',
    () async {
      await _day('2026-01-01', 51, imported: false);
      await _day('2026-01-02', 52, imported: false);
      // An export imported after an app update carries the newer version.
      await LocalDb.putDayResult(
        dayId: '2026-01-03',
        algoVersion: kAlgoVersion + 1,
        payloadJson: jsonEncode({'date': '2026-01-03', 'imported': true}),
        windowJson: '{}',
        finalized: true,
        source: 'whoop_export',
        rhr: 70,
        series: {'rhr': 70},
      );
      await _day('2026-01-04', 53, imported: false);
      final chart = await repo.getChart('rhr');
      // The chart still marks every change it saw...
      expect((chart['algo_breaks'] as List), isNotEmpty);
      // ...but the band's own nights never changed calculation.
      expect(chart['version_breaks'], isEmpty);
    },
  );

  test('version_breaks still name a real calculation change', () async {
    await _day('2026-01-01', 51, imported: false);
    await LocalDb.putDayResult(
      dayId: '2026-01-02',
      algoVersion: kAlgoVersion + 1,
      payloadJson: '{"date":"2026-01-02"}',
      windowJson: '{}',
      finalized: true,
      source: 'band',
      rhr: 52,
      series: {'rhr': 52},
    );
    final chart = await repo.getChart('rhr');
    final breaks = [
      for (final b in chart['version_breaks'] as List) (b as Map)['t'],
    ];
    expect(breaks, [_noon('2026-01-02')]);
  });
}
