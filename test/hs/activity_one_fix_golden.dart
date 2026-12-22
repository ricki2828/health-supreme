// Run by the CI "goldens" job, WITHOUT the cloud flag: the behaviour of the
// Activity page that the review asked for. Overlapping imports counted once,
// the day turning and coming back from Run or Gym, an import that finishes
// after its page is closed, a failed re-read, a running session, the picker,
// and the actions on All sessions. All figures are made up; every date is in
// November 2026, weeks before the real clock.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/health/health_workout_import.dart';
import 'package:openstrap_edge/hs/activity_changed.dart';
import 'package:openstrap_edge/hs/activity_one.dart';
import 'package:openstrap_edge/hs/suggest_policy.dart';
import 'package:openstrap_edge/hs/suggestion_cards.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/ui2/activity/picker.dart';
import 'package:openstrap_edge/ui2/guides/guide_catalogue.dart';
import 'package:openstrap_edge/ui2/guides/help_screen.dart';
import 'package:openstrap_edge/ui2/screens/log_workout.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/bundled_fonts.dart';
import '../support/kit_icon_finder.dart';

/// Tuesday 24 Nov 2026, noon. A test moves it with `_clockNow`.
final DateTime _start = DateTime(2026, 11, 24, 12);
DateTime _clockNow = _start;

DateTime _at(int daysAgo, int hour, [int minute = 0]) =>
    DateTime(_start.year, _start.month, _start.day - daysAgo, hour, minute);

int _secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

void fixTest(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) {
      _clockNow = _start;
      return withClock(Clock(() => _clockNow), () => body(t));
    });

Map<String, Object?> _row(
  String id,
  String type,
  DateTime start,
  int? minutes,
  double? strain, {
  String? status,
}) => {
  'id': id,
  'type': type,
  'start_ts': _secs(start),
  'duration_min': minutes,
  'strain': ?strain,
  'status': ?status,
};

class _Repo extends LocalRepository {
  _Repo(this.rows);
  List<Map<String, Object?>> rows;
  bool failWorkouts = false, failProfile = false;
  List<HsPlaced> placed = const [];

  /// The next read waits for this, then answers with the rows as they were
  /// when it was asked: a slow answer.
  Completer<void>? holdNext;
  int reads = 0;
  @override
  Future<Map<String, dynamic>> getProfile() async {
    if (failProfile) throw StateError('profile');
    return {};
  }

  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async {
    reads++;
    if (failWorkouts) throw StateError('workouts');
    final asked = rows;
    final hold = holdNext;
    holdNext = null;
    if (hold != null) await hold.future;
    return {'workouts': asked};
  }

  @override
  Future<List<HsPlaced>> reviewedSuggestions() async => placed;
}

/// An importer that waits, then refuses or succeeds. Nothing touches Health.
class _Importer implements HealthWorkoutImporter {
  _Importer(this.grant);
  final Completer<bool> grant;
  int result = 2;
  @override
  bool get routesSupported => false;
  @override
  Future<bool> hasReadPermission() async => false;
  @override
  Future<bool> requestPermission() => grant.future;
  @override
  Future<WorkoutImportResult> sync({
    DateTime? now,
    bool prompt = false,
  }) async => WorkoutImportResult(workouts: result);
}

HsBoutFacts _bout(String id, DateTime start, int minutes) => HsBoutFacts(
  read: true,
  suggestion: ActivitySuggestion(
    id: id,
    kind: ActivityKind.workout,
    startTs: _secs(start),
    endTs: _secs(start.add(Duration(minutes: minutes))),
    revision: 0,
  ),
  id: id,
  start: start,
  end: start.add(Duration(minutes: minutes)),
  covered: .96,
  elevated: .9,
  avgBpm: 142,
  restingBpm: 54,
  maxBpm: 188,
  sport: 'cycling',
  trace: [
    for (var i = 0; i < minutes; i++)
      i == 20
          ? null
          : 96 +
                50 *
                    (i < 6
                        ? i / 6
                        : i > minutes - 6
                        ? (minutes - i) / 6
                        : 1) +
                i % 5,
  ],
);

Finder _text(String s) => find.byWidgetPredicate(
  (w) => w is Text && (w.data ?? '').toLowerCase().contains(s.toLowerCase()),
);

