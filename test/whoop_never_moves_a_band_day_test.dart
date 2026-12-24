// The same band wear, derived twice by the REAL engine: once alone, once on an
// install full of imported WHOOP history. Everything Health Supreme sends its
// server must come out the same (D3). SYNTHETIC data only.
//
// The import holds every kind of day: imported nights before the band (enough
// for the habitual-sleep prior), a workout inside the band's own run, a harder
// one, one while the band was off, and an imported night on a day the band
// measured too.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/hs/activities.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/hs/workouts.dart' show hsUploadSource;
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures/whoop_synth.dart';
import 'support/synthetic_day.dart';

const _profile = Profile(ageYears: 32, weightKg: 72, heightCm: 176, sex: 'm');

/// The band's days, oldest first, ending the day before yesterday; yesterday
/// has band samples AND, in the second run, an imported night. Strain
/// needs three earlier quiet levels, so the last two carry one.
const _bandDays = 5;

typedef _Sent = ({
  Map<String, String> scalars,
  Map<String, String> strainCurve,
  Map<String, String> nights,
  List<double?> load,
  String series,
  Set<String> sleepHistory,
  int uploads,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  var n = 0;
  final now = DateTime.now();
  DateTime back(int d) => DateTime(now.year, now.month, now.day - d);
  final days = [for (var b = _bandDays + 1; b >= 2; b--) back(b)];
  final last = days.last;
  final shared = back(1);
  String stamp(DateTime t) => t.toString().substring(0, 19);
  // The importer reads the export's own zone column.
  String zone(DateTime t) {
    final o = t.timeZoneOffset.inMinutes;
    String two(int v) => v.toString().padLeft(2, '0');
    return 'UTC${o < 0 ? '-' : '+'}${two(o.abs() ~/ 60)}:${two(o.abs() % 60)}';
  }

  File file(String name, String body) =>
      File(p.join(tmp.path, '${n++}_$name'))..writeAsStringSync(body);

  Future<void> freshDb() async {
    await LocalDb.close();
    LocalDb.dbName = 'whoop_band_day_${n++}.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    SharedPreferences.setMockInitialValues({});
  }

  SynthWorkout workout(DateTime from, DateTime to, String strain) =>
      SynthWorkout(stamp(from), stamp(to), zone: zone(from), cells: {
        'Activity Strain': strain,
        'Energy burned (cal)': '900',
      });

  Future<void> importWhoop() => WhoopImporter.importFiles([
        file(
          'physiological_cycles.csv',
          synthCyclesCsv([
            // Twenty nights on a clock far from the band's own.
            for (var b = _bandDays + 22; b > _bandDays + 2; b--)
              SynthNight(hsDay(now, b),
                  zone: zone(back(b)),
                  onsetClock: '20:00:00',
                  wakeClock: '03:00:00'),
            // And one the morning after the band's last day, on a day it has
            // samples for too: the import owns that day, the band's own days
            // around it must not notice.
            SynthNight(hsDay(shared), zone: zone(shared), onsetClock: '21:00:00'),
          ]),
        ).path,
        file(
          'workouts.csv',
          synthWorkoutsCsv([
            // Ends inside the band's run: heart-rate recovery and the ceiling
            // would be read there.
            workout(DateTime(last.year, last.month, last.day, 17, 35),
                DateTime(last.year, last.month, last.day, 17, 55), '9.0'),
            workout(DateTime(last.year, last.month, last.day, 12),
                DateTime(last.year, last.month, last.day, 13), '20.5'),
            // The band's samples end at 22:00.
            workout(DateTime(last.year, last.month, last.day, 22, 15),
                DateTime(last.year, last.month, last.day, 22, 55), '8.0'),
          ]),
        ).path,
      ]);

  /// The next night from a file of raw readings (stored as `band`), and a
  /// workout the cloud import left on a day the band measured.
  Future<void> importOthers() async {
    final onset = DateTime(last.year, last.month, last.day, 20);
    await LocalDb.putDayResult(
      dayId: hsDay(shared),
      algoVersion: kAlgoVersion,
      payloadJson: jsonEncode({'scalars': {}, 'import_snapshot': true}),
      windowJson: jsonEncode({
        'onset_ms': onset.millisecondsSinceEpoch,
        'offset_ms': onset.add(const Duration(hours: 9)).millisecondsSinceEpoch,
      }),
      source: 'band',
      series: const {},
    );
    await LocalDb.putSession({
      'id': 'c1',
      'start_ts': SyntheticDay.sec(DateTime(last.year, last.month, last.day, 12)),
      'end_ts': SyntheticDay.sec(DateTime(last.year, last.month, last.day, 13)),
      'type': 'run',
      'status': 'done',
      'source': 'cloud',
      'strain': 20.5,
      'calories': 900.0,
      'created_at': 0,
    });
  }

  Future<_Sent> derive({required bool withImport, bool others = false}) async {
    await freshDb();
    for (final d in days) {
      for (final (raws, samples) in SyntheticDay(d).primaryBatches()) {
        await LocalDb.commitSyncBatch(raws, samples);
      }
    }
    for (final (raws, samples) in SyntheticDay(shared).primaryBatches()) {
      await LocalDb.commitSyncBatch(raws, samples);
    }
    // Before the first derive, so nothing measured stands in its way yet.
    if (withImport) await importWhoop();
    if (others) await importOthers();
    for (final d in days) {
      await DerivationEngine().runDays(_profile, {hsDay(d)}, force: true);
    }
    if (withImport) {
      // The import owns the shared day: deriving it changes nothing, and
      // nothing of it is sent.
      await DerivationEngine().runDays(_profile, {hsDay(shared)}, force: true);
      final row = (await const HsSendableDays().day(hsDay(shared)))!;
      expect(hsMeasuredFromDay(row, today: hsDay(now), now: now), isNull);
    }
    final scalars = <String, String>{}, curve = <String, String>{};
    final nights = <String, String>{};
    for (final d in days) {
      final id = hsDay(d);
      final row = (await const HsSendableDays().day(id))!;
      final full = jsonDecode(row['payload_json'] as String) as Map;
      scalars[id] = jsonEncode([full['scalars'], full['baselines'], full['hr_ceiling']]);
      curve[id] = jsonEncode((full['series'] as Map?)?['strain_curve']);
      final m = hsMeasuredFromDay(row, today: hsDay(now), now: now);
      nights[id] = '${m?.day} ${m?.rhr} ${m?.hrvMs} ${m?.sleepMin} '
          '${m?.sleepMidMin} ${m?.coveragePct} ${m?.steps}';
    }
    final s = await hsServerProgressSeries(
        LocalRepositoryImpl(getProfileMap: () => const {}));
    return (
      scalars: scalars,
      strainCurve: curve,
      nights: nights,
      load: s.strain,
      series: '${s.recovery} ${s.strain} ${s.rhr} ${s.hrv} ${s.sleepMin}',
      sleepHistory: await DerivationEngine().debugSleepHistoryDays(),
      uploads: [
        for (final r in await const HsLocalSessions().since(back(60)))
          if (hsUploadSource(r) != null) r,
      ].length,
    );
  }

  late _Sent alone, beside, besideOthers;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tmp = Directory.systemTemp.createTempSync('whoop_band_day');
    alone = await derive(withImport: false);
    besideOthers = await derive(withImport: false, others: true);
    beside = await derive(withImport: true);
  });

  tearDownAll(() async {
    await LocalDb.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('control: the import is there and the band days are scored', () async {
    final sessions = await LocalDb.sessionsInRange(0, 1 << 40);
    expect(sessions.where((s) => s['source'] == 'whoop'), hasLength(3));
    expect((await LocalDb.importedDates()).length, greaterThanOrEqualTo(14));
    expect(alone.load.whereType<double>(), isNotEmpty,
        reason: 'a day without strain would prove nothing');
    expect(alone.nights[hsDay(last)], isNot(startsWith('null')));
  });

  test('the import would show if it leaked: the strain it carries is higher',
      () {
    final own = alone.load.whereType<double>();
    expect(own.every((v) => v < 20.5), isTrue);
  });

  test('every number of every band day is the same', () {
    for (final d in days) {
      final id = hsDay(d);
      expect(beside.scalars[id], alone.scalars[id], reason: id);
      expect(beside.strainCurve[id], alone.strainCurve[id], reason: id);
    }
  });

  test('nor does a raw-readings night or a cloud workout change a band day', () {
    for (final d in days) {
      final id = hsDay(d);
      expect(besideOthers.scalars[id], alone.scalars[id], reason: id);
      expect(besideOthers.strainCurve[id], alone.strainCurve[id], reason: id);
    }
    expect(besideOthers.nights, alone.nights);
    expect(besideOthers.series, alone.series);
  });

  test('what the server gets is the same: nights, score inputs, workouts', () {
    expect(beside.nights, alone.nights);
    expect(beside.series, alone.series);
    expect(beside.uploads, alone.uploads);
  });

  test('no imported night is in the habitual-sleep history', () {
    expect(beside.sleepHistory, {for (final d in days) hsDay(d)});
  });

  test('no prompt about a bout the import already lists', () async {
    final rows = await (await LocalDb.instance).query('activity_suggestions');
    final from = SyntheticDay.sec(
        DateTime(last.year, last.month, last.day, 17, 35));
    final to = SyntheticDay.sec(
        DateTime(last.year, last.month, last.day, 17, 55));
    expect(
      rows.where((r) =>
          (r['start_ts'] as int) < to && (r['end_ts'] as int) > from),
      isEmpty,
    );
  });

  group('days scored before the fix', () {
    Future<void> oldDay(DateTime d,
            {int version = kAlgoVersion - 1, bool own = false}) =>
        LocalDb.putDayResult(
          dayId: hsDay(d),
          algoVersion: version,
          payloadJson: jsonEncode({
            'scalars': {'strain': 20.5},
            if (own) kOwnInputsKey: true,
          }),
          windowJson: '{}',
          source: 'band',
          series: const {'strain': 20.5},
        );
    Future<Iterable<double>> load() async => (await hsServerProgressSeries(
            LocalRepositoryImpl(getProfileMap: () => const {})))
        .strain
        .whereType<double>();

    test('stay out of what is sent, import or no import', () async {
      await freshDb();
      await oldDay(back(3));
      expect(await load(), isEmpty,
          reason: 'an import could have been there and be deleted since');
      await WhoopImporter.importFiles([
        file(
          'workouts.csv',
          synthWorkoutsCsv([
            workout(back(3).add(const Duration(hours: 12)),
                back(3).add(const Duration(hours: 13)), '20.5'),
          ]),
        ).path,
      ]);
      expect(await load(), isEmpty);
      expect((await const HsSendableDays().day(hsDay(back(3))))!['imported'], 1);
      // Stored again under the new version, as a backfill does: still held.
      await oldDay(back(3), version: kAlgoVersion);
      expect(await load(), isEmpty);
      // Scored again: it counts again.
      await oldDay(back(3), version: kAlgoVersion, own: true);
      expect(await load(), [20.5]);
      expect((await const HsSendableDays().day(hsDay(back(3))))!['imported'],
          isNot(1));
    });

    test('a half-finished new score does not let the old number through',
        () async {
      await freshDb();
      await importWhoop();
      await oldDay(back(3));
      await LocalDb.putDayResult(
        dayId: hsDay(back(3)),
        algoVersion: kAlgoVersion,
        payloadJson: '{"scalars":{},"own_inputs":true}',
        windowJson: '{}',
        source: 'band',
        partial: true,
        series: const {'strain': 1.0},
      );
      expect(await load(), isEmpty);
    });
  });
}
