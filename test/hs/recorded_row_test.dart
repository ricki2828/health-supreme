// The Activity tab lists a session Run sent to the server, read-only.
// Synthetic data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/run_strain.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/detection_gate.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/ui2/screens/workout_screen.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

final _start = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 86400;

class _Repo extends LocalRepository {
  _Repo(this.workouts, {this.measured});
  final List<Map<String, dynamic>> workouts;
  final double? measured;
  @override
  Future<HsWindowScore?> windowScore(int startTs, int endTs) async =>
      measured == null ? null : (strain: measured, covered: 1.0, after: true);
  final deleted = <String>[];
  @override
  Future<void> deleteWorkout(String id) async {
    deleted.add(id);
    workouts.removeWhere((w) => w['id'] == id);
  }
  @override
  Future<Map<String, dynamic>> getProfile() async => {'weight_kg': 70.0};
  @override
  Future<Map<String, dynamic>> getInsights() async => {};
  @override
  Future<Map<String, dynamic>> getRecords() async => {'workouts_tracked': workouts.length};
  @override
  Future<Map<String, dynamic>> getChart(String metric,
          {int? from, int? to, Set<String> signals = const {}}) async =>
      {'points': []};
  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async => {'workouts': workouts};
}

class _Offline implements OverlayTransport {
  @override
  Future<OverlayReply> send(OverlayRequest request) async => throw const OverlayNetworkError();
}

HsStoredGate _gate(String? token) => HsStoredGate(tokens: MemoryTokens(token), transport: _Offline());

