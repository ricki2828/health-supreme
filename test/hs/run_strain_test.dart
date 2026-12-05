// A Run session the strap also measured is scored from the strap's heart rate.
// Synthetic data.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/models.dart';
import 'package:openstrap_edge/hs/detection_gate.dart';
import 'package:openstrap_edge/hs/run_strain.dart';
import 'package:openstrap_edge/hs/timeline.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 1 Hz HR at 150 bpm from [start].
Future<void> _seedHr(int start, int seconds) => LocalDb.commitSyncBatch([
      for (var ts = start; ts < start + seconds; ts++)
        RawRecord(counter: ts, packetType: 47, hex: 'run$ts', capturedAt: ts * 1000, recTs: ts),
    ], [
      for (var ts = start; ts < start + seconds; ts++)
        Sample(
          tsEpoch: ts,
          counter: ts,
          hr: 150,
          rrIntervalsMs: const [],
          ax: 0,
          ay: 0,
          az: 0,
          spo2RedRaw: 0,
          spo2IrRaw: 0,
          skinTempRaw: 0,
        ),
    ], deviceFamily: 'gen4');

void main() {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final run = (start: now - 7200, end: now - 5400, app: 'run', strain: 4.0, estimated: true);
  final key = '${run.start}-${run.end}';

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await LocalDb.close();
    LocalDb.dbName = 'hs_run_strain_test.db';
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    for (var d = 1; d <= 7; d++) {
      await LocalDb.putMetricSeriesValue('2023-01-0$d', 'quiet_hrr', 0.20);
    }
  });
  tearDownAll(() async => LocalDb.close());
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('scoring a window', () {
    final repo = LocalRepositoryImpl(
        getProfileMap: () => {'age': 30, 'weight_kg': 75.0, 'height_cm': 180.0, 'sex': 'm', 'resting_hr': 55});

    test('covered by heart rate: a strain, and nothing saved', () async {
      await _seedHr(1700000000, 1800);
      expect(await repo.windowStrain(1700000000, 1700001800), greaterThan(0));
      expect(await LocalDb.sessionsInRange(0, 1 << 40), isEmpty);
    });

    test('under four fifths covered: no figure', () async {
      await _seedHr(1700100000, 900);
      expect(await repo.windowStrain(1700100000, 1700101800), isNull);
    });

    test('no heart rate: no figure', () async {
      expect(await repo.windowStrain(1700200000, 1700201800), isNull);
    });
  });

  group('on recorded sessions', () {
    Future<double?> nine(int a, int b) async => 9.0;
    Future<double?> none(int a, int b) async => null;

    test('a Run takes the measured figure, a Gym session keeps its own', () async {
      final gym = (start: run.start, end: run.end, app: 'gym', strain: 3.0, estimated: true);
      expect(await hsMeasuredRecorded([run, gym], nine), [
        (start: run.start, end: run.end, app: 'run', strain: 9.0, estimated: false),
        gym,
      ]);
    });

    test('no figure: the estimate stands', () async {
      expect(await hsMeasuredRecorded([run], none), [run]);
    });

    test('the figure outlives the raw heart rate', () async {
      await hsMeasuredRecorded([run], nine);
      expect((await hsMeasuredRecorded([run], none)).single.strain, 9.0);
    });

    test('scored once: a later figure does not replace it', () async {
      await hsMeasuredRecorded([run], nine);
      expect((await hsMeasuredRecorded([run], (a, b) async => 12.0)).single.strain, 9.0);
    });

    test('a scorer that throws costs nothing', () async {
      expect(await hsMeasuredRecorded([run], (a, b) => throw StateError('no table')), [run]);
    });

    test('old figures are dropped, and unlinking forgets them all', () async {
      SharedPreferences.setMockInitialValues({kHsRunStrainPref: '{"1000-2000":5.0}'});
      await hsMeasuredRecorded([run], nine);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kHsRunStrainPref), '{"$key":9.0}');
      await hsForgetKnown();
      expect(prefs.containsKey(kHsRunStrainPref), isFalse);
    });

    test('the Activity list row is measured too', () async {
      DateTime at(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000);
      final row = HsSession(
          start: at(run.start), end: at(run.end), kind: 'run', from: HsFrom.run, strain: 4.0, estimated: true);
      final got = (await hsMeasuredTimeline([row], nine)).single;
      expect((got.strain, got.estimated, got.from), (9.0, false, HsFrom.run));
    });
  });
}
