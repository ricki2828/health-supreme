// Run by the CI "goldens" job (Health Supreme build): the Health pages read
// through a fake repository, not handed their data, and every moved entry
// point opened from its new page. Synthetic figures only. No golden files.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/findings.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/health_one.dart';
import 'package:openstrap_edge/hs/trend_page.dart' show HsTrendLoader;
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/profile/wearable_numbers.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';
import 'trend_fixtures.dart';

String _dayOf(DateTime n) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${n.year}-${two(n.month)}-${two(n.day)}';
}

final String _today = _dayOf(DateTime.now());
final String _yesterday = _dayOf(
  DateTime.now().subtract(const Duration(days: 1)),
);

Map<String, dynamic> _night(String state, {bool sleep = true}) => {
  'status': {'today_day': _today, 'overnight_state': state},
  if (sleep) ...{
    'sleep': {'duration_min': 436},
    'daily': {'resting_hr': 54},
    'hrv': {'rmssd': 53, 'confidence': 1.0},
    'resp': 14.5,
  },
};

class FakeRepo extends LocalRepository {
  FakeRepo(this.today);
  Map<String, dynamic> today;
  bool failToday = false;
  int todayReads = 0;
  Completer<void>? hold;
  final asked = <String>[];

  @override
  Future<Map<String, dynamic>> getToday() async {
    todayReads++;
    final h = hold;
    if (h != null) await h.future;
    if (failToday) throw StateError('read failed');
    return today;
  }

  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<Map<String, dynamic>> getProfile() async => const {};
  @override
  Future<List<String>> availableDays() async => [_today, _yesterday];
  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => const {};
  @override
  Future<Map<String, dynamic>> getDayTimeline(String date) async => {
    'date': date,
    'highs': {
      'low_hr': {'v': 48},
      'peak_hr': {'v': 162},
    },
  };
  @override
  Future<Map<String, dynamic>> getDayLungs(String date) async {
    asked.add(date);
    return {
      'resp': {'value': date == _today ? 14.6 : 15.2},
    };
  }

  @override
  Future<Map<String, dynamic>> getDayWear(String date) async => const {
    'worn_min': 1290,
    'coverage_pct': 90,
  };
  @override
  Future<Map<String, dynamic>> getDayHrv(String date) async => const {
    'rmssd': 62,
  };
}

HsTrendLoader _loader = (k) async => fixtureData(k, 90);

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

Future<AppState> show(
  WidgetTester t,
  Widget screen, {
  FakeRepo? repo,
  double scale = 1,
}) async {
  t.view.physicalSize = const Size(360 * 2, 3000 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final app = AppState.forTesting();
  addTearDown(app.dispose);
  if (repo != null) app.repo = repo;
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<ThemeController>.value(
          value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
        ),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(body: SafeArea(child: screen)),
      ),
    ),
  );
  await settle(t);
  return app;
}

Finder ci(String s) => find.byWidgetPredicate(
  (w) => w is Text && (w.data ?? '').toLowerCase() == s.toLowerCase(),
);

