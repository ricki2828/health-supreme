// Today's log: the one-page Wellness screen. Synthetic data only.
//
// `simple: true` draws the page whatever the build flag says, so these run in
// the suites. The default (flag) wiring is test/hs/today_log_check.dart.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/data/med_store.dart';
import 'package:openstrap_edge/hs_flags.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/profile/settings.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

const _walk = JournalFieldSpec(
  key: 'custom_walk',
  label: 'Walk',
  kind: JournalFieldKind.rating,
  unit: '',
  max: 1,
  step: 1,
  custom: true,
);

const _today = '2026-12-14';

class _Repo extends LocalRepository {
  _Repo({this.habits = const []});
  final List<JournalFieldSpec> habits;
  final Map<String, Map<String, JournalMetricValue>> days = {};
  final List<String> readDates = [];
  final List<String> writeDates = [];
  bool failReads = false;
  bool failWrites = false;

  /// Holds a write until completed, so a second tap can arrive mid-save.
  Completer<void>? gate;

  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(String date) async {
    readDates.add(date);
    if (failReads) throw StateError('read failed');
    return {...?days[date]};
  }

  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => [
    ...kJournalFields,
    ...habits,
  ];

  @override
  Future<void> editJournalMetrics(
    String date,
    void Function(Map<String, JournalMetricValue> day) edit,
  ) async {
    writeDates.add(date);
    final g = gate;
    if (g != null) await g.future;
    if (failWrites) throw StateError('write failed');
    final day = {...?days[date]};
    edit(day);
    days[date] = day;
  }

  @override
  Future<List<Map<String, dynamic>>> getJournal({String range = '30d'}) async =>
      const [];
}

class _App extends AppState {
  _App(this.cycle) : super.forTesting();
  bool cycle;

  @override
  bool get cycleTrackingEnabled => cycle;

  void setCycle(bool on) {
    cycle = on;
    notifyListeners();
  }

  @override
  Future<void> refreshAiReminders() async {}
}

class _Pushes extends NavigatorObserver {
  final List<Route<dynamic>> routes = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    routes.add(route);
  }

  Widget lastPage(BuildContext c) =>
      (routes.last as MaterialPageRoute<dynamic>).builder(c);
}

/// Real time has to pass for sqflite; pumps keep the frame clock moving.
Future<void> _flush(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _settle(WidgetTester t) async {
  for (
    final sw = Stopwatch()..start();
    sw.elapsed < const Duration(seconds: 10);
  ) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(const Duration(milliseconds: 16));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      await _flush(t);
      return;
    }
  }
  fail('the page never left its spinner');
}

Future<_App> _pump(
  WidgetTester t,
  _Repo repo, {
  DateTime Function()? now,
  int? tab,
  bool cycle = false,
  Size size = const Size(360, 800),
  double scale = 1.0,
  _Pushes? pushes,
}) async {
  t.view.physicalSize = Size(size.width * 2, size.height * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final app = _App(cycle);
  app.repo = repo;
  addTearDown(app.dispose);
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        navigatorObservers: [?pushes],
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: WellnessScreen(
          simple: true,
          initialTab: tab,
          now: now ?? () => DateTime(2026, 12, 14, 12),
        ),
      ),
    ),
  );
  return app;
}

Future<void> _seedMed(WidgetTester t, {bool skipFirst = false}) async {
  await t.runAsync(() async {
    final db = await LocalDb.instance;
    await db.delete('med_def');
    await db.delete('med_dose');
    await MedDb.putDef(
      db,
      MedDef(
        key: 'vitd',
        label: 'Vitamin D',
        schedule: const [MedSchedule(8 * 60, []), MedSchedule(20 * 60, [])],
        createdAt: DateTime(2026, 12, 10).millisecondsSinceEpoch,
      ),
    );
    if (skipFirst) {
      await MedDb.mark(
        db,
        medKey: 'vitd',
        date: _today,
        slotMin: 8 * 60,
        taken: false,
        skipped: true,
      );
    }
  });
}

