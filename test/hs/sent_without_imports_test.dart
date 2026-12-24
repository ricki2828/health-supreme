// What the hub REALLY sends (the bodies the transport gets), on a phone with
// imported history and without it. Every case here is a route an independent
// review found after the inputs had been compared and called equal.
// SYNTHETIC data only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/compute/strain_backfill.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  var n = 0;
  final now = DateTime.now();
  String id(int back) => hsDay(now, back);

  Future<void> freshDb() async {
    await LocalDb.close();
    LocalDb.dbName = 'sent_without_imports_${n++}.db';
    await databaseFactory
        .deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    SharedPreferences.setMockInitialValues({});
  }

  /// One stored day. [proven]: written the way a full derive of this version
  /// writes it. Otherwise it is an older version's row.
  Future<void> day(int back,
      {bool proven = true, bool imported = false, double strain = 9, double rhr = 55,
      double rmssd = 60, double recovery = 70, double quiet = .12}) async {
    final row = fakeDayRow(id(back));
    final payload = jsonDecode(row['payload_json'] as String) as Map<String, dynamic>;
    (payload['scalars'] as Map).addAll(<String, dynamic>{
      'strain': strain, 'rhr': rhr, 'rmssd': rmssd, 'readiness': recovery, 'tst_min': 430.0,
    });
    if (!imported) {
      payload['baselines'] = {
        'resting_hr': {'baseline': rhr + 0.0, 'spread': 2.0, 'n_valid': 28},
        'hrv': {'baseline': rmssd + 0.0, 'spread': 5.0, 'n_valid': 28},
      };
      payload['series'] = {
        'strain_curve': [for (var i = 0; i < 600; i++) {'t': i * 60, 'v': strain * i / 600}],
      };
    } else {
      payload['imported'] = true;
      payload['source'] = 'whoop_export';
    }
    await LocalDb.putDayResult(
      dayId: id(back),
      algoVersion: proven || imported ? kAlgoVersion : 143,
      payloadJson: jsonEncode(payload),
      windowJson: '{}',
      finalized: true,
      rhr: rhr,
      rmssd: rmssd,
      readiness: recovery,
      source: imported ? 'whoop_export' : 'band',
      series: {
        'strain': strain, 'rhr': rhr, 'rmssd': rmssd, 'readiness': recovery,
        'tst_min': 430, 'trimp': 90, 'quiet_hrr': quiet,
        if (proven && !imported) 'own_inputs': 1,
      },
    );
  }

  /// A linked hub over the real database, sending to [server]. [files] are
  /// what an earlier version of the app left on disk.
  Future<List<OverlayRequest>> send({Map<String, Object?> files = const {}}) async {
    final dir = Directory(p.join(tmp.path, 'hub${n++}'))..createSync();
    // Linked long ago, so earlier nights are sent too.
    File(p.join(dir.path, 'upload_ledger.json')).writeAsStringSync(
        jsonEncode({'since': id(34), 'offer': 0, 'off': false, 'sent': {}}));
    files.forEach((name, body) =>
        File(p.join(dir.path, name)).writeAsStringSync(jsonEncode(body)));
    final server = FakeServer();
    final host = HsOverlayHost(
      transport: server,
      tokens: MemoryTokens('tok'),
      dataDir: dir,
      stateStore: MemoryOverlayStateStore(),
      days: const HsLocalDays(),
      progress: () => hsServerProgressSeries(
          LocalRepositoryImpl(getProfileMap: () => const {})),
      now: () => now,
    );
    await host.load();
    await host.collect();
    return server.sent;
  }

  List<Map<String, dynamic>> bodies(List<OverlayRequest> sent, String path) => [
        for (final r in sent)
          if (r.path == path && r.body != null)
            (jsonDecode(r.body!) as Map<String, dynamic>)..remove('computed_at'),
      ];
  const progress = '/v1/overlay/progress', measured = '/v1/overlay/measured';
  double? score(List<OverlayRequest> sent) =>
      (bodies(sent, progress).last['score'] as num?)?.toDouble();
  Set<Object?> nights(List<OverlayRequest> sent) =>
      {for (final b in bodies(sent, measured)) b['day']};

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tmp = Directory.systemTemp.createTempSync('sent_without_imports');
  });
  tearDownAll(() async {
    await LocalDb.close();
    tmp.deleteSync(recursive: true);
  });
  setUp(freshDb);

  test('control: proven days make a score and send their nights', () async {
    for (var b = 30; b >= 0; b--) {
      await day(b);
    }
    final sent = await send();
    expect(score(sent), isNotNull);
    expect(nights(sent), containsAll([id(1), id(20)]));
  });

  test('today has no figures yet and an import filled yesterday: same score', () async {
    for (var b = 30; b >= 2; b--) {
      await day(b);
    }
    final alone = await send();
    await day(1, imported: true, rhr: 80, rmssd: 20, recovery: 5, strain: 20);
    final beside = await send();
    expect(score(alone), isNotNull);
    expect(bodies(beside, progress), bodies(alone, progress));
    expect(bodies(beside, measured), bodies(alone, measured));
  });

  test('a held day does not lend its usual range either', () async {
    for (var b = 30; b >= 2; b--) {
      await day(b);
    }
    final alone = await send();
    await day(1, proven: false, rhr: 80, rmssd: 20, recovery: 5, strain: 20);
    expect(bodies(await send(), progress), bodies(alone, progress));
  });

  test('old days stay held after the import is deleted', () async {
    for (var b = 30; b >= 1; b--) {
      await day(b, proven: false, strain: 20.5);
    }
    // Nothing imported is left on the phone, and nothing says it ever was.
    expect(await LocalDb.importedDates(), isEmpty);
    final sent = await send();
    expect(score(sent), isNull);
    expect(nights(sent), isEmpty);
  });

  test('the strain backfill does not make an old day look proven', () async {
    for (var b = 30; b >= 12; b--) {
      await day(b, proven: false, strain: 20.5);
    }
    for (var b = 5; b >= 0; b--) {
      await day(b);
    }
    final r = await backfillStrainScale(female: false, force: true);
    expect(r.bundleDays, greaterThan(0), reason: 'the backfill has to touch them');
    expect(nights(await send()).where((d) => '$d'.compareTo(id(12)) <= 0), isEmpty);
  });

  test('nights and scores queued before the update are not sent as they were', () async {
    await day(2, proven: false);
    final sent = await send(files: {
      'uploads.json': [
        {
          'key': 'measured:${id(2)}:strap',
          'path': measured,
          'body': {'day': id(2), 'source': 'strap', 'coverage_pct': 90, 'rhr': 80},
        },
      ],
      'progress_queue.json': {
        'pending': {
          id(1): {'day': id(1), 'score': 12.0, 'parts': 3, 'of': 3, 'formula_v': 1},
        },
        'sent': <String, String>{},
      },
    });
    expect(nights(sent), isEmpty);
    expect(bodies(sent, progress).where((b) => b['score'] == 12.0), isEmpty);
  });
}