void main() {
  setUpAll(loadFonts);

  group('Health page read from a repository', () {
    testWidgets('settled night with sleep: rows, doors, no gap card', (
      t,
    ) async {
      await atFixtureDay(() async {
        await show(
          t,
          HealthScreen(trendLoader: _loader),
          repo: FakeRepo(_night('ready')),
        );
        expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
        expect(find.byKey(kHsDoorLabs), findsOneWidget);
        expect(find.textContaining('last night'), findsNothing);
        expect(find.textContaining('Last night'), findsNothing);
      });
    });

    testWidgets('settled night with none: says so, about last night', (
      t,
    ) async {
      await atFixtureDay(() async {
        await show(
          t,
          HealthScreen(trendLoader: _loader),
          repo: FakeRepo(_night('ready', sleep: false)),
        );
        expect(find.text('No sleep for last night'), findsOneWidget);
      });
    });

    testWidgets('night still being scored: not "no sleep"', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          HealthScreen(trendLoader: _loader),
          repo: FakeRepo(_night('building', sleep: false)),
        );
        expect(
          find.text('Last night is still being worked out'),
          findsOneWidget,
        );
        expect(find.text('No sleep for last night'), findsNothing);
      });
    });

    testWidgets('night not arrived: not "no sleep"', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          HealthScreen(trendLoader: _loader),
          repo: FakeRepo(_night('missing', sleep: false)),
        );
        expect(
          find.text('Nothing from last night has arrived yet'),
          findsOneWidget,
        );
        expect(find.text('No sleep for last night'), findsNothing);
      });
    });

    testWidgets('while the day loads: rows and doors, no gap card', (t) async {
      await atFixtureDay(() async {
        final repo = FakeRepo(_night('ready', sleep: false))
          ..hold = Completer<void>();
        await show(t, HealthScreen(trendLoader: _loader), repo: repo);
        expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
        expect(find.byKey(kHsDoorMeasures), findsOneWidget);
        expect(find.textContaining('No sleep'), findsNothing);
        expect(find.textContaining('Couldn’t load'), findsNothing);
        repo.hold!.complete();
        await settle(t);
        expect(find.text('No sleep for last night'), findsOneWidget);
      });
    });

    testWidgets('a failed read: one plain line, retry, the rest usable', (
      t,
    ) async {
      await atFixtureDay(() async {
        final repo = FakeRepo(_night('ready'))..failToday = true;
        await show(t, HealthScreen(trendLoader: _loader), repo: repo);
        expect(find.text('Couldn’t load last night'), findsOneWidget);
        expect(find.textContaining('No sleep'), findsNothing);
        expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
        expect(find.byKey(kHsDoorLabs), findsOneWidget);
        repo.failToday = false;
        await t.tap(find.text('Try again'));
        await settle(t);
        expect(find.text('Couldn’t load last night'), findsNothing);
      });
    });
  });

  group('a new day while the app is in the background', () {
    final evening = DateTime(2026, 11, 24, 23, 50);
    final after = DateTime(2026, 11, 25, 0, 10);

    Future<FakeRepo> overnight(WidgetTester t, {required bool fails}) async {
      final repo = FakeRepo(_night('ready', sleep: false));
      await withClock(Clock.fixed(evening), () async {
        await show(t, HealthScreen(trendLoader: _loader), repo: repo);
      });
      expect(find.text('No sleep for last night'), findsOneWidget);
      final before = repo.todayReads;
      repo
        ..failToday = fails
        ..today = _night('ready');
      await withClock(Clock.fixed(after), () async {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await settle(t);
      });
      expect(repo.todayReads, greaterThan(before));
      return repo;
    }

    testWidgets('the night card is read again', (t) async {
      await overnight(t, fails: false);
      expect(find.textContaining('No sleep'), findsNothing);
      expect(find.text('Couldn’t load last night'), findsNothing);
    });

    testWidgets('a failed re-read does not keep yesterday’s card', (t) async {
      await overnight(t, fails: true);
      expect(find.textContaining('No sleep'), findsNothing);
      expect(find.text('Couldn’t load last night'), findsOneWidget);
    });
  });

  group('All measures read from a repository', () {
    // No `explore:` here: the page has to ask for the counts itself. A test has
    // no database, so the read fails, and the page must say so with a retry
    // rather than spin.
    testWidgets('the page loads its own counts', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          const HealthScreen(page: HsHealthPage.measures, pushed: true),
          repo: FakeRepo(_night('ready')),
        );
        expect(find.text('Could not read your measures'), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);
      });
    });

    testWidgets('a failed day is not 0 of 30 days', (t) async {
      await atFixtureDay(() async {
        final repo = FakeRepo(_night('ready'))..failToday = true;
        await show(
          t,
          const HealthScreen(
            page: HsHealthPage.measures,
            pushed: true,
            explore: ExploreData(counts: {'rhr': 30}),
          ),
          repo: repo,
        );
        expect(find.text('Couldn’t load the last 30 days'), findsOneWidget);
        expect(
          find.text('Days with a score in the last 30 days'),
          findsNothing,
        );
        expect(find.textContaining('of the last 30 nights'), findsNothing);
        repo.failToday = false;
        // The day's readings failed with it and have a retry of their own below.
        await t.tap(
          find.descendant(
            of: find.widgetWithText(
              StatusCard,
              'Couldn’t load the last 30 days',
            ),
            matching: find.text('Try again'),
          ),
        );
        await settle(t);
        expect(find.text('Couldn’t load the last 30 days'), findsNothing);
        expect(
          find.text('Days with a score in the last 30 days'),
          findsOneWidget,
        );
      });
    });

    testWidgets('the day’s readings load and the day switcher steps', (
      t,
    ) async {
      final h = t.ensureSemantics();
      await atFixtureDay(() async {
        final repo = FakeRepo(_night('ready'));
        await show(
          t,
          const HealthScreen(
            page: HsHealthPage.measures,
            pushed: true,
            explore: ExploreData(counts: {'rhr': 30, 'stress': 30}),
          ),
          repo: repo,
        );
        expect(find.text('Heart rate range'), findsOneWidget);
        expect(find.text('14.6'), findsOneWidget);
        // Step to the day before: the readings are read for it.
        await t.tap(find.bySemanticsLabel('Previous day'));
        await settle(t);
        expect(repo.asked, contains(_yesterday));
        expect(find.text('15.2'), findsOneWidget);
        // The device's own cells are for the day on screen too.
        expect(
          t.widget<WearableCells>(find.byType(WearableCells)).date,
          _yesterday,
        );
      });
      h.dispose();
    });

    testWidgets('wear time, stress and the HRV deep dive open', (t) async {
      await atFixtureDay(() async {
        final repo = FakeRepo(_night('ready'));
        await show(
          t,
          const HealthScreen(
            page: HsHealthPage.measures,
            pushed: true,
            explore: ExploreData(counts: {'stress': 30, 'worn_min': 30}),
          ),
          repo: repo,
        );
        await t.tap(find.text('Wear time').last);
        await settle(t);
        expect(
          t.widget<MetricDetail>(find.byType(MetricDetail)).metricKey,
          'wear',
        );
        Navigator.of(t.element(find.byType(Scaffold).last)).pop();
        await settle(t);
        await t.tap(find.text('Time, frequency and non-linear'));
        await settle(t);
        expect(
          t.widget<Investigate>(find.byType(Investigate)).metricKey,
          'hrv',
        );
      });
    });

    testWidgets('Lab results does not spin for ever', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          const HealthScreen(page: HsHealthPage.labs, pushed: true),
          repo: FakeRepo(_night('ready')),
        );
        expect(
          ci('Add a result').evaluate().isNotEmpty ||
              find.text('Try again').evaluate().isNotEmpty,
          isTrue,
        );
      });
    });
  });

  group('moved entries open from their new page', () {
    testWidgets('stress and skin temperature rows', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          const HealthScreen(
            data: HealthData(
              daysWithData: 30,
              today: {
                'skin_temp': {'value': 0.4, 'confidence': 1.0},
              },
            ),
            explore: ExploreData(counts: {'stress': 30, 'skin_temp_z': 30}),
            vitals: VitalsData(),
            page: HsHealthPage.measures,
          ),
        );
        await t.tap(find.text('Stress'));
        await settle(t);
        expect(
          t.widget<MetricDetail>(find.byType(MetricDetail)).metricKey,
          'stress',
        );
        Navigator.of(t.element(find.byType(Scaffold).last)).pop();
        await settle(t);
        await t.tap(find.text('Skin temperature').first);
        await settle(t);
        expect(
          t.widget<MetricDetail>(find.byType(MetricDetail)).metricKey,
          'skin_temp',
        );
      });
    });

    testWidgets('findings log opens from the top of Health', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          HealthScreen(
            data: HealthData(
              daysWithData: 30,
              findings: const [
                Finding(FindingKind.lowReadiness, '2026-11-20', score: 31),
              ],
            ),
            trends: fixtureAll(90),
          ),
        );
        await t.tap(ci('See all'));
        await settle(t);
        expect(find.byType(FindingsLog), findsOneWidget);
      });
    });

    testWidgets('the report door reaches the share path', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          HealthScreen(
            data: const HealthData(daysWithData: 30),
            trends: fixtureAll(90),
          ),
        );
        await t.runAsync(() async {
          await t.tap(find.byKey(kHsDoorReport));
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await t.pump();
        // No database or share sheet in a test: the path ends in the snack bar
        // _shareReport shows on any failure, which proves the door got there.
        expect(find.byType(SnackBar), findsOneWidget);
      });
    });
  });
}
