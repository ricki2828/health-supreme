// What the hub REALLY sends (the bodies the transport gets), on a phone with
// imported history and without it. Every case here is a route an independent
// review found after the inputs had been compared and called equal.
// SYNTHETIC data only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show DerivationEngine, kAlgoVersion, kOwnInputsKey;
import 'package:openstrap_edge/compute/strain_scale.dart' show oldStrainToNew;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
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
    if (proven && !imported) payload[kOwnInputsKey] = true;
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
      },
    );
  }

  /// A linked hub over the real database, sending to [server]. [files] are
  /// what an earlier version of the app left on disk.
  late HsOverlayHost host;
  Future<List<OverlayRequest>> send({Map<String, Object?> files = const {}}) async {
    final dir = Directory(p.join(tmp.path, 'hub${n++}'))..createSync();
    // Linked long ago, so earlier nights are sent too.
    File(p.join(dir.path, 'upload_ledger.json')).writeAsStringSync(
        jsonEncode({'since': id(34), 'offer': 0, 'off': false, 'sent': {}}));
    files.forEach((name, body) =>
        File(p.join(dir.path, name)).writeAsStringSync(jsonEncode(body)));
    final server = FakeServer();
    host = HsOverlayHost(
      transport: server,
      tokens: MemoryTokens('tok'),
      dataDir: dir,
      stateStore: MemoryOverlayStateStore(),
      days: const HsSendableDays(),
      heldDays: HsSendableDays.heldCount,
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
      await day(b, proven: false, strain: 12.0);
    }
    for (var b = 5; b >= 0; b--) {
      await day(b);
    }
    // Simulate opening a pre-v2 database so onOpen converts stored figures.
    final db = await LocalDb.instance;
    await db.execute('DROP VIEW IF EXISTS v_sessions');
    await db.execute('ALTER TABLE sessions DROP COLUMN strain_scale_v');
    await LocalDb.close();
    await LocalDb.instance;
    final converted = (await LocalDb.metricSeries('strain'))
        .firstWhere((r) => r['date'] == id(12))['value'] as num;
    expect(converted.toDouble(), closeTo(oldStrainToNew(12.0), 1e-6),
        reason: 'onOpen conversion has to touch them');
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

  test('right after the update a dash does not replace the number the server has',
      () async {
    for (var b = 30; b >= 0; b--) {
      await day(b, proven: false);
    }
    Map<String, Object?> before(Object? score) => {
          'progress_queue.json': {
            'pending': <String, Object?>{},
            'sent': {
              id(0): jsonEncode(
                  {'day': id(0), 'score': score, 'parts': 3, 'of': 3, 'formula_v': 1}),
            },
          },
        };
    expect(bodies(await send(files: before(71.0)), progress), isEmpty);
    // Still so after a restart: the note about it is saved with the queue.
    final dir = Directory(p.join(tmp.path, 'hub${n - 1}'));
    final kept = jsonDecode(
        File(p.join(dir.path, 'progress_queue.json')).readAsStringSync()) as Map;
    expect(bodies(await send(files: {'progress_queue.json': kept}), progress), isEmpty);
    // Scored again: the new number goes.
    for (var b = 30; b >= 0; b--) {
      await day(b);
    }
    expect(score(await send(files: {'progress_queue.json': kept})), isNotNull);
  });

  test('steps an importer may have banked are not sent, other counts are', () {
    HsMeasured? sent(Map<String, int> bySource) {
      final row = fakeDayRow(id(2), steps: 9000);
      final payload = jsonDecode(row['payload_json'] as String) as Map<String, dynamic>;
      payload['steps'] = {'value': 9000, 'by_source': bySource};
      return hsMeasuredFromDay({...row, 'payload_json': jsonEncode(payload)},
          today: id(0), now: now);
    }

    expect(sent({'strap': 9000})?.steps, isNull);
    expect(sent({'strap': 10, 'phone': 8990})?.steps, isNull);
    expect(sent({'phone': 9000})?.steps, 9000);
    expect(sent({'strap_counter': 9000})?.steps, 9000);
  });

  test('a queue from before the update keeps the entries the runner made, and '
      'sends a proven night again', () async {
    await day(2);
    final sent = await send(files: {
      'upload_ledger.json': {
        // Already marked as sent, but it was still in the queue.
        'since': id(34), 'offer': 0, 'off': false,
        'sent': {
          id(2): '${(await LocalDb.dayResult(id(2)))!['computed_at']}|true',
        },
      },
      'uploads.json': [
        {
          'key': 'measured:${id(2)}:strap',
          'path': measured,
          'body': {'day': id(2), 'source': 'strap', 'coverage_pct': 90, 'rhr': 80},
        },
        {
          'key': 'activity:mine',
          'path': '/v1/overlay/activities',
          'body': {'op_id': 'mine'},
        },
      ],
    });
    expect(bodies(sent, '/v1/overlay/activities').single['op_id'], 'mine');
    expect([for (final b in bodies(sent, measured)) b['rhr']], [55]);
  });

  test("this morning's pin from before the update does not reach the score",
      () async {
    for (var b = 30; b >= 0; b--) {
      await day(b);
    }
    final own = score(await send());
    final wake = DateTime.parse('${id(0)}T07:00:00');
    final db = await LocalDb.instance;
    await db.update('day_result', {
      'window_json': jsonEncode({
        'onset_ms': wake.subtract(const Duration(hours: 8)).millisecondsSinceEpoch,
        'offset_ms': wake.millisecondsSinceEpoch,
      }),
    }, where: 'day_id = ?', whereArgs: [id(0)]);
    final sec = wake.millisecondsSinceEpoch ~/ 1000;
    Future<double?> last() async => (await hsServerProgressSeries(
            LocalRepositoryImpl(getProfileMap: () => const {})))
        .recovery
        .last;
    // As the version before this one wrote it.
    await LocalDb.setCursor(LocalDb.kFrozenHeadlineCursor,
        jsonEncode({'day': id(0), 'value': 5, 'wake_sec': sec}));
    expect(await LocalDb.headlinePinFor(id(0)), 5,
        reason: 'the pin has to apply, or this proves nothing');
    expect(await last(), 70);
    expect(score(await send()), own);
    // One this version takes is the number the phone shows, and is used.
    await LocalDb.setFrozenHeadline(id(0), 66, wakeSec: sec);
    expect(await last(), 66);
  });

  test('held days stay on the phone, and the app counts them', () async {
    for (var b = 6; b >= 1; b--) {
      await day(b, proven: b > 2);
    }
    await send();
    expect(host.heldDays, 2);
    // Older than the last 35 days: not counted, however few days are stored.
    await day(60, proven: false);
    expect(await HsSendableDays.heldCount(), 2);
    // What the phone's own screens and sleep model read is not touched.
    expect((await const HsLocalDays().day(id(1)))!['imported'], isNot(1));
    expect((await const HsSendableDays().day(id(1)))!['imported'], 1);
  });

  test('detail carried over from an unproven row does not get the mark', () {
    bool after(bool ok, Map<String, dynamic>? prev) =>
        DerivationEngine.ownInputsAfter(secondHalfOk: ok, prev: prev);
    expect(after(true, {}), isTrue);
    expect(after(false, {kOwnInputsKey: true}), isTrue);
    expect(after(false, {'scalars': {}}), isFalse);
    expect(after(false, null), isFalse);
    // And the derive asks.
    final src = File('lib/compute/derivation_engine.dart').readAsStringSync();
    expect(src, contains('ownInputs = ownInputsAfter(secondHalfOk: false, prev: prev);'));
    expect(src, matches(RegExp(r'else if \(ownInputs\)\s+kOwnInputsKey: true')));
  });

  test('only the full derive leaves the mark, and every writer is known', () {
    final writers = <String, int>{}, marks = <String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final src = f.readAsStringSync();
      final n = 'LocalDb.putDayResult('.allMatches(src).length;
      if (n > 0) writers[f.path] = n;
      if (src.contains('kOwnInputsKey') || src.contains("'own_inputs'")) {
        marks.add(f.path);
      }
    }
    // A new writer has to be read for this: does it store old numbers again?
    expect(writers, {
      'lib/compute/derivation_engine.dart': 2,
      'lib/compute/readiness_calibration_backfill.dart': 1,
      'lib/import/whoop_import.dart': 1,
      'lib/cloud/cloud_import.dart': 1,
    });
    expect(marks, {'lib/compute/derivation_engine.dart', 'lib/data/db.dart'});
    // What is sent goes through the gate.
    final start = File('lib/hs/start.dart').readAsStringSync();
    expect(start, contains('days: const HsSendableDays()'));
    expect(start, contains('hsServerProgressSeries('));
  });
}
