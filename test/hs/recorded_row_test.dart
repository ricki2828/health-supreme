// The Activity tab lists a session Run sent to the server, read-only.
// Synthetic data.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/detection_gate.dart';
import 'package:openstrap_edge/hs/strap_copy.dart';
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
  _Repo(this.workouts);
  final List<Map<String, dynamic>> workouts;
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
      {int seconds = 1800, _Repo? repo, Map<String, Object> prefs = const {}, double height = 844}) async {
    SharedPreferences.setMockInitialValues({kHsKnownPref: '[[$_start,${_start + seconds},"run"]]', ...prefs});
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

  // The list works in whole minutes; the health record was written to the second.
  testWidgets('Remove clears the health record over the exact saved times', (t) async {
    const health = MethodChannel('flutter_health');
    const device = MethodChannel('dev.fluttercommunity.plus/device_info');
    final messenger = t.binding.defaultBinaryMessenger;
    final deletes = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(health, (call) async {
      if (call.method == 'delete') deletes.add(call.arguments as Map<Object?, Object?>);
      return call.method == 'delete' ? true : null;
    });
    messenger.setMockMethodCallHandler(device, (call) async => throw PlatformException(code: 'none'));
    addTearDown(() {
      messenger.setMockMethodCallHandler(health, null);
      messenger.setMockMethodCallHandler(device, null);
    });
    const id = 'suggestion:a';
    final end = _start + 1850;
    await LocalDb.putSession({
      'id': id,
      'start_ts': _start,
      'end_ts': end,
      'type': 'other',
      'status': 'done',
      'source': 'manual',
      'created_at': _start * 1000,
    });
    addTearDown(() => LocalDb.deleteSession(id));
    final repo = _Repo([accepted()]);
    await history(t, const [], repo: repo, prefs: {'health_sync': true});
    // Run the button's work on the real event loop: the database and health
    // calls behind it do not all finish under the test's fake clock.
    final card = t.widget<HsDoubleCard>(find.byType(HsDoubleCard));
    await t.runAsync(() async {
      card.onRemove();
      for (var i = 0; i < 100 && deletes.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await t.pumpAndSettle();
    // ignore: avoid_print
    print('DIAG deleted=${repo.deleted} sync=${(await SharedPreferences.getInstance()).getBool('health_sync')} '
        'deletes=$deletes');
    expect(deletes, [
      {'dataTypeKey': 'WORKOUT', 'startTime': _start * 1000, 'endTime': end * 1000},
    ]);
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
}
