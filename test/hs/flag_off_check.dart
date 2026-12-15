// Run WITHOUT --dart-define=HS_CLOUD_FEATURES: this is what ships. No _test
// suffix, so the shards (which turn the flag on) do not pick it up.
import 'package:flutter/material.dart';
import 'sleep_check.dart' as sleep_check;
import 'today_check.dart' as today_check;
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/app.dart';
import 'package:openstrap_edge/coach/coach_chatgpt.dart';
import 'package:openstrap_edge/coach/coach_config.dart';
import 'package:openstrap_edge/data/day_label.dart' show todayLabel;
import 'package:openstrap_edge/data/off_lookup.dart';
import 'package:openstrap_edge/hs/today_hero.dart';
import 'package:openstrap_edge/hs/trend_chart.dart' show HsTrendChart;
import 'package:openstrap_edge/hs/trend_page.dart' show HsTrendPage, hsMetricScreen;
import 'package:openstrap_edge/ui2/screens/metric_detail.dart'
    show MetricData, MetricDetail;
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/hs/today_week.dart' show hsTileWeekOf;
import 'package:openstrap_edge/ui2/screens/home_screen.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/live.dart';
import 'package:openstrap_edge/hs/activities.dart';
import 'package:openstrap_edge/hs/activity_screen.dart';
import 'package:openstrap_edge/hs/recap_screen.dart';
import 'package:openstrap_edge/hs/settings_one.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/guides/guide_copy.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:provider/provider.dart';
import 'package:openstrap_edge/hs/locales.dart';
import 'package:openstrap_edge/hs_flags.dart';
import 'package:openstrap_edge/integrations/openrouter.dart';
import 'package:openstrap_edge/l10n/date_text.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:openstrap_edge/hs/sleep_model.dart';
import 'package:openstrap_edge/hs/sleep_one.dart';
import 'package:openstrap_edge/ui2/screens/sleep_detail.dart' show SleepData;

import 'hs_fakes.dart';

class _NoRows implements HsSessionSource {
  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) async => const [];
}

class _Nights extends HsSleepModel {
  _Nights()
      : super(
            days: FakeDays(const []),
            hrNight: (_) async => null,
            now: DateTime.now) {
    nights = const [
      HsNight('2026-11-21', coveragePct: 95, midMin: 170),
      HsNight('2026-11-22', coveragePct: 91, midMin: 232),
      HsNight('2026-11-23', coveragePct: 90, midMin: 190),
      HsNight('2026-11-24', coveragePct: 87, midMin: 178),
    ];
  }
  @override
  Future<void> load() async {}
}

