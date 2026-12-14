// Try again on a correction: says it worked only when that night really was
// worked out again. The engine never throws, so this runs the real one.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/sleep_corrections.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _day = '2026-09-20';
const _other = '2026-09-18';

/// One decoded band second at noon, so a forced re-derive reaches the day.
Future<void> _seed(String day) async {
  final d = DateTime.parse(day);
  final ts =
      DateTime(d.year, d.month, d.day, 12).millisecondsSinceEpoch ~/ 1000;
  await (await LocalDb.instance).insert('decoded_onehz', {
    'device_id': '',
    'ts_ms': ts * 1000,
    'rec_ts': ts,
    'counter': ts % 100000,
    'hr': 60,
    'ax': 0.0,
    'ay': -0.5,
    'az': 0.98,
    'device_family': 'gen4',
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

/// Storing [day]'s result fails, as a full disk would.
Future<void> _breakDay(String day) async => (await LocalDb.instance).execute(
  'CREATE TRIGGER hs_break BEFORE INSERT ON day_result '
  "WHEN NEW.day_id = '$day' BEGIN SELECT RAISE(ABORT, 'broken'); END",
);

Future<void> _mend() async =>
    (await LocalDb.instance).execute('DROP TRIGGER IF EXISTS hs_break');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    LocalDb.dbName = 'hs_sleep_retry_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    sleepCorrectionFailures.clearAll();
    await _seed(_day);
    await _seed(_other);
  });

  tearDown(() async {
    sleepCorrectionFailures.clearAll();
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });

  test(
    'a night that fails again is not called done, one that works is',
    () async {
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      await _breakDay(_day);
      expect(await app.reanalyzeNight(_day), isFalse);
      await _mend();
      expect(await app.reanalyzeNight(_day), isTrue);
      // Now with a stored night: the old one is kept, which is not a success.
      await _breakDay(_day);
      expect(await app.reanalyzeNight(_day), isFalse);
    },
  );

  test('another day that fails does not keep the warning up', () async {
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    await _breakDay(_other);
    expect(await app.reanalyzeNight(_day), isTrue);
  });

  test('a night with no recordings left is not called done', () async {
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    expect(await app.reanalyzeNight('2026-08-01'), isFalse);
  });

  test(
    're-analysing everything answers only the nights it worked out',
    () async {
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      const gone = '2026-08-01'; // no recordings: skipped, not a failed day
      sleepCorrectionFailures
        ..set(_day, kSleepNotReworked)
        ..set(_other, kSleepNotReworked)
        ..set(gone, kSleepNotReworked);
      await _breakDay(_other);
      expect((await app.reanalyzeAll()).failedDays, greaterThan(0));
      expect(sleepCorrectionFailures.value, {
        _other: kSleepNotReworked,
        gone: kSleepNotReworked,
      });
      await _mend();
      expect((await app.reanalyzeAll()).failedDays, 0);
      expect(sleepCorrectionFailures.value, {gone: kSleepNotReworked});
    },
  );
}