Future<void> _clearMeds(WidgetTester t) => t.runAsync(() async {
  final db = await LocalDb.instance;
  await db.delete('med_def');
  await db.delete('med_dose');
  await db.delete('journal_metric');
});

Future<List<Map<String, Object?>>> _doseRows(WidgetTester t) async =>
    await t.runAsync(() async {
      final db = await LocalDb.instance;
      return db.query('med_dose', orderBy: 'slot_min');
    }) ??
    const [];

Finder _tick(String title) => find.byKey(Key('hs-tick-$title'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'hs_today_log_test.db';
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    WellnessScreen.tabRequest.value = -1;
  });
  tearDownAll(LocalDb.close);

  group('mood', () {
    testWidgets('every word fits whole at 1.3 on a 360 phone', (t) async {
      await _clearMeds(t);
      await _pump(t, _Repo(), scale: 1.3);
      await _settle(t);
      for (var n = 1; n <= 5; n++) {
        final word = ['Low', 'Flat', 'OK', 'Good', 'Great'][n - 1];
        final box = t.getSize(find.byKey(Key('hs-log-mood-$n')));
        expect(box.height, greaterThanOrEqualTo(48));
        expect(
          t.getSize(find.text(word)).width,
          lessThanOrEqualTo(box.width),
          reason: '$word is wider than its button',
        );
        expect(t.widget<Text>(find.text(word)).softWrap, isFalse);
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('one tap saves today\'s; changing it keeps one entry', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await _clearMeds(t);
      final repo = _Repo();
      await _pump(t, repo);
      await _settle(t);
      expect(find.text('Not answered yet'), findsOneWidget);

      await t.tap(find.byKey(const Key('hs-log-mood-4')));
      await _flush(t);
      expect(repo.days[_today]!['mood']!.value, 4.0);
      expect(repo.writeDates, [_today]);
      expect(
        find.bySemanticsLabel('Good, mood 4 of 5, selected'),
        findsOneWidget,
      );

      await t.tap(find.byKey(const Key('hs-log-mood-2')));
      await _flush(t);
      expect(repo.days[_today]!['mood']!.value, 2.0);
      expect(repo.days[_today]!.keys.where((k) => k == 'mood'), hasLength(1));
      expect(
        find.bySemanticsLabel('Flat, mood 2 of 5, selected'),
        findsOneWidget,
      );

      await t.tap(find.byKey(const Key('hs-log-mood-2')));
      await _flush(t);
      expect(repo.days[_today]!.containsKey('mood'), isFalse);
      expect(find.text('Not answered yet'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('each word is its own screen-reader stop with its state', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await _clearMeds(t);
      final repo = _Repo()
        ..days[_today] = {'mood': const JournalMetricValue(3)};
      await _pump(t, repo);
      await _settle(t);
      expect(
        find.bySemanticsLabel('OK, mood 3 of 5, selected'),
        findsOneWidget,
      );
      for (final w in [
        'Low, mood 1 of 5',
        'Flat, mood 2 of 5',
        'Good, mood 4 of 5',
        'Great, mood 5 of 5',
      ]) {
        expect(find.bySemanticsLabel(w), findsOneWidget);
      }
      for (final w in ['Low', 'Flat', 'OK', 'Good', 'Great']) {
        expect(find.text(w), findsOneWidget);
      }
      handle.dispose();
    });

    testWidgets('a mood that fails to save goes back and says so', (t) async {
      await _clearMeds(t);
      final repo = _Repo();
      await _pump(t, repo);
      await _settle(t);
      repo.failWrites = true;
      await t.tap(find.byKey(const Key('hs-log-mood-5')));
      await _flush(t);
      expect(find.text('Not answered yet'), findsOneWidget);
      expect(
        find.text('That did not save. It is back as it was.'),
        findsOneWidget,
      );
      expect(repo.days[_today]?.containsKey('mood') ?? false, isFalse);
    });

    testWidgets('Add a note opens the journal composer', (t) async {
      await _clearMeds(t);
      final pushes = _Pushes();
      await _pump(t, _Repo(), pushes: pushes);
      await _settle(t);
      pushes.routes.clear();
      await t.tap(find.byKey(const Key('hs-log-note')));
      expect(pushes.routes, hasLength(1));
      expect(
        pushes.lastPage(t.element(find.byType(Scaffold).first)),
        isA<JournalCompose>(),
      );
    });
  });

  group('habits', () {
    testWidgets('loading, empty and ticked are three different pages', (
      t,
    ) async {
      await _clearMeds(t);
      await _pump(t, _Repo());
      expect(find.text('Reading your habits'), findsOneWidget);
      expect(find.text('No habits yet'), findsNothing);
      await _settle(t);
      expect(find.text('Reading your habits'), findsNothing);
      expect(find.text('No habits yet'), findsOneWidget);
      expect(find.text('Nothing scheduled'), findsOneWidget);
    });

    testWidgets('tick in place, spoken state, undo by tapping again', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await _clearMeds(t);
      final repo = _Repo(habits: const [_walk]);
      await _pump(t, repo);
      await _settle(t);
      expect(find.bySemanticsLabel('Walk, not done'), findsOneWidget);
      expect(
        t.getSize(_tick('Walk')).height,
        greaterThanOrEqualTo(48),
        reason: 'the tick target is under 48',
      );

      await t.tap(_tick('Walk'));
      await _flush(t);
      expect(repo.days[_today]!['custom_walk']!.value, 1.0);
      expect(find.bySemanticsLabel('Walk, done'), findsOneWidget);

      await t.tap(_tick('Walk'));
      await _flush(t);
      expect(repo.days[_today]!.containsKey('custom_walk'), isFalse);
      expect(find.bySemanticsLabel('Walk, not done'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('two quick taps make one write, not two entries', (t) async {
      await _clearMeds(t);
      final repo = _Repo(habits: const [_walk])..gate = Completer<void>();
      await _pump(t, repo);
      await _settle(t);

      await t.tap(_tick('Walk'));
      await t.pump();
      await t.tap(_tick('Walk'));
      await t.pump();
      expect(repo.writeDates, hasLength(1));

      repo.gate!.complete();
      await _flush(t);
      expect(repo.writeDates, hasLength(1));
      expect(repo.days[_today]!['custom_walk']!.value, 1.0);
    });

    testWidgets('a tick that fails to save goes back and says so', (t) async {
      final handle = t.ensureSemantics();
      await _clearMeds(t);
      final repo = _Repo(habits: const [_walk]);
      await _pump(t, repo);
      await _settle(t);
      repo.failWrites = true;
      await t.tap(_tick('Walk'));
      await _flush(t);
      expect(find.bySemanticsLabel('Walk, not done'), findsOneWidget);
      expect(find.bySemanticsLabel('Walk, done'), findsNothing);
      expect(
        find.text('That did not save. It is back as it was.'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('the row says how many of the last 14 days', (t) async {
      await _clearMeds(t);
      await t.runAsync(() async {
        await LocalDb.putJournalMetrics('2026-12-12', {
          'custom_walk': const JournalMetricValue(1),
        });
        await LocalDb.putJournalMetrics('2026-12-13', {
          'custom_walk': const JournalMetricValue(1),
        });
      });
      await _pump(t, _Repo(habits: const [_walk]));
      await _settle(t);
      expect(find.text('2 of 14 days'), findsOneWidget);
      await _clearMeds(t);
    });

    testWidgets('the screen reader gets a tick stop and an options stop', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await _clearMeds(t);
      final repo = _Repo(habits: const [_walk]);
      await _pump(t, repo);
      await _settle(t);
      expect(find.bySemanticsLabel('Options for Walk'), findsOneWidget);
      t.semantics.tap(find.semantics.byLabel('Walk, not done'));
      await _flush(t);
      expect(repo.days[_today]!['custom_walk']!.value, 1.0);
      handle.dispose();
    });

    testWidgets('the name opens options, and Remove asks first', (t) async {
      await _clearMeds(t);
      await _pump(t, _Repo(habits: const [_walk]));
      await _settle(t);
      await t.tap(find.text('Walk'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Days you did it: 0 of 14'), findsOneWidget);
      expect(find.text('Remove Walk'), findsOneWidget);
    });
  });

  group('medication', () {
    testWidgets('one row per scheduled time; tick toggles taken', (t) async {
      final handle = t.ensureSemantics();
      await _seedMed(t);
      await _pump(t, _Repo());
      await _settle(t);
      expect(_tick('Vitamin D'), findsNWidgets(2));
      expect(find.bySemanticsLabel('Vitamin D, not taken'), findsOneWidget);
      expect(find.bySemanticsLabel('Vitamin D, due later'), findsOneWidget);

      await t.tap(_tick('Vitamin D').first);
      await _flush(t);
      var rows = await _doseRows(t);
      expect(rows, hasLength(1));
      expect(rows.single['slot_min'], 8 * 60);
      expect(rows.single['taken_ts'], isNotNull);
      expect(find.bySemanticsLabel('Vitamin D, taken'), findsOneWidget);

      await t.tap(_tick('Vitamin D').first);
      await _flush(t);
      rows = await _doseRows(t);
      expect(rows, hasLength(1), reason: 'a second tap made a second entry');
      expect(rows.single['taken_ts'], isNull);
      expect(find.bySemanticsLabel('Vitamin D, taken'), findsNothing);
      await _clearMeds(t);
      handle.dispose();
    });

    testWidgets('skipped keeps its own mark and word', (t) async {
      final handle = t.ensureSemantics();
      await _seedMed(t, skipFirst: true);
      await _pump(t, _Repo());
      await _settle(t);
      expect(find.bySemanticsLabel('Vitamin D, skipped'), findsOneWidget);
      expect(find.byIcon(LucideIcons.circleSlash), findsOneWidget);
      await _clearMeds(t);
      handle.dispose();
    });

    testWidgets('a dose that fails to save goes back and says so', (t) async {
      final handle = t.ensureSemantics();
      await _seedMed(t);
      await _pump(t, _Repo());
      await _settle(t);
      await t.runAsync(() async {
        final db = await LocalDb.instance;
        await db.execute('ALTER TABLE med_dose RENAME TO med_dose_hidden');
      });
      try {
        await t.tap(_tick('Vitamin D').first);
        await _flush(t);
        expect(find.bySemanticsLabel('Vitamin D, not taken'), findsOneWidget);
        expect(find.bySemanticsLabel('Vitamin D, taken'), findsNothing);
        expect(
          find.text('That did not save. It is back as it was.'),
          findsOneWidget,
        );
      } finally {
        await t.runAsync(() async {
          final db = await LocalDb.instance;
          await db.execute('ALTER TABLE med_dose_hidden RENAME TO med_dose');
        });
      }
      await _clearMeds(t);
      handle.dispose();
    });

    testWidgets('the name opens the dose options (skip, days, remove)', (
      t,
    ) async {
      await _seedMed(t);
      await _pump(t, _Repo());
      await _settle(t);
      await t.tap(find.text('Vitamin D').first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Skipped on purpose'), findsOneWidget);
      expect(find.text('Which days it is due'), findsOneWidget);
      expect(find.text('Remove Vitamin D'), findsOneWidget);
      await _clearMeds(t);
    });

    testWidgets('adherence is a line under the doses', (t) async {
      await _seedMed(t);
      await _pump(t, _Repo());
      await _settle(t);
      expect(find.textContaining('doses taken, last 7 days'), findsOneWidget);
      await _clearMeds(t);
    });
  });

  group('a read that fails', () {
    testWidgets('one section failing leaves the others usable', (t) async {
      await _seedMed(t);
      final repo = _Repo(habits: const [_walk])..failReads = true;
      await _pump(t, repo);
      await _settle(t);
      expect(find.text('This could not be read'), findsOneWidget);
      expect(find.text('No habits yet'), findsNothing);
      expect(find.text('Today\'s mood could not be read'), findsOneWidget);
      expect(_tick('Vitamin D'), findsNWidgets(2));

      repo.failReads = false;
      await t.tap(find.byKey(const Key('hs-log-mood-retry')));
      await _flush(t);
      expect(find.text('This could not be read'), findsNothing);
      expect(_tick('Walk'), findsOneWidget);
      await _clearMeds(t);
    });

    testWidgets('a failed re-read keeps the rows on screen', (t) async {
      final handle = t.ensureSemantics();
      await _clearMeds(t);
      final repo = _Repo(habits: const [_walk])
        ..days[_today] = {'mood': const JournalMetricValue(4)};
      await _pump(t, repo);
      await _settle(t);
      expect(_tick('Walk'), findsOneWidget);

      repo.failReads = true;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _flush(t);
      expect(_tick('Walk'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Good, mood 4 of 5, selected'),
        findsOneWidget,
      );
      expect(find.text('This could not be read'), findsNothing);
      expect(find.byKey(const Key('hs-stale-retry')), findsOneWidget);

      repo.failReads = false;
      await t.tap(find.byKey(const Key('hs-stale-retry')));
      await _flush(t);
      expect(find.byKey(const Key('hs-stale-retry')), findsNothing);
      handle.dispose();
    });
  });

  group('a new day', () {
    testWidgets('resumed after midnight the page reads the new day', (t) async {
      await _clearMeds(t);
      var now = DateTime(2026, 12, 14, 23, 50);
      final repo = _Repo(habits: const [_walk]);
      await _pump(t, repo, now: () => now);
      await _settle(t);
      expect(repo.readDates.last, '2026-12-14');

      now = DateTime(2026, 12, 15, 0, 10);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _flush(t);
      expect(repo.readDates.last, '2026-12-15');
    });

    testWidgets('a tick on yesterday\'s page writes nothing to either day', (
      t,
    ) async {
      await _clearMeds(t);
      var now = DateTime(2026, 12, 14, 23, 50);
      final repo = _Repo(habits: const [_walk]);
      await _pump(t, repo, now: () => now);
      await _settle(t);

      now = DateTime(2026, 12, 15, 0, 10);
      await t.tap(_tick('Walk'));
      await _flush(t);
      expect(repo.writeDates, isEmpty);
      expect(find.textContaining('A new day has started'), findsOneWidget);
      expect(repo.readDates.last, '2026-12-15');

      await t.tap(_tick('Walk'));
      await _flush(t);
      expect(repo.writeDates, ['2026-12-15']);
    });
  });

  group('where it opens', () {
    Future<void> openWith(WidgetTester t, int? tab) async {
      await _seedMed(t);
      final repo = _Repo(
        habits: [
          for (var i = 0; i < 8; i++)
            JournalFieldSpec(
              key: 'custom_h$i',
              label: 'Habit $i',
              kind: JournalFieldKind.rating,
              unit: '',
              max: 1,
              step: 1,
              custom: true,
            ),
        ],
      );
      await _pump(t, repo, tab: tab, size: const Size(360, 500));
      await _settle(t);
    }

    testWidgets('the dose reminder lands with Medication on screen', (t) async {
      await openWith(t, WellnessScreen.medsTab);
      final r = t.getRect(find.byKey(const ValueKey('dose-vitd@480')));
      expect(r.top, greaterThanOrEqualTo(0));
      expect(r.bottom, lessThanOrEqualTo(500));
      await _clearMeds(t);
    });

    testWidgets('opened plain, Medication is below the fold (control)', (
      t,
    ) async {
      await openWith(t, null);
      final r = t.getRect(find.byKey(const ValueKey('dose-vitd@480')));
      expect(r.top, greaterThan(500));
      await _clearMeds(t);
    });

    testWidgets('a reminder tapped while the page is open scrolls to it', (
      t,
    ) async {
      await openWith(t, null);
      WellnessScreen.tabRequest.value = WellnessScreen.medsTab;
      await t.pump();
      await t.pump();
      final r = t.getRect(find.byKey(const ValueKey('dose-vitd@480')));
      expect(r.top, greaterThanOrEqualTo(0));
      expect(r.bottom, lessThanOrEqualTo(500));
      await _clearMeds(t);
    });

    testWidgets('initialTab 2 lands on Habits', (t) async {
      await openWith(t, 2);
      final r = t.getRect(find.byKey(const ValueKey('habit-custom_h0')));
      expect(r.top, greaterThanOrEqualTo(0));
      expect(r.bottom, lessThanOrEqualTo(500));
      await _clearMeds(t);
    });
  });

  group('More', () {
    Future<Widget> open(WidgetTester t, _Pushes pushes, String key) async {
      // No pump between taps: a pushed page is not built yet, so the page
      // underneath can still be tapped, and no pushed screen runs its loads.
      pushes.routes.clear();
      await t.tap(find.byKey(Key(key)));
      expect(pushes.routes, hasLength(1), reason: '$key opened nothing');
      return pushes.lastPage(t.element(find.byType(Scaffold).first));
    }

    testWidgets('breathing, findings and the sleep plan open their pages', (
      t,
    ) async {
      await _clearMeds(t);
      final pushes = _Pushes();
      await _pump(t, _Repo(), pushes: pushes, size: const Size(360, 1400));
      await _settle(t);
      expect(await open(t, pushes, 'hs-log-breathing'), isA<CalmBreathing>());
      expect(await open(t, pushes, 'hs-log-findings'), isA<JournalFindings>());
      final sleep = await open(t, pushes, 'hs-log-sleep-plan');
      expect(sleep.runtimeType.toString(), '_HsSubPage');
      expect(find.byKey(const Key('hs-log-cycle')), findsNothing);
    });

    testWidgets('Cycle is a row only while tracking is on, and opens', (
      t,
    ) async {
      await _clearMeds(t);
      final pushes = _Pushes();
      final app = await _pump(
        t,
        _Repo(),
        pushes: pushes,
        size: const Size(360, 1400),
      );
      await _settle(t);
      expect(find.byKey(const Key('hs-log-cycle')), findsNothing);
      app.setCycle(true);
      await t.pump();
      expect(find.byKey(const Key('hs-log-cycle')), findsOneWidget);
      final cycle = await open(t, pushes, 'hs-log-cycle');
      expect(cycle.runtimeType.toString(), '_HsSubPage');
    });

    testWidgets('the sleep plan block is not the page', (t) async {
      await _clearMeds(t);
      t.view.physicalSize = const Size(720, 1600);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final app = _App(false)..repo = _Repo();
      addTearDown(app.dispose);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: const Scaffold(
              body: SingleChildScrollView(
                child: WellnessScreen(sleepPlanOnly: true, simple: true),
              ),
            ),
          ),
        ),
      );
      await _flush(t);
      expect(find.byKey(const Key('hs-log-note')), findsNothing);
      expect(find.text('How are you?'), findsNothing);
    });
  });

  group('the upstream build', () {
    testWidgets('without `simple` it keeps its tabs, as before', (t) async {
      await _clearMeds(t);
      final app = _App(false)..repo = _Repo();
      addTearDown(app.dispose);
      t.view.physicalSize = const Size(720, 1600);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: const WellnessScreen(),
          ),
        ),
      );
      await _flush(t);
      expect(find.byType(SubTabs), findsOneWidget);
      expect(find.text('How are you?'), findsNothing);
    }, skip: kHsDarkOnly);
  });

  group('cycle tracking can still be turned on', () {
    testWidgets('Settings has the row and the tap fires its toggle', (t) async {
      t.view.physicalSize = const Size(390 * 3, 2400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      var toggled = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: MoreSettingsView(
            version: '1',
            cycleTracking: false,
            onToggleCycleTracking: () => toggled++,
          ),
        ),
      );
      await t.tap(find.text('Cycle tracking'));
      expect(toggled, 1);
    });
  });
}
