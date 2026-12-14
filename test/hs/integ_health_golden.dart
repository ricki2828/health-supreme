// Run by the CI "goldens" job (Health Supreme build, the look that ships), on
// the combined branch: Health's lab ranges before and after the profile has
// loaded, the ECG and report rows, and each of Health's doors opening the page
// it names, once. Synthetic figures only. No golden files.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/app.dart' show screenForRoute;
import 'package:openstrap_edge/data/lab_catalogue.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/health_one.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/notify/tap_router.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/profile/alarm.dart' show AlarmScreen;
import 'package:openstrap_edge/ui2/profile/profile.dart' show ProfileHome;
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';
import 'health_one_pages_golden.dart' as pages;
import 'trend_fixtures.dart';

/// Every route pushed, so a test can see which page a tap asked for.
class _Seen extends NavigatorObserver {
  final routes = <Route<dynamic>>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previous) =>
      routes.add(route);
}

/// A repository whose profile arrives when the test says so.
class _GatedProfile extends pages.FakeRepo {
  _GatedProfile(this.profile)
    : super({
        'status': {'today_day': '2026-11-24', 'overnight_state': 'ready'},
      });
  final Future<Map<String, dynamic>> profile;
  @override
  Future<Map<String, dynamic>> getProfile() => profile;
}

Future<_Seen> _show(
  WidgetTester t,
  Widget screen, {
  LocalRepository? repo,
  void Function(AppState app)? prepare,
}) async {
  t.view.physicalSize = const Size(360 * 2, 3000 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final app = AppState.forTesting();
  addTearDown(app.dispose);
  if (repo != null) app.repo = repo;
  prepare?.call(app);
  final seen = _Seen();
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
        navigatorObservers: [seen],
        home: Scaffold(body: SafeArea(child: screen)),
      ),
    ),
  );
  await pages.settle(t);
  return seen;
}

/// The page a pushed route would build, without mounting it (a page would read
/// the database). The route wraps it in a theme listener whose builder holds it.
Widget _built(WidgetTester t, Route<dynamic> route) {
  final ctx = t.element(find.byType(HealthScreen).first);
  final wrapper = (route as MaterialPageRoute<dynamic>).builder(ctx);
  // ignore: avoid_dynamic_calls
  return (wrapper as dynamic).builder(ctx) as Widget;
}

/// Taps [f], checks ONE page was pushed, and hands back its route and page.
/// The route is taken away again before it is ever built.
Future<(Route<dynamic>, Widget)> _open(
  WidgetTester t,
  _Seen seen,
  Finder f,
) async {
  final before = seen.routes.length;
  await t.tap(f);
  expect(seen.routes.length, before + 1, reason: 'the tap on $f pushed once');
  final route = seen.routes.last;
  final page = _built(t, route);
  t.state<NavigatorState>(find.byType(Navigator)).removeRoute(route);
  await t.pump();
  return (route, page);
}

LabsData _labs() => LabsData(
  results: [
    // 11.0 g/dL is under the female interval and well under the male one.
    {
      'marker': 'hemoglobin',
      'value': 11.0,
      'unit': '',
      'taken_on': '2026-11-20',
    },
    // One interval for everyone: judged as soon as the page is up.
    {
      'marker': 'transferrin_saturation',
      'value': 35.0,
      'unit': '',
      'taken_on': '2026-11-20',
    },
  ],
  markers: kLabMarkers,
);

/// The colour of each result's dot, top to bottom.
List<Color?> _dots(WidgetTester t) => [
  for (final c in t.widgetList<Container>(find.byType(Container)))
    if (c.decoration is BoxDecoration &&
        (c.decoration! as BoxDecoration).shape == BoxShape.circle &&
        c.constraints?.maxWidth == 7)
      (c.decoration! as BoxDecoration).color,
];