void main() {
  setUpAll(() async {
    await loadFonts();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await LocalDb.close();
    LocalDb.dbName = 'hs_activity_one_fix_golden.db';
    await databaseFactory.deleteDatabase(
      p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
    );
    await LocalDb.instance;
  });
  tearDownAll(() async {
    await LocalDb.close();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    hsImportProblem.value = null;
    hsImportRunning.value = null;
    hsPendingGone.clear();
  });
  tearDown(() async {
    hsImportProblem.value = null;
    hsWorkoutImporter = HealthWorkoutImporter.new;
    for (final u in ['imp1', 'imp2', 'imp3']) {
      await LocalDb.deleteImportedWorkout(u);
    }
  });

  Future<AppState> mount(
    WidgetTester t,
    _Repo repo, {
    double scale = 1,
    Widget home = const Scaffold(body: WorkoutScreen()),
  }) async {
    t.view.physicalSize = const Size(360 * 2, 2000 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    app.repo = repo;
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<LocaleController>.value(
            value: LocaleController.seed(null),
          ),
          ChangeNotifierProvider<UnitsController>(
            create: (_) => UnitsController.seed(UnitSystem.metric),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await _settle(t);
    return app;
  }

  Future<void> imported(String uuid, DateTime start, int minutes) =>
      LocalDb.putImportedWorkouts([
        {
          'uuid': uuid,
          'start_ts': _secs(start),
          'end_ts': _secs(start.add(Duration(minutes: minutes))),
          'kind': 'running',
          'energy_kcal': 300.0,
          'source': 'Apple Watch',
        },
      ]);

  // ── blocker 1 ──────────────────────────────────────────────────────────
  fixTest('hero: an import over your own session is one hour, not two', (
    t,
  ) async {
    await imported('imp1', _at(1, 18), 60);
    await mount(t, _Repo([_row('own', 'cycling', _at(1, 18), 60, 12.0)]));
    expect(find.text('1h 00'), findsOneWidget);
    // Both are still listed under Sessions.
    expect(find.textContaining('Yesterday, 1h 00'), findsNWidgets(2));
    await _end(t);
  });

  fixTest('hero: partial overlap and a separate session', (t) async {
    await imported('imp1', _at(1, 18), 60);
    await imported('imp2', _at(1, 18, 30), 60);
    await mount(
      t,
      _Repo([
        _row('own', 'cycling', _at(1, 18), 60, 12.0),
        _row('walk', 'walking', _at(3, 9), 40, 4.0),
      ]),
    );
    // 18:00 to 19:30 is 1h 30, and the walk adds 40 minutes.
    expect(find.text('2h 10'), findsOneWidget);
    await _end(t);
  });

  fixTest('bars: each height follows that day\'s minutes', (t) async {
    // Slots 0..6 are six days ago .. today.
    const minutes = [60, 0, 30, 90, 0, 15, 45];
    await mount(
      t,
      _Repo([
        for (var i = 0; i < 7; i++)
          if (minutes[i] > 0)
            _row('m$i', 'walking', _at(6 - i, 8), minutes[i], 1.0),
      ]),
    );
    // 60 + 30 + 90 + 15 + 45 = 240 minutes.
    expect(find.text('4h 00'), findsOneWidget);
    for (var i = 0; i < 7; i++) {
      final want = minutes[i] == 0
          ? HsLoadHero.barMin
          : HsLoadHero.barMin +
                (HsLoadHero.barMax - HsLoadHero.barMin) * minutes[i] / 90;
      expect(
        t.getSize(find.byKey(ValueKey('hs-act-bar-$i'))).height,
        closeTo(want, .01),
        reason: 'bar $i',
      );
    }
    await _end(t);
  });

  // ── blocker 2 ──────────────────────────────────────────────────────────
  fixTest('the day turns while the app is away: resume reads again', (t) async {
    _clockNow = DateTime(2026, 11, 24, 23, 50);
    final repo = _Repo([
      _row('late', 'cycling', DateTime(2026, 11, 24, 23, 0), 30, 5.0),
    ]);
    await mount(t, repo);
    expect(find.text('Today, 30 min'), findsOneWidget);
    expect(
      t.getSize(find.byKey(const ValueKey('hs-act-bar-6'))).height,
      HsLoadHero.barMax,
    );
    // Ten past midnight, and a session from Run Supreme has arrived.
    _clockNow = DateTime(2026, 11, 25, 0, 10);
    repo.rows = [
      ...repo.rows,
      _row('new', 'walking', DateTime(2026, 11, 25, 0, 2), 8, 1.0),
    ];
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(t);
    expect(find.text('Yesterday, 30 min'), findsOneWidget);
    expect(find.text('Today, 8 min'), findsOneWidget);
    expect(
      t.getSize(find.byKey(const ValueKey('hs-act-bar-5'))).height,
      HsLoadHero.barMax,
    );
    await _end(t);
  });

  fixTest('a session that lands after the resume shows with no tap', (t) async {
    final repo = _Repo([_row('a', 'cycling', _at(1, 18), 30, 5.0)]);
    await mount(t, repo);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(t);
    // The server answers late: the list changed after this page had read.
    repo.rows = [...repo.rows, _row('b', 'walking', _at(0, 9), 20, 2.0)];
    await _settle(t);
    expect(find.text('Today, 20 min'), findsNothing);
    hsActivityChanged.value++;
    await _settle(t);
    expect(find.text('Today, 20 min'), findsOneWidget);
    await _end(t);
  });

  fixTest('one more look two minutes after the page first opens', (t) async {
    final repo = _Repo([_row('a', 'cycling', _at(1, 18), 30, 5.0)]);
    await mount(t, repo);
    // No resume: the app was opened afresh and Today asked the server first.
    repo.rows = [...repo.rows, _row('b', 'walking', _at(0, 9), 20, 2.0)];
    await t.pump(const Duration(seconds: 100));
    await _settle(t);
    expect(find.text('Today, 20 min'), findsNothing);
    await t.pump(const Duration(seconds: 30));
    await _settle(t);
    expect(find.text('Today, 20 min'), findsOneWidget);
    await _end(t);
  });

  fixTest('one more look two minutes after a resume', (t) async {
    final repo = _Repo([_row('a', 'cycling', _at(1, 18), 30, 5.0)]);
    await mount(t, repo);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(t);
    repo.rows = [...repo.rows, _row('b', 'walking', _at(0, 9), 20, 2.0)];
    await t.pump(const Duration(seconds: 100));
    await _settle(t);
    expect(find.text('Today, 20 min'), findsNothing);
    await t.pump(const Duration(seconds: 30));
    await _settle(t);
    expect(find.text('Today, 20 min'), findsOneWidget);
    await _end(t);
  });

  fixTest('the day turns with the page open: it reads again', (t) async {
    _clockNow = DateTime(2026, 11, 24, 23, 59);
    await mount(
      t,
      _Repo([_row('late', 'cycling', DateTime(2026, 11, 24, 23, 0), 30, 5.0)]),
    );
    expect(find.text('Today, 30 min'), findsOneWidget);
    _clockNow = DateTime(2026, 11, 25, 0, 1);
    await t.pump(const Duration(seconds: 61));
    await _settle(t);
    expect(find.text('Yesterday, 30 min'), findsOneWidget);
    await _end(t);
  });

  fixTest('the same on All sessions', (t) async {
    _clockNow = DateTime(2026, 11, 24, 23, 50);
    final repo = _Repo([
      _row('late', 'cycling', DateTime(2026, 11, 24, 23, 0), 30, 5.0),
    ]);
    await mount(t, repo);
    await _open(t, 'hs-act-door-sessions');
    expect(find.textContaining('Today'), findsWidgets);
    _clockNow = DateTime(2026, 11, 25, 0, 10);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(t);
    // The page in front re-read on its own: its rows now say Yesterday.
    expect(find.textContaining('Yesterday'), findsWidgets);
    await _end(t);
  });

  // ── blocker 3 ──────────────────────────────────────────────────────────
  Future<Completer<bool>> startImportAndLeave(
    WidgetTester t,
    _Repo repo,
  ) async {
    final grant = Completer<bool>();
    hsWorkoutImporter = () => _Importer(grant);
    await mount(t, repo);
    await _open(t, 'hs-act-door-sessions');
    await t.tap(findGlyph(LucideIcons.refreshCw));
    await t.pump();
    // Back to the Activity page while the import waits.
    _back(t);
    await _settle(t);
    expect(find.byType(HsLoadHero), findsOneWidget);
    return grant;
  }

  fixTest('import: leave the page, then it is refused: the page says so', (
    t,
  ) async {
    final grant = await startImportAndLeave(
      t,
      _Repo([_row('a', 'cycling', _at(1, 18), 30, 5.0)]),
    );
    expect(find.text('Workout import needs you'), findsNothing);
    grant.complete(false);
    await _settle(t);
    expect(find.text('Workout import needs you'), findsOneWidget);
    await _end(t);
  });

  fixTest('import: a store that never answers gives the button back', (
    t,
  ) async {
    hsWorkoutImporter = () => _Importer(Completer<bool>());
    await mount(t, _Repo([_row('a', 'cycling', _at(1, 18), 30, 5.0)]));
    await _open(t, 'hs-act-door-sessions');
    final button = find.byWidgetPredicate(
      (w) => w is Pressable && w.semanticLabel == 'Fetch workouts now',
    );
    VoidCallback? tap() => (t.widget(button) as Pressable).onTap;
    expect(tap(), isNotNull);
    tap()!();
    await t.pump();
    expect(tap(), isNull);
    // Nothing else happens on the page: only the clock moves.
    _clockNow = _start.add(kHsImportHang + const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 61));
    await t.pump();
    expect(tap(), isNotNull);
    await _end(t);
  });

  fixTest('import: leave the page, then it works: problem gone, list read', (
    t,
  ) async {
    hsImportProblem.value = 'Health Connect did not grant workouts.';
    final repo = _Repo([_row('a', 'cycling', _at(1, 18), 30, 5.0)]);
    final grant = await startImportAndLeave(t, repo);
    expect(find.text('Workout import needs you'), findsOneWidget);
    // The import brings a session in while the person is on the other page.
    repo.rows = [...repo.rows, _row('b', 'walking', _at(0, 9), 20, 2.0)];
    grant.complete(true);
    await _settle(t);
    expect(find.text('Workout import needs you'), findsNothing);
    expect(find.text('Today, 20 min'), findsOneWidget);
    await _end(t);
  });

  fixTest('import: a second page cannot start another; a hang is let go', (
    t,
  ) async {
    final grant = await startImportAndLeave(t, _Repo(const []));
    await _open(t, 'hs-act-door-sessions');
    Pressable refresh() => t.widget<Pressable>(
      find
          .ancestor(
            of: findGlyph(LucideIcons.refreshCw),
            matching: find.byType(Pressable),
          )
          .first,
    );
    expect(refresh().onTap, isNull);
    // The store never answers: after five minutes the button works again.
    _clockNow = _clockNow.add(const Duration(minutes: 6));
    _back(t);
    await _settle(t);
    await _open(t, 'hs-act-door-sessions');
    expect(refresh().onTap, isNotNull);
    grant.complete(false);
    await _settle(t);
    await _end(t);
  });

  fixTest('a dismissal that could not be saved shows the card again', (
    t,
  ) async {
    await mount(
      t,
      _Repo(const []),
      home: Scaffold(
        body: HsSuggestionSection(
          placed: hsPlace([_bout('strong', _at(1, 8), 42)], _start),
          onLabel: (_) {},
          onDiscard: (_) async => throw StateError('disk'),
          reload: () async => const [],
        ),
      ),
    );
    final no = find.byWidgetPredicate(
      (w) =>
          w is Pressable &&
          (w.semanticLabel == 'Not a workout' ||
              (w.child is Padding &&
                  (w.child as Padding).child is Text &&
                  ((w.child as Padding).child as Text).data ==
                      'Not a workout')),
    );
    expect(no, findsOneWidget);
    t.widget<Pressable>(no).onTap!.call();
    await _settle(t);
    expect(no, findsNothing);
    await t.pump(const Duration(seconds: 5));
    await _settle(t);
    expect(no, findsOneWidget);
    await _end(t);
  });

  // ── should fix ─────────────────────────────────────────────────────────
  fixTest('import card: dismiss, and the reason is on the page it opens', (
    t,
  ) async {
    hsImportProblem.value = 'Health Connect did not grant workouts.';
    await mount(t, _Repo([_row('a', 'cycling', _at(1, 18), 30, 5.0)]));
    await _open(t, 'hs-act-import-open');
    expect(_text('did not grant workouts'), findsOneWidget);
    _back(t);
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('hs-act-import-dismiss')));
    await t.pump();
    expect(find.text('Workout import needs you'), findsNothing);
    await _end(t);
  });

  fixTest('an empty list still has the import card on All sessions', (t) async {
    await mount(t, _Repo(const []));
    await _open(t, 'hs-act-door-sessions');
    expect(_text('import from'), findsOneWidget);
    await _end(t);
  });

  fixTest('a failed re-read keeps the last good page and says so', (t) async {
    final repo = _Repo([_row('a', 'cycling', _at(1, 18), 78, 16.4)]);
    await mount(t, repo);
    expect(find.text('1h 18'), findsOneWidget);
    repo.failWorkouts = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(t);
    expect(find.text('1h 18'), findsOneWidget);
    expect(_text('could not refresh'), findsOneWidget);
    await _end(t);
  });

  fixTest('a slow answer that lands after a newer one is dropped', (t) async {
    final repo = _Repo([_row('a', 'cycling', _at(1, 18), 30, 5.0)]);
    await mount(t, repo);
    expect(find.text('Yesterday, 30 min'), findsOneWidget);
    // A read is asked and is slow: it will answer with the list as it is now.
    final slow = Completer<void>();
    repo.holdNext = slow;
    hsActivityChanged.value++;
    await _settle(t);
    // Then a session lands, and a newer read answers at once.
    repo.rows = [...repo.rows, _row('b', 'walking', _at(0, 9), 20, 2.0)];
    hsActivityChanged.value++;
    await _settle(t);
    expect(find.text('Today, 20 min'), findsOneWidget);
    // The slow one answers now, with the old list.
    slow.complete();
    await _settle(t);
    expect(find.text('Today, 20 min'), findsOneWidget);
    // Nothing is rolled back, and a failed read still falls back to the NEWER
    // good page, not to the slow one's.
    repo.failWorkouts = true;
    hsActivityChanged.value++;
    await _settle(t);
    expect(find.text('Today, 20 min'), findsOneWidget);
    expect(_text('could not refresh'), findsOneWidget);
    await _end(t);
  });

  fixTest('two reads at once show each session once', (t) async {
    final repo = _Repo([_row('a', 'cycling', _at(1, 18), 60, 12.0)]);
    await mount(t, repo);
    final before = repo.reads;
    // Coming back from the background and a changed server list, together.
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    hsActivityChanged.value++;
    await _settle(t);
    expect(repo.reads - before, greaterThanOrEqualTo(2));
    expect(find.textContaining('Yesterday, 1h 00'), findsOneWidget);
    expect(find.text('1h 00'), findsOneWidget);
    await _end(t);
  });

  fixTest('a first read that fails still leaves the doors usable', (t) async {
    final repo = _Repo(const [])..failWorkouts = true;
    await mount(t, repo);
    expect(find.byType(HsLoadHero), findsNothing);
    for (final k in ['run', 'weights', 'other']) {
      expect(find.byKey(ValueKey('hs-act-$k')), findsOneWidget);
    }
    for (final k in ['load', 'steps', 'food', 'past']) {
      expect(find.byKey(ValueKey('hs-act-door-$k')), findsOneWidget);
    }
    await _end(t);
  });

  fixTest('a failed profile read is not "needs your weight"', (t) async {
    await mount(t, _Repo(const [])..failProfile = true);
    expect(find.text('Add weight in profile'), findsNothing);
    await _end(t);
  });

  fixTest('a running session is not in the newest rows or the time', (t) async {
    await mount(
      t,
      _Repo([
        _row('live', 'running', _at(0, 11), null, null, status: 'live'),
        _row('a', 'cycling', _at(1, 18), 30, 5.0),
      ]),
    );
    expect(find.text('Today, 0 min'), findsNothing);
    expect(find.text('30 min'), findsOneWidget);
    await _end(t);
  });

  fixTest('only a running session: the page says so, not "none yet"', (
    t,
  ) async {
    await mount(
      t,
      _Repo([_row('live', 'running', _at(0, 11), null, null, status: 'live')]),
    );
    expect(find.text('Session in progress'), findsOneWidget);
    expect(_text('no sessions recorded'), findsNothing);
    await _end(t);
  });

  fixTest('"Not a workout" then a trip to All sessions: the card stays gone', (
    t,
  ) async {
    final repo = _Repo(const []);
    // Yesterday: an effort that ended over 48 hours ago is never shown.
    repo.placed = hsPlace([_bout('strong', _at(1, 8), 42)], _start);
    expect(repo.placed.single.shown, isTrue);
    await mount(t, repo);
    expect(find.byType(HsSuggestionSection), findsOneWidget);
    // The strong card has the words, the Maybe row a labelled x.
    final byWords = find.ancestor(
      of: find.text('Not a workout'),
      matching: find.byType(Pressable),
    );
    final no = byWords.evaluate().isNotEmpty
        ? byWords.first
        : find.byWidgetPredicate(
            (w) => w is Pressable && w.semanticLabel == 'Not a workout',
          );
    expect(no, findsOneWidget);
    (t.widget(no) as Pressable).onTap!.call();
    await t.pump();
    await _open(t, 'hs-act-door-sessions');
    _back(t);
    await _settle(t);
    expect(find.text('Not a workout'), findsNothing);
    // The undo window closes and the dismissal is saved. The repository here
    // still hands back the old list, as a read that began earlier would.
    await t.pump(const Duration(seconds: 5));
    await _settle(t);
    expect(find.text('Not a workout'), findsNothing);
    await _end(t);
  });

  fixTest('Help from Activity opens the guides that exist', (t) async {
    await mount(
      t,
      _Repo(const []),
      home: const HelpScreen(topic: GuideTopic.activity),
    );
    expect(find.byKey(HelpScreen.emptyKey), findsNothing);
    expect(
      find.byKey(HelpScreen.guideRowKey('alarm-schedule')),
      findsOneWidget,
    );
    for (final id in [
      'heart-rate-zones',
      'delete-workout',
      'start-workout',
      'log-past-workout',
    ]) {
      expect(find.byKey(HelpScreen.guideRowKey(id)), findsNothing, reason: id);
    }
    await _end(t);
  });

  // ── tests the review asked for ────────────────────────────────────────
  fixTest('OTHER lists CrossFit, HIIT, Circuit and Cycling', (t) async {
    await mount(t, _Repo(const []));
    await t.tap(find.byKey(const ValueKey('hs-act-other')));
    await _settle(t);
    expect(find.byType(ActivityPicker), findsOneWidget);
    for (final name in ['crossfit', 'hiit', 'circuit', 'cycling']) {
      await t.enterText(find.byType(TextField), name);
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(_text(name), findsWidgets, reason: name);
    }
    await _end(t);
  });

  fixTest('All sessions: delete asks first, fix times opens, score answers', (
    t,
  ) async {
    await imported('imp3', _at(2, 10), 45);
    await mount(t, _Repo([_row('own', 'cycling', _at(1, 18), 30, 5.0)]));
    await _open(t, 'hs-act-door-sessions');
    final l = lookupAppLocalizations(const Locale('en'));
    Finder pressable(String label) => find.byWidgetPredicate(
      (w) => w is Pressable && w.semanticLabel == label,
    );
    Future<void> tapRow(Finder f) async {
      await t.ensureVisible(f.first);
      await _settle(t);
      // Straight to the handler: the label is the row's own, the hit test is
      // not what this test is about.
      (t.widget(f.first) as Pressable).onTap!.call();
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
    }

    // Delete asks first: a sheet with Remove and Keep it; Keep it leaves it.
    await tapRow(pressable(l.workoutDeleteSessionLabel));
    // The big buttons draw their words in capitals.
    expect(_text('keep it'), findsOneWidget);
    expect(_text('remove'), findsOneWidget);
    await t.tap(_text('keep it'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(_text('keep it'), findsNothing);
    expect(pressable(l.workoutDeleteSessionLabel), findsWidgets);
    // Fix the times opens the form.
    await tapRow(pressable(l.workoutFixTimesOnSessionLabel));
    expect(find.byType(LogWorkout), findsOneWidget);
    _back(t);
    await _settle(t);
    // Score: the import has no heart rate stored, and the page says so.
    await t.ensureVisible(find.textContaining('Apple Watch').first);
    await _settle(t);
    await t.tap(find.textContaining('Apple Watch').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('no longer stored'), findsOneWidget);
    await _end(t);
  });
}

void _back(WidgetTester t) =>
    Navigator.of(t.element(find.byType(Scaffold).last)).pop();

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _open(WidgetTester t, String key) async {
  await t.tap(find.byKey(ValueKey(key)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  await _settle(t);
}

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 30));
}
