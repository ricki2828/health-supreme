// Run by the CI "goldens" job (Health Supreme build, no cloud flag): Health on
// one page, All measures and Lab results, with the assertions that the old
// sub-tabs' entry points still arrive. Synthetic figures only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/hs/health_one.dart';
import 'package:openstrap_edge/hs/trend_page.dart' show HsTrendPage;
import 'package:openstrap_edge/hs/weigh_in.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';
import 'trend_fixtures.dart';

const _keys = ['hrv', 'resting_hr', 'sleep', 'readiness', 'resp_rate'];

/// Every catalogue series has history (the page hides nothing it knows of).
const _counts = <String, int>{
  'rhr': 30,
  'rmssd': 30,
  'hrv_cv': 30,
  'lf_hf': 30,
  'dip_pct': 30,
  'hrr_bpm': 12,
  'tst_min': 30,
  'efficiency': 30,
  'deep_min': 30,
  'rem_min': 30,
  'nap_min': 4,
  'resp_rate': 30,
  'brv_cv': 30,
  'steps': 30,
  'active_min': 30,
  'calories': 30,
  'strain': 30,
  'trimp': 30,
  'skin_temp_z': 30,
  'worn_min': 30,
  'stress': 30,
};

String get _today {
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${n.year}-${two(n.month)}-${two(n.day)}';
}

VitalsData get _vitals => VitalsData(
  day: _today,
  days: [_today],
  timeline: const {
    'highs': {
      'low_hr': {'v': 48},
      'peak_hr': {'v': 162},
    },
  },
  lungs: const {
    'resp': {'value': 14.6},
  },
  wear: const {'worn_min': 1290, 'coverage_pct': 90},
  hrv: const {'rmssd': 62},
);

LabsData get _labs => const LabsData(
  results: [
    {'marker': 'hemoglobin', 'taken_on': '2026-10-02', 'value': 14.8},
    {'marker': 'hemoglobin', 'taken_on': '2026-04-11', 'value': 14.1},
  ],
  markers: [],
);

Map<String, MetricData> _none() => {
  for (final k in _keys) k: const MetricData(),
};

/// The last twelve nights repeat the twelve before: nothing has moved.
Map<String, MetricData> _steady() => {
  for (final k in _keys)
    k: () {
      final n = fixtureNights(k, 90);
      for (var i = 408; i < 420; i++) {
        n[i] = n[i - 12];
      }
      return fixtureFrom(n, 90);
    }(),
};