class _Broken extends HsStoredGate {
  _Broken() : super(tokens: MemoryTokens('t'), transport: _Offline());
  @override
  Future<List<HsSpan>?> known(DatabaseExecutor db, {bool wait = false}) async => throw StateError('no table');
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await LocalDb.close();
    LocalDb.dbName = 'hs_recorded_row_test.db';
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    await LocalDb.instance;
  });
  tearDownAll(() async => LocalDb.close());
  setUp(() => ActivityStore.gate = _gate('t'));
  tearDown(() => ActivityStore.gate = null);

  Future<AppLocalizations> history(WidgetTester t, List<Map<String, dynamic>> own,
      {int seconds = 1800, _Repo? repo, Map<String, Object> prefs = const {}, double height = 844, String? cache}) async {
    SharedPreferences.setMockInitialValues(
        {kHsKnownPref: cache ?? '[[$_start,${_start + seconds},"run"]]', ...prefs});
    await Prefs.ensureLoaded();
    t.view.physicalSize = Size(390, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = AppState.forTesting()..repo = repo ?? _Repo(own);
    addTearDown(app.dispose);
    final l = lookupAppLocalizations(const Locale('en'));
    await t.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<UnitsController>(create: (_) => UnitsController.seed(UnitSystem.metric)),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: WorkoutScreen()),
      ),
    ));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text(l.workoutTabHistory));
    await t.pumpAndSettle();
    await t.tap(find.text(l.workoutTabHistory));
    await t.pumpAndSettle();
    return l;
  }

  testWidgets('the Run Supreme row is there, with nothing to edit or delete', (t) async {
    final l = await history(t, const []);
    final row = find.textContaining('Run Supreme');
    expect(row, findsOneWidget);
    await t.ensureVisible(row);
    await t.pumpAndSettle();
    for (final label in [l.workoutDeleteSessionLabel, l.workoutFixTimesOnSessionLabel]) {
      expect(find.byWidgetPredicate((w) => w is Pressable && w.semanticLabel == label), findsNothing);
    }
    // Nothing opens: no summary, no scoring.
    await t.tap(row);
    await t.pumpAndSettle();
    expect(find.byType(WorkoutScreen), findsOneWidget);
    expect(row, findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  Map<String, dynamic> accepted([String id = 'suggestion:a']) =>
      {'id': id, 'type': 'other', 'start_ts': _start, 'duration_min': 30, 'strain': 4.0};
  const title = 'Looks like a double';

  testWidgets('an accepted copy of a recorded run is asked about, both rows listed', (t) async {
    // Tall: the list only builds what is on screen, and both rows matter here.
    await history(t, [accepted()], height: 2600);
    for (final text in [title, 'You also saved this as a strap workout.', 'Remove strap copy', 'Keep both']) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.textContaining('Run Supreme'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('still asked when the lookup fails: the server rows will do', (t) async {
    ActivityStore.gate = _Broken();
    await history(t, [accepted()], height: 2600);
    expect(find.text(title), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Keep both is remembered', (t) async {
    final repo = _Repo([accepted()]);
    await history(t, const [], repo: repo);
    await t.ensureVisible(find.text('Keep both'));
    await t.pumpAndSettle();
    await t.tap(find.text('Keep both'));
    await t.pumpAndSettle();
    expect(find.text(title), findsNothing);
    expect(repo.deleted, isEmpty);
    expect((await SharedPreferences.getInstance()).getStringList(kHsKeptPref), ['suggestion:a']);
    expect(find.textContaining('Run Supreme'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('already kept: not asked again', (t) async {
    await history(t, [accepted()], prefs: {kHsKeptPref: ['suggestion:a']});
    expect(find.text(title), findsNothing);
    expect(find.textContaining('Run Supreme'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Remove strap copy deletes that workout', (t) async {
    final repo = _Repo([accepted()]);
    await history(t, const [], repo: repo);
    await t.ensureVisible(find.text('Remove strap copy'));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove strap copy'));
    await t.pumpAndSettle();
    expect(repo.deleted, ['suggestion:a']);
    expect(find.text(title), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Keep both drops choices about rows no longer listed', (t) async {
    await history(t, [accepted()], prefs: {kHsKeptPref: ['suggestion:gone']});
    await t.ensureVisible(find.text('Keep both'));
    await t.pumpAndSettle();
    await t.tap(find.text('Keep both'));
    await t.pumpAndSettle();
    expect((await SharedPreferences.getInstance()).getStringList(kHsKeptPref), ['suggestion:a']);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('only accepted detections are asked about', (t) async {
    await history(t, [accepted('manual:a')]);
    expect(find.text(title), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('no link, no question', (t) async {
    ActivityStore.gate = _gate(null);
    await history(t, [accepted()]);
    expect(find.text(title), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('no row once the link is gone', (t) async {
    ActivityStore.gate = _gate(null);
    await history(t, const []);
    expect(find.textContaining('Run Supreme'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('nor a second row for a run under five minutes', (t) async {
    await history(t, [
      {'id': 'own', 'type': 'running', 'start_ts': _start, 'duration_min': 4, 'strain': 2.0},
    ], seconds: 240);
    expect(find.textContaining('Run Supreme'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('no second row where a session of ours covers the run', (t) async {
    await history(t, [
      {'id': 'own', 'type': 'running', 'start_ts': _start, 'duration_min': 30, 'strain': 8.0},
    ]);
    expect(find.textContaining('Run Supreme'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  group('weekly load', () {
    final now = DateTime.now();
    // Early on this week's Monday, so every row here is always "this week".
    final week = DateTime(now.year, now.month, now.day - (now.weekday - 1)).millisecondsSinceEpoch ~/ 1000 + 60;
    final run = '[[$week,${week + 1800},"run",5.2,true]]';
    Map<String, dynamic> own(String id, double? strain, {int at = 0}) =>
        {'id': id, 'type': 'other', 'start_ts': week + at, 'duration_min': 30, 'strain': strain};
    final note = find.textContaining('not in weekly load');

    Future<void> shows(WidgetTester t, String load,
        {List<Map<String, dynamic>> rows = const [], String? cache}) async {
      await history(t, [...rows], cache: cache ?? run, height: 2600);
      expect(find.text(load), findsOneWidget);
    }

    testWidgets('a Run row counts, marked as an estimate', (t) async {
      await shows(t, '~5');
      expect(find.text('Week load'), findsOneWidget);
      expect(note, findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a Run the strap also measured counts that, unmarked', (t) async {
      await history(t, const [], repo: _Repo([], measured: 9.0), cache: run, height: 2600);
      expect(find.text('9'), findsOneWidget);
      expect(find.text('~5'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('it adds to our own sessions', (t) async {
      await shows(t, '~9', rows: [own('own', 4.0, at: 7200)]);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a strap copy of the run is not counted twice', (t) async {
      await shows(t, '~5', rows: [own('suggestion:a', 4.0)]);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('our own scored session stands for the run', (t) async {
      await shows(t, '8', rows: [own('own', 8.0)]);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('our own unscored session does not hide it', (t) async {
      await shows(t, '~5', rows: [own('own', null)]);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('measured strain carries no mark', (t) async {
      await shows(t, '5', cache: '[[$week,${week + 1800},"gym",5.2,false]]');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a Health Connect copy of the run does not zero it', (t) async {
      final db = await LocalDb.instance;
      addTearDown(() => db.delete('imported_workout'));
      await t.runAsync(() => LocalDb.putImportedWorkouts([
            {'uuid': 'hc', 'start_ts': week, 'end_ts': week + 1800, 'kind': 'RUNNING', 'source': 'app.runsupreme'},
          ]));
      await shows(t, '~5');
      expect(note, findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a strap copy hidden for a Health Connect run keeps its load: scored from the band', (t) async {
      final db = await LocalDb.instance;
      addTearDown(() => db.delete('imported_workout'));
      await t.runAsync(() => LocalDb.putImportedWorkouts([
            {'uuid': 'hc2', 'start_ts': week, 'end_ts': week + 1800, 'kind': 'RUNNING', 'source': 'app.runsupreme'},
          ]));
      await history(t, const [], repo: _Repo([], measured: 6.0), cache: '[]', height: 2600);
      expect(find.text('6'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a run in both the phone report table and Health Connect counts once', (t) async {
      final db = await LocalDb.instance;
      addTearDown(() async {
        await db.delete('imported_workout');
        await db.delete('sibling_session');
      });
      await t.runAsync(() async {
        await LocalDb.putImportedWorkouts([
          {'uuid': 'hc3', 'start_ts': week + 30, 'end_ts': week + 1830, 'kind': 'RUNNING', 'source': 'app.runsupreme'},
        ]);
        await db.insert('sibling_session', {
          'id': 'run-0001-abcd', 'app': 'run', 'kind': 'run', 'start_ts': week, 'end_ts': week + 1800,
          'open': 0, 'deleted': 0, 'sent_at': week, 'source': 'signal',
        });
      });
      await history(t, const [], repo: _Repo([], measured: 6.0), cache: '[]', height: 2600);
      expect(find.text('6'), findsOneWidget);
      expect(find.text('12'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a deleted report and its stale Health Connect copy add nothing', (t) async {
      final db = await LocalDb.instance;
      addTearDown(() async {
        await db.delete('imported_workout');
        await db.delete('sibling_session');
      });
      await t.runAsync(() async {
        await LocalDb.putImportedWorkouts([
          {'uuid': 'hc4', 'start_ts': week, 'end_ts': week + 1800, 'kind': 'RUNNING', 'source': 'app.runsupreme'},
        ]);
        await db.insert('sibling_session', {
          'id': 'run-0001-abcd', 'app': 'run', 'kind': 'run', 'start_ts': week, 'end_ts': week + 1800,
          'open': 0, 'deleted': 1, 'sent_at': week, 'source': 'signal',
        });
      });
      await history(t, const [], repo: _Repo([], measured: 6.0), cache: '[]', height: 2600);
      expect(find.text('6'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('with no gate at all, a report the phone has is still listed and counted', (t) async {
      final db = await LocalDb.instance;
      addTearDown(() => db.delete('sibling_session'));
      await t.runAsync(() => db.insert('sibling_session', {
            'id': 'gym-0009-abcd', 'app': 'gym', 'kind': 'gym', 'start_ts': week, 'end_ts': week + 1800,
            'open': 0, 'deleted': 0, 'sent_at': week, 'source': 'signal',
          }));
      await history(t, const [], repo: _Repo([], measured: 6.0), cache: '[]', height: 2600);
      ActivityStore.gate = null;
      await t.pumpWidget(const SizedBox());
      await history(t, const [], repo: _Repo([], measured: 6.0), cache: '[]', height: 2600);
      expect(find.text('6'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a Gym report only the phone has is scored from the band', (t) async {
      final db = await LocalDb.instance;
      addTearDown(() => db.delete('sibling_session'));
      await t.runAsync(() => db.insert('sibling_session', {
            'id': 'gym-0001-abcd', 'app': 'gym', 'kind': 'gym', 'start_ts': week, 'end_ts': week + 1800,
            'open': 0, 'deleted': 0, 'sent_at': week, 'source': 'signal',
          }));
      await history(t, const [], repo: _Repo([], measured: 6.0), cache: '[]', height: 2600);
      expect(find.text('6'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('an old cache with no strain adds nothing, and is not called an import', (t) async {
      await history(t, const [], cache: '[[$week,${week + 1800},"run"]]', height: 2600);
      expect(find.textContaining('Run Supreme'), findsOneWidget);
      expect(find.text('~5'), findsNothing);
      expect(note, findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  });
}