void main() {
  today_check.main();
  sleep_check.main();
  test('texts that send people to Settings name pages that are there', () {
    final l = lookupAppLocalizations(const Locale('en'));
    final alarm = GuideCopy.alarmFooter0Body.of(l);
    expect(alarm, contains(kHsSettingsPageTitles[HsSettingsPage.alerts]!));
    expect(alarm, isNot(contains(l.settingsGroupTheBand)));
    expect(
      kHsDataPlace,
      'Settings, ${kHsSettingsPageTitles[HsSettingsPage.data]}, '
      '${l.settingsExportBackupImportRowTitle}',
    );
  });

  test('Supreme ink stays legible on its darkest surface', () {
    const p = P(false, supreme: true);
    for (final ink in [p.ink, p.ink2, p.ink3, p.on(C.health)]) {
      expect(P.contrast(ink, p.card2), greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('every pushed screen gets Supreme, the live screen too', (t) async {
    late BuildContext pushed;
    final theme = buildTheme(Brightness.light);
    await t.pumpWidget(MaterialApp(
        theme: theme,
        home: Builder(builder: (c) {
          pushed = c;
          return const Surface(child: Text('card'));
        })));
    expect(P.of(pushed).bg, const Color(0xFFF6F6F2));
    expect(theme.colorScheme.primary, const Color(0xFF7C5CE6));
    final box = t.widget<Container>(find.descendant(
        of: find.byType(Surface), matching: find.byType(Container)));
    expect((box.decoration! as BoxDecoration).borderRadius,
        const BorderRadius.all(Radius.circular(20)));

    await t.pumpWidget(MaterialApp(
        theme: theme, home: liveFor(activityByName('running')!)));
    await t.pump();
    final live = t.element(find.byType(LiveShell));
    expect(P.of(live).bg, const Color(0xFFF6F6F2), reason: 'live is Supreme');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Activity opens the week recap', (t) async {
    t.view.physicalSize = const Size(412, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    final model = HsActivities(host: null, strap: _NoRows());
    addTearDown(model.dispose);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: HsActivityScreen(model: model),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('WEEK RECAP'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(HsRecapScreen), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a bare today still carries Progress and Health Age', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: HomeScreen(data: HomeData(dayId: todayLabel()), hour: 9),
      ),
    ));
    await t.pump();
    expect(find.byType(HsTodayProgressHost), findsOneWidget);
    expect(find.byType(HsTodayHero), findsOneWidget);
  });

  testWidgets('Today says each thing once', (t) async {
    t.view.physicalSize = const Size(412, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Metric m(num v) => Metric(value: v, confidence: .8, tier: MetricTier.high);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: HomeScreen(
          data: HomeData(
            dayId: todayLabel(),
            readiness: m(74),
            sleepMin: m(438),
            sleepNeedMin: m(480),
            calories: m(640),
          ),
          hour: 9,
          progressSeries: HsProgressSeries(
            recovery: List<double?>.filled(40, 70),
            rhr: List<double?>.filled(40, 55),
            rhrBand: const UsualRange(50, 60),
          ),
        ),
      ),
    ));
    await t.pump();
    // Recovery, sleep, HRV, resting HR and strain are the usual grid's tiles;
    // the rings are gone on today and the hero does not repeat them.
    expect(find.byKey(const ValueKey('hs-hero-dot-0')), findsNothing);
    expect(find.text('Active energy'), findsNothing);
    expect(find.text('Looking for something?'), findsNothing);
    // Resting heart rate is a daily reading: a dash, not a paragraph.
    expect(find.text('RESTING HR'), findsOneWidget);
    expect(find.text('Heart rate'), findsNothing);
    expect(find.text('—'), findsWidgets);
    expect(find.text('No resting heart rate'), findsNothing);
    // The plan left Today: its rows live on the Sleep tab and the Strain page.
    expect(find.text("Today's plan"), findsNothing);
    expect(find.text('Your day, hour by hour'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Today\'s four tiles each open the trend page on their own measure', (t) async {
    t.view.physicalSize = const Size(412, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day, 12);
    Future<MetricData> load(String key) async => MetricData(
      series: [
        for (var k = 39; k >= 0; k--)
          (
            t: day.subtract(Duration(days: k)).millisecondsSinceEpoch ~/ 1000,
            v: 55.0 + k % 6,
          ),
      ],
      daysAvailable: 40,
    );
    // A pushed route reads the theme controller, as in the app.
    await t.pumpWidget(ChangeNotifierProvider<ThemeController>.value(
      value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
      child: MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: HomeScreen(
          data: HomeData(dayId: todayLabel()),
          hour: 9,
          trendLoader: load,
          progressSeries: HsProgressSeries(
            recovery: List<double?>.filled(40, 70),
            rhr: List<double?>.filled(40, 55),
            hrv: List<double?>.filled(40, 58),
            rhrBand: const UsualRange(50, 60),
          ),
        ),
      ),
    )));
    await t.pump();
    for (final e in {
      'HRV': 'hrv',
      'RESTING HR': 'resting_hr',
      'RECOVERY': 'readiness',
      'SLEEP': 'sleep',
    }.entries) {
      await t.ensureVisible(find.text(e.key).first);
      await t.pump();
      await t.tap(find.text(e.key).first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(HsTrendPage), findsOneWidget, reason: e.key);
      expect(t.widget<HsTrendPage>(find.byType(HsTrendPage)).metricKey, e.value,
          reason: e.key);
      expect(find.byType(HsTrendChart), findsOneWidget, reason: e.key);
      Navigator.of(t.element(find.byType(HsTrendPage))).pop();
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(HsTrendPage), findsNothing, reason: e.key);
    }
    await t.pumpWidget(const SizedBox());
  });

  test('Health rows open the trend page for the five, the detail for the rest', () {
    for (final k in ['hrv', 'resting_hr', 'sleep', 'readiness', 'resp_rate']) {
      expect(hsMetricScreen(k), isA<HsTrendPage>(), reason: k);
      expect((hsMetricScreen(k) as HsTrendPage).metricKey, k);
    }
    for (final k in ['steps', 'stress', 'efficiency', 'skin_temp']) {
      expect(hsMetricScreen(k), isA<MetricDetail>(), reason: k);
    }
  });

  // [nights] is one value per calendar night, oldest first, ending today; null
  // is a night not recorded. The stored baseline sits well above them all.
  Future<void> detail(WidgetTester t, String key, List<double?> nights) async {
    t.view.physicalSize = const Size(412, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day, 12);
    final data = MetricData(
      series: [
        for (var i = 0; i < nights.length; i++)
          if (nights[i] != null)
            (
              t:
                  day
                      .subtract(Duration(days: nights.length - 1 - i))
                      .millisecondsSinceEpoch ~/
                  1000,
              v: nights[i]!,
            ),
      ],
      daysAvailable: nights.length,
      baselines: {
        key == 'resp_rate' ? 'resp' : key: {
          'baseline': nights.first! + 20,
          'spread': 4.0,
          'n_valid': 30,
        },
      },
    );
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(body: MetricDetail(key, data: data)),
    ));
    await t.pumpAndSettle();
  }

  List<double?> flat(int n, double? v) => List<double?>.filled(n, v);

  for (final (key, v) in [
    ('hrv', 60.0),
    ('resting_hr', 55.0),
    ('sleep', 450.0),
    ('resp_rate', 14.0),
    ('readiness', 20.0),
  ]) {
    testWidgets('All the detail judges $key by the tiles\' usual', (t) async {
      await detail(t, key, flat(40, v));
      expect(find.text('Last night: in usual'), findsOneWidget);
      expect(find.textContaining('below usual'), findsNothing);
    });
  }

  for (final (v, words) in [(45.0, 'below usual'), (75.0, 'above usual')]) {
    testWidgets('All the detail says last night was $words', (t) async {
      await detail(t, 'hrv', [...flat(39, 60), v]);
      expect(find.text('Last night: $words'), findsOneWidget);
    });
  }

  testWidgets('one odd night is named as the night, not the week', (t) async {
    final nights = <double?>[
      for (var i = 0; i < 39; i++) i.isEven ? 55.0 : 65.0,
      45.0,
    ];
    expect(hsTileWeekOf('hrv', nights).line, 'Week: in usual');
    await detail(t, 'hrv', nights);
    expect(find.text('Last night: below usual'), findsOneWidget);
  });

  testWidgets('an older reading is dated, not called last night', (t) async {
    await detail(t, 'hrv', [...flat(38, 60), null, null]);
    await t.tap(find.text('30 days'));
    await t.pumpAndSettle();
    expect(find.text('2 days ago: in usual'), findsOneWidget);
    expect(find.textContaining('Last night:'), findsNothing);
  });

  testWidgets('after a gap it says what the tile says, with no verdict', (
    t,
  ) async {
    final nights = [...flat(35, 60), ...flat(5, null)];
    expect(hsTileWeekOf('hrv', nights).line, 'Week: not enough nights');
    await detail(t, 'hrv', nights);
    await t.tap(find.text('30 days'));
    await t.pumpAndSettle();
    expect(find.text('Week: not enough nights'), findsOneWidget);
    expect(find.textContaining('in usual'), findsNothing);
    expect(find.textContaining('Normal for you'), findsNothing);
  });

  testWidgets('All the detail gives no verdict under 21 nights', (t) async {
    await detail(t, 'hrv', flat(18, 60));
    expect(find.textContaining('usual'), findsNothing);
  });

  testWidgets('no series to read: the rings and the heart-rate tile stay', (t) async {
    t.view.physicalSize = const Size(412, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Metric m(num v) => Metric(value: v, confidence: .8, tier: MetricTier.high);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: HomeScreen(
          data: HomeData(
            dayId: todayLabel(),
            readiness: m(74),
            sleepMin: m(438),
            rhr: m(52),
          ),
          hour: 9,
        ),
      ),
    ));
    await t.pump();
    await t.pump();
    expect(find.byType(RingTrio), findsOneWidget);
    expect(find.text('Heart rate'), findsOneWidget);
    expect(find.text('RESTING HR'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('with nothing for the grid to read, the glance stands in', (t) async {
    t.view.physicalSize = const Size(412, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: HomeScreen(
          data: HomeData(
            dayId: todayLabel(),
            readiness: const Metric(
                value: 74, confidence: .8, tier: MetricTier.high),
          ),
          hour: 9,
        ),
      ),
    ));
    await t.pump();
    // The usual grid has nothing to read here, so the glance stands in for it
    // once that read settles.
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('At a glance'), findsOneWidget);
    // (The old "plan with no rows draws no heading" check is dropped: the plan
    // is not on this look at all, so that assertion could no longer fail.)
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the night midpoints are one tap in, under More about this night', (t) async {
    t.view.physicalSize = const Size(412, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    HsSleepModel.instance.value = _Nights();
    addTearDown(() => HsSleepModel.instance.value = null);
    // The page opened by the door reads its night from a repository.
    final app = AppState.forTesting()
      ..repo = sleep_check.SleepFakeRepo(night: (d) => {'duration_min': 400});
    addTearDown(app.dispose);
    await t.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<ThemeController>.value(
            value: ThemeController.seed(AppThemeChoice.light, Brightness.light)),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: HsSleepPage(
            embedded: true,
            data: SleepData(
                day: '2026-11-24',
                latestDay: '2026-11-24',
                night: const {'duration_min': 400}),
          ),
        ),
      ),
    ));
    await t.pump();
    expect(find.textContaining('Earliest'), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('hs-sleep-door-more')));
    await t.tap(find.byKey(const ValueKey('hs-sleep-door-more')));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('Earliest'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  test('cut features are shut in the shipped configuration', () {
    expect(kHsCloudFeatures, isFalse);
    expect(screenForRoute('/ai/morning'), isNull);
    expect(screenForRoute('/ai/evening'), isNull);
    expect(offLookupAllowed, isFalse);
    expect(CoachConfig.defaultBaseUrl, isEmpty);
    expect(kChatGptIssuer, isEmpty);
    expect(kChatGptApiBase, isEmpty);
    expect(kChatGptUsageUrl, isEmpty);
    expect(kOpenRouterBaseUrl, isEmpty);
    expect(kDiscordUrl, isEmpty);
    expect(kOffSite, isEmpty);
    // One theme (light): a stored "dark" choice still paints light.
    expect(ThemeController.seed(AppThemeChoice.dark, Brightness.dark).isDark,
        isFalse);
  });

  // The suites run with the flag on, so the dark-only capitals are seen here.
  testWidgets('a screen title is uppercase, and read out as written', (t) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: const Scaffold(body: ScreenTitle('Sleep')),
    ));
    expect(find.text('SLEEP'), findsOneWidget);
    expect(find.bySemanticsLabel('Sleep'), findsOneWidget);
    semantics.dispose();
  });

  test('English keeps the phone\'s country, so dates follow it', () {
    Locale pick(List<Locale> device) =>
        hsResolveLocale(device, hsSupportedLocales);
    expect(pick(const [Locale('en', 'NZ')]), const Locale('en', 'NZ'));
    expect(pick(const [Locale('en', 'GB')]), const Locale('en', 'GB'));
    expect(pick(const [Locale('en', 'US')]), const Locale('en', 'US'));
    // A country we do not list, or none, reads as New Zealand.
    expect(pick(const [Locale('en', 'KE')]), const Locale('en', 'NZ'));
    expect(pick(const [Locale('en')]), const Locale('en', 'NZ'));
    expect(pick(const [Locale('de', 'AT')]), const Locale('de'));
    expect(pick(const [Locale('ja', 'JP')]), const Locale('en', 'NZ'));
    // Choosing English in the app keeps the phone's English country.
    expect(
        hsOverrideLocale(const Locale('en'),
            const [Locale('de', 'DE'), Locale('en', 'GB')]),
        const Locale('en', 'GB'));
    expect(hsOverrideLocale(const Locale('en'), const [Locale('de', 'DE')]),
        const Locale('en'));
    expect(hsOverrideLocale(const Locale('de'), const [Locale('de', 'AT')]),
        const Locale('de'));
    expect(hsOverrideLocale(null, const [Locale('en', 'GB')]), isNull);
  });

  test('app text dates follow the country', () {
    final d = DateTime(2026, 8, 27);
    expect(localizedDate(d, 'en_NZ'), '27 Aug 2026');
    expect(localizedDate(d, 'en_US'), 'Aug 27, 2026');
    // A country intl does not know falls back to the language.
    expect(localizedDate(d, 'de_XX'), localizedDate(d, 'de'));
  });
}