Future<void> show(
  WidgetTester t,
  Widget screen, {
  double scale = 1,
  double height = 1500,
}) async {
  t.view.physicalSize = Size(360 * 2, height * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final app = AppState.forTesting();
  addTearDown(app.dispose);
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
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

/// Weighed on the fixture day and most of the week before it.
final _weighIns = HsWeighIns(
  byDay: {
    for (final (back, kg) in const [
      (0, 72.4),
      (1, 72.9),
      (3, 72.6),
      (4, 73.1),
      (8, 73.0),
    ])
      dayLabelOf(kFixtureNow.subtract(Duration(days: back))): kg,
  },
);

/// The same, but nothing for twelve days.
final _oldWeighIns = HsWeighIns(
  byDay: {
    for (final (back, kg) in const [(12, 72.4), (14, 72.9), (15, 72.6)])
      dayLabelOf(kFixtureNow.subtract(Duration(days: back))): kg,
  },
);

/// A day with its night scored, as the page normally is.
const _day = HealthData(
  daysWithData: 30,
  today: {
    'sleep': {'duration_min': 436},
    'daily': {'resting_hr': 54},
    'hrv': {'rmssd': 53, 'confidence': 1.0},
    'resp': 14.5,
  },
);

HealthScreen home(
  Map<String, MetricData> trends, {
  ExploreData? explore,
  HsWeighIns? weighIns,
}) => HealthScreen(
  data: _day,
  trends: trends,
  explore: explore ?? const ExploreData(counts: _counts),
  vitals: _vitals,
  labs: _labs,
  weighIns: weighIns ?? _weighIns,
  now: kFixtureNow,
);

Finder state(String k) => find.byKey(ValueKey('hs-row-state-$k'));

Finder ci(String s) => find.byWidgetPredicate(
  (w) => w is Text && (w.data ?? '').toLowerCase() == s.toLowerCase(),
);

void main() {
  setUpAll(loadFonts);

  test('the list holds stress and the daytime heart-rate range', () {
    // Counted off the list: 8 heart and rhythm (with the two added), 5 sleep,
    // 2 breathing (SpO2 only with an import), 5 movement, 2 body. Upstream's
    // Explore shows 20 of these, so the two additions are the difference.
    expect(const ExploreData(counts: {}).measureCount, 22);
    expect(const ExploreData(counts: {'spo2': 3}).measureCount, 23);
  });

  for (final scale in [1.0, 1.3]) {
    final sfx = scale == 1 ? '' : '_x13';

    testWidgets('health_one_moved$sfx', (t) async {
      await atFixtureDay(() async {
        await show(t, home(fixtureAll(90)), scale: scale);
        expect(find.text('2 OF 5 HAVE MOVED'), findsOneWidget);
        expect(find.textContaining('No sleep'), findsNothing);
        expect(find.text('Below'), findsOneWidget);
        expect(find.text('Above'), findsOneWidget);
        expect(find.text('All 22 measures'), findsOneWidget);
        // The heading, and the button on the weigh-in card.
        expect(ci('Log'), findsNWidgets(2));
        expect(ci('Look closer'), findsOneWidget);
        // The old sub-tab bar is gone.
        expect(find.byType(SubTabs), findsNothing);
        final edge = t.getRect(state('hrv')).right;
        for (final k in _keys) {
          expect(t.getRect(state(k)).right, closeTo(edge, .01), reason: k);
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/health_one_moved$sfx.png'),
        );
      });
    });

    testWidgets('health_one_gap$sfx', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          HealthScreen(
            data: const HealthData(daysWithData: 30),
            trends: fixtureAll(90),
            explore: const ExploreData(counts: _counts),
          ),
          scale: scale,
        );
        // About last night, so it cannot contradict a week's sleep below it.
        expect(find.text('No sleep for last night'), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/health_one_gap$sfx.png'),
        );
      });
    });

    testWidgets('health_one_steady$sfx', (t) async {
      await atFixtureDay(() async {
        await show(t, home(_steady(), weighIns: _oldWeighIns), scale: scale);
        expect(find.text('0 OF 5 HAVE MOVED'), findsOneWidget);
        expect(find.text('In usual'), findsNWidgets(5));
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/health_one_steady$sfx.png'),
        );
      });
    });

    testWidgets('health_one_young$sfx', (t) async {
      await atFixtureDay(() async {
        await show(t, home(fixtureAll(5)), scale: scale);
        expect(find.text('BUILDING YOUR USUAL'), findsOneWidget);
        expect(find.text('Building'), findsNWidgets(5));
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/health_one_young$sfx.png'),
        );
      });
    });

    testWidgets('health_one_none$sfx', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          home(
            _none(),
            explore: const ExploreData(),
            weighIns: const HsWeighIns(profileKg: 71.5),
          ),
          scale: scale,
        );
        expect(find.text('No nights yet'), findsNWidgets(5));
        for (final k in _keys) {
          expect(state(k), findsOneWidget, reason: k);
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/health_one_none$sfx.png'),
        );
      });
    });

    testWidgets('health_measures$sfx', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          HealthScreen(
            data: const HealthData(daysWithData: 30),
            explore: const ExploreData(counts: _counts),
            vitals: _vitals,
            page: HsHealthPage.measures,
            pushed: true,
          ),
          scale: scale,
          height: 3400,
        );
        // The two measures that were not in the catalogue.
        expect(find.text('Stress'), findsOneWidget);
        expect(find.text('Heart rate range'), findsOneWidget);
        expect(find.textContaining('162'), findsOneWidget);
        // The name is whole: wraps, never clipped, and inside the screen.
        final name = t.widget<Text>(find.text('Heart rate range'));
        expect(name.maxLines, isNull);
        expect(name.overflow, isNull);
        expect(t.getRect(find.text('Heart rate range')).right, lessThan(360));
        expect(t.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/health_measures$sfx.png'),
        );
      });
    });

    testWidgets('health_measures_none$sfx', (t) async {
      await atFixtureDay(() async {
        await show(
          t,
          const HealthScreen(
            data: HealthData(),
            explore: ExploreData(),
            vitals: VitalsData(),
            page: HsHealthPage.measures,
            pushed: true,
          ),
          scale: scale,
          height: 2400,
        );
        // No readings for the day: said in its own words, not as a measure.
        expect(find.text('No heart-rate range for this day.'), findsOneWidget);
        expect(find.textContaining('Heart rate range'), findsNothing);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/health_measures_none$sfx.png'),
        );
      });
    });

    testWidgets('health_lab_results$sfx', (t) async {
      await show(
        t,
        HealthScreen(
          data: const HealthData(),
          labs: _labs,
          page: HsHealthPage.labs,
          pushed: true,
        ),
        scale: scale,
      );
      expect(ci('Add a result'), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/health_lab_results$sfx.png'),
      );
    });

    testWidgets('health_lab_results_none$sfx', (t) async {
      await show(
        t,
        const HealthScreen(
          data: HealthData(),
          labs: LabsData(),
          page: HsHealthPage.labs,
          pushed: true,
        ),
        scale: scale,
      );
      expect(find.text('No lab results'), findsOneWidget);
      expect(ci('Add a result'), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/health_lab_results_none$sfx.png'),
      );
    });
  }

  group('every entry point of the old sub-tabs still arrives', () {
    testWidgets('Lab results door opens the labs page', (t) async {
      await atFixtureDay(() async {
        await show(t, home(fixtureAll(90)));
        await t.tap(find.byKey(kHsDoorLabs));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(ci('Add a result'), findsOneWidget);
        expect(ci('Lab results'), findsWidgets);
      });
    });

    testWidgets('All measures door opens the list, titled from its length', (
      t,
    ) async {
      await atFixtureDay(() async {
        await show(t, home(fixtureAll(90)));
        await t.tap(find.byKey(kHsDoorMeasures));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(ci('All 22 measures'), findsOneWidget);
        expect(find.text('Stress'), findsOneWidget);
        expect(find.text('Heart rate range'), findsOneWidget);
      });
    });

    testWidgets('Advanced charts door opens Advanced charts', (t) async {
      await atFixtureDay(() async {
        await show(t, home(fixtureAll(90)));
        await t.tap(find.byKey(kHsDoorAdvanced));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.byType(AdvancedScreen), findsOneWidget);
      });
    });

    testWidgets('Today’s log door opens the wellness screen unchanged', (
      t,
    ) async {
      await atFixtureDay(() async {
        await show(t, home(fixtureAll(90)));
        await t.tap(find.byKey(kHsDoorLog));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        final w = t.widget<WellnessScreen>(find.byType(WellnessScreen));
        expect(w.initialTab, 0);
      });
    });

    testWidgets('a trend row opens its trend page', (t) async {
      await atFixtureDay(() async {
        await show(t, home(fixtureAll(90)));
        await t.tap(find.text('RESTING HR'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(
          t.widget<HsTrendPage>(find.byType(HsTrendPage)).metricKey,
          'resting_hr',
        );
      });
    });

    for (final (tab, what) in [
      (0, 'home'),
      (2, 'home'),
      (1, 'measures'),
      (3, 'measures'),
      (4, 'labs'),
    ]) {
      testWidgets('HealthScreen(tab: $tab) lands on $what', (t) async {
        await atFixtureDay(() async {
          await show(
            t,
            HealthScreen(
              data: const HealthData(daysWithData: 30),
              trends: fixtureAll(90),
              explore: const ExploreData(counts: _counts),
              vitals: _vitals,
              labs: _labs,
              tab: tab,
            ),
            height: 3400,
          );
          expect(
            find.text('2 OF 5 HAVE MOVED'),
            what == 'home' ? findsOneWidget : findsNothing,
          );
          expect(
            find.text('Heart rate range'),
            what == 'measures' ? findsOneWidget : findsNothing,
          );
          expect(
            ci('Add a result'),
            what == 'labs' ? findsOneWidget : findsNothing,
          );
        });
      });
    }
  });
}