void main() {
  setUpAll(loadFonts);

  group('lab ranges wait for the profile', () {
    testWidgets('grey and no interval for a sex-split marker until it loads', (
      t,
    ) async {
      await atFixtureDay(() async {
        final gate = Completer<Map<String, dynamic>>();
        await _show(
          t,
          HealthScreen(page: HsHealthPage.labs, pushed: true, labs: _labs()),
          repo: _GatedProfile(gate.future),
        );
        final grey = P.of(t.element(find.byType(HealthScreen))).ink3;
        // Haemoglobin's interval depends on sex, which is not known yet: no
        // interval, no verdict. The other marker has one interval, so it is
        // judged at once (its dot is not grey).
        expect(find.textContaining('No reference interval'), findsOneWidget);
        expect(find.textContaining('Typical'), findsOneWidget);
        expect(_dots(t).where((c) => c == grey), hasLength(1));
        // The profile arrives, with a sex: the interval and the verdict follow.
        gate.complete({'sex': 'f'});
        await pages.settle(t);
        expect(find.textContaining('No reference interval'), findsNothing);
        expect(find.textContaining('Typical'), findsNWidgets(2));
        expect(_dots(t).where((c) => c == grey), isEmpty);
      });
    });

    testWidgets('a profile with no sex never makes one up', (t) async {
      await atFixtureDay(() async {
        await _show(
          t,
          HealthScreen(page: HsHealthPage.labs, pushed: true, labs: _labs()),
          repo: _GatedProfile(Future.value(const <String, dynamic>{})),
        );
        expect(find.textContaining('No reference interval'), findsOneWidget);
        expect(find.textContaining('Typical'), findsOneWidget);
      });
    });
  });

  group('the rows on the Health page', () {
    Widget health() => HealthScreen(
      data: const HealthData(daysWithData: 30),
      trends: fixtureAll(90),
    );

    testWidgets('the ECG row opens the Heart Screener, once', (t) async {
      await atFixtureDay(() async {
        final seen = await _show(
          t,
          health(),
          prepare: (app) => app.pairedIsMaverick = true,
        );
        expect(find.byType(EcgEntryCard), findsOneWidget);
        final before = seen.routes.length;
        await t.tap(find.byType(EcgEntryCard));
        expect(seen.routes.length, before + 1);
        expect(seen.routes.last.settings.name, 'EcgHomeScreen');
        // Ends here: the pushed page reads the database and is never built.
        await t.pumpWidget(const SizedBox());
      });
    });

    testWidgets('no ECG row without a WHOOP MG', (t) async {
      await atFixtureDay(() async {
        await _show(t, health());
        expect(find.byType(EcgEntryCard), findsNothing);
      });
    });

    testWidgets('the report row shares a file and opens no page', (t) async {
      await atFixtureDay(() async {
        final seen = await _show(t, health());
        final before = seen.routes.length;
        await t.tap(find.byKey(kHsDoorReport));
        // The database answers in real time: look until it has, up to 5 s.
        for (var i = 0; i < 50 && !t.any(find.byType(SnackBar)); i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await t.pump();
        }
        // Not a page: no route. The path ends in the snack bar _shareReport
        // shows on any failure (no database or share sheet here).
        expect(seen.routes.length, before);
        expect(find.byType(SnackBar), findsOneWidget);
      });
    });
  });

  group('each door of the Health page opens the page it names, once', () {
    testWidgets('Today’s log, Lab results, All measures, Advanced charts', (
      t,
    ) async {
      await atFixtureDay(() async {
        final seen = await _show(
          t,
          HealthScreen(
            data: const HealthData(daysWithData: 30),
            labs: const LabsData(),
            trends: fixtureAll(90),
          ),
        );
        final log = await _open(t, seen, find.byKey(kHsDoorLog));
        expect(log.$1.settings.name, 'WellnessScreen');
        expect((log.$2 as WellnessScreen).initialTab, 0);

        final labs = await _open(t, seen, find.byKey(kHsDoorLabs));
        expect(labs.$1.settings.name, 'HealthScreen');
        final labsPage = labs.$2 as HealthScreen;
        expect((labsPage.page, labsPage.pushed), (HsHealthPage.labs, true));

        final measures = await _open(t, seen, find.byKey(kHsDoorMeasures));
        expect(measures.$1.settings.name, 'HealthScreen');
        final measuresPage = measures.$2 as HealthScreen;
        expect(
          (measuresPage.page, measuresPage.pushed),
          (HsHealthPage.measures, true),
        );

        final advanced = await _open(t, seen, find.byKey(kHsDoorAdvanced));
        expect(advanced.$1.settings.name, 'AdvancedScreen');
        await t.pumpWidget(const SizedBox());
      });
    });
  });
  group('notification deep links land on the page that does the job', () {
    test('the dose reminder opens Today\u2019s log on its medication tab', () {
      final page = screenForRoute(kRouteMeds);
      expect(page, isA<WellnessScreen>());
      expect((page! as WellnessScreen).initialTab, WellnessScreen.medsTab);
    });

    test('the alarm notification opens the alarm schedule', () {
      expect(screenForRoute(kRouteAlarm), isA<AlarmScreen>());
    });

    test('the profile link opens Profile; the recap link its page', () {
      expect(screenForRoute(kRouteProfile), isA<ProfileHome>());
      expect(screenForRoute(kRouteRecap), isA<WhatChangedScreen>());
    });
  });
}
