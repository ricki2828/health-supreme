// Run by the CI "goldens" job, WITHOUT the cloud flag: the Health Supreme
// Activity page (one page, no sub-tabs), the two pages it opens, and the
// checks that every old way in still has a home. All figures are made up.
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/activity_changed.dart';
import 'package:openstrap_edge/hs/activity_one.dart';
import 'package:openstrap_edge/hs/launch.dart';
import 'package:openstrap_edge/hs/run_handoff.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/ui2/activity/picker.dart';
import 'package:openstrap_edge/ui2/guides/guide_catalogue.dart';
import 'package:openstrap_edge/ui2/guides/help_screen.dart';
import 'package:openstrap_edge/ui2/screens/log_workout.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/bundled_fonts.dart';
import '../support/kit_icon_finder.dart';

class _Repo extends LocalRepository {
  _Repo(this.rows, {this.weight = 70.0});
  final List<Map<String, Object?>> rows;
  final double? weight;
  @override
  Future<Map<String, dynamic>> getProfile() async => {
    if (weight != null) 'weight_kg': weight,
  };
  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async => {
    'workouts': rows,
  };
}

class _Launcher implements HsLauncher {
  _Launcher(this.installed);
  final Set<String> installed;
  final List<String> opened = [];
  @override
  Future<bool> openApp(String p) async {
    if (!installed.contains(p)) return false;
    opened.add(p);
    return true;
  }

  @override
  Future<bool> openStore(String p) async => true;
}

/// Tuesday 24 Nov 2026, noon: the clock every test here runs on, so
/// "Yesterday" and the day letters (W T F S S M T) never follow the real date.
// A Tuesday well in the past: chart labels read the real clock, so a date near
// the real one would turn into "Today" on some days.
final DateTime _now = DateTime(2026, 11, 24, 12);

DateTime _at(int daysAgo, int hour) =>
    DateTime(_now.year, _now.month, _now.day - daysAgo, hour);

void pinnedTest(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) => withClock(Clock.fixed(_now), () => body(t)));

Map<String, Object?> _row(
  String id,
  String type,
  DateTime start,
  int minutes,
  double strain,
) => {
  'id': id,
  'type': type,
  'start_ts': start.millisecondsSinceEpoch ~/ 1000,
  'duration_min': minutes,
  'strain': strain,
};

/// Two sessions: 78 and 40 minutes, 1h 58 in all.
List<Map<String, Object?>> _two() => [
  _row('a', 'cycling', _at(1, 18), 78, 16.4),
  _row('b', 'walking', _at(3, 9), 40, 4.2),
];

/// Four: the page lists the newest three.
List<Map<String, Object?>> _four() => [
  ..._two(),
  _row('c', 'walking', _at(4, 7), 10, 1.5),
  _row('d', 'walking', _at(5, 7), 5, 0.8),
];

Finder _word(String s) => find.byWidgetPredicate(
  (w) => w is Text && (w.data ?? '').toLowerCase() == s.toLowerCase(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    hsImportProblem.value = null;
  });
  tearDown(() {
    hsImportProblem.value = null;
    hsRunLauncher = const HsAndroidLauncher();
    hsGymLauncher = const HsAndroidLauncher();
  });

  Future<void> mount(
    WidgetTester t,
    List<Map<String, Object?>> rows, {
    double scale = 1,
    double? weight = 70.0,
    Widget home = const Scaffold(body: WorkoutScreen()),
  }) async {
    t.view.physicalSize = const Size(360 * 2, 1500 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    app.repo = _Repo(rows, weight: weight);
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
  }

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';

    pinnedTest('home$suffix: one page, hero, buttons, doors', (t) async {
      await mount(t, _two(), scale: scale);
      // No sub-tab bar, and the three words it carried are gone.
      expect(find.byType(SubTabs), findsNothing);
      expect(_word('For you'), findsNothing);
      expect(_word('Activities'), findsNothing);
      expect(_word('History'), findsNothing);
      // Hero: the seven bars add up to the figure.
      expect(find.text('LOAD, LAST 7 DAYS'), findsOneWidget);
      expect(find.byKey(const ValueKey('hs-act-hero-total')), findsOneWidget);
      expect(find.text('1h 58'), findsOneWidget);
      // Pinned date: Tuesday, so the letters run W T F S S M T and yesterday
      // is Monday.
      expect(find.text('M'), findsOneWidget);
      expect(find.text('Yesterday, 1h 18'), findsOneWidget);
      final widths = {
        for (var i = 0; i < 7; i++)
          t
              .getSize(find.byKey(ValueKey('hs-act-bar-$i')))
              .width
              .toStringAsFixed(2),
      };
      expect(widths.length, 1, reason: 'all seven bars are one width');
      for (var i = 0; i < 7; i++) {
        expect(find.byKey(ValueKey('hs-act-bar-$i')), findsOneWidget);
      }
      expect(
        t.getSize(find.byKey(const ValueKey('hs-act-bar-5'))).height,
        HsLoadHero.barMax,
      );
      expect(
        t.getSize(find.byKey(const ValueKey('hs-act-bar-6'))).height,
        HsLoadHero.barMin,
      );
      // Buttons: the same height (no word wrapped), none cut, none overlapping.
      Finder pill(String k) => find.byKey(ValueKey('hs-act-$k'));
      Finder word(String k) =>
          find.descendant(of: pill(k), matching: find.byType(Text));
      for (final k in ['run', 'weights', 'other']) {
        expect(pill(k), findsOneWidget);
        expect(
          t.getSize(word(k)).width,
          lessThanOrEqualTo(t.getSize(pill(k)).width),
        );
        expect(t.getSize(word(k)).height, t.getSize(word('run')).height);
      }
      final run = t.getRect(pill('run')), w = t.getRect(pill('weights'));
      final other = t.getRect(pill('other'));
      expect(run.overlaps(w), isFalse);
      expect(w.overlaps(other), isFalse);
      expect(run.overlaps(other), isFalse);
      if (scale == 1) {
        expect(run.top, w.top);
        expect(w.top, other.top);
      }
      expect(
        find.textContaining('open Run Supreme and Gym Supreme'),
        findsOneWidget,
      );
      // Sessions and More.
      expect(_word('Sessions'), findsOneWidget);
      expect(_word('More'), findsOneWidget);
      expect(find.text('All sessions'), findsOneWidget);
      for (final k in ['load', 'steps', 'food', 'past']) {
        expect(find.byKey(ValueKey('hs-act-door-$k')), findsOneWidget);
      }
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/activity_one_home$suffix.png'),
      );
      await _end(t);
    });

    pinnedTest('home_empty$suffix: nothing yet', (t) async {
      await mount(t, const [], scale: scale);
      expect(find.text('0 min'), findsOneWidget);
      expect(find.byKey(const ValueKey('hs-act-no-sessions')), findsOneWidget);
      expect(find.text('All sessions'), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/activity_one_empty$suffix.png'),
      );
      await _end(t);
    });

    pinnedTest('sessions$suffix: all sessions page', (t) async {
      await mount(t, _four(), scale: scale);
      await _open(t, 'hs-act-door-sessions');
      expect(findGlyph(LucideIcons.trash2), findsNWidgets(4));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/activity_one_sessions$suffix.png'),
      );
      // The foot of the list: log a past session, and what calories are.
      final foot = find.text('Calorie figures are estimates');
      await t.scrollUntilVisible(
        foot,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await t.pump();
      expect(foot, findsOneWidget);
      expect(find.text('Log a past workout'), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/activity_one_sessions_foot$suffix.png'),
      );
      await _end(t);
    });

    pinnedTest('load$suffix: training load page', (t) async {
      await mount(t, _two(), scale: scale);
      await _open(t, 'hs-act-door-load');
      expect(find.text('No training load yet'), findsOneWidget);
      expect(find.text("Today's strain"), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/activity_one_load$suffix.png'),
      );
      await _end(t);
    });
  }

  pinnedTest('the newest three sessions, then All sessions', (t) async {
    final rows = _four();
    await mount(t, rows);
    for (final id in ['a', 'b', 'c']) {
      final r = rows.firstWhere((x) => x['id'] == id);
      expect(
        find.byKey(ValueKey('hs-act-session-${r['start_ts']}')),
        findsOneWidget,
      );
    }
    final fourth = rows.firstWhere((x) => x['id'] == 'd');
    expect(
      find.byKey(ValueKey('hs-act-session-${fourth['start_ts']}')),
      findsNothing,
    );
    // The hero counts all four: 78 + 40 + 10 + 5 minutes.
    expect(find.text('2h 13'), findsOneWidget);
    expect(find.textContaining('strain'), findsWidgets);
    await _end(t);
  });

  test('the seven bars add up to the headline', () {
    const days = [
      Duration(minutes: 0),
      Duration(minutes: 5),
      Duration(minutes: 10),
      Duration(minutes: 40),
      Duration(minutes: 0),
      Duration(minutes: 78),
      Duration(minutes: 0),
    ];
    expect(HsLoadHero.total(days), const Duration(minutes: 133));
    expect(hsLoadTime(HsLoadHero.total(days)), '2h 13');
    expect(hsLoadTime(const Duration(minutes: 36)), '36 min');
    expect(hsLoadTime(const Duration(minutes: 125)), '2h 05');
    expect(hsLoadSpoken(const Duration(minutes: 61)), '1 hour 1 minute');
  });

  pinnedTest('RUN opens Run Supreme, WEIGHTS opens Gym Supreme', (t) async {
    final run = _Launcher({kHsRunPackages.last});
    final gym = _Launcher({kHsGymPackages.last});
    hsRunLauncher = run;
    hsGymLauncher = gym;
    await mount(t, _two());
    await t.tap(find.byKey(const ValueKey('hs-act-run')));
    await t.pump();
    expect(run.opened, [kHsRunPackages.last]);
    expect(gym.opened, isEmpty);
    await t.tap(find.byKey(const ValueKey('hs-act-weights')));
    await t.pump();
    expect(gym.opened, [kHsGymPackages.last]);
    await _end(t);
  });

  pinnedTest('OTHER opens the picker with every activity', (t) async {
    await mount(t, _two());
    await t.tap(find.byKey(const ValueKey('hs-act-other')));
    await _settle(t);
    expect(find.byType(ActivityPicker), findsOneWidget);
    await _end(t);
  });

  pinnedTest('More: each door opens its page', (t) async {
    final doors = <String, Type>{
      'hs-act-door-steps': MetricDetail,
      'hs-act-door-food': NutritionScreen,
      'hs-act-door-past': LogWorkout,
    };
    for (final e in doors.entries) {
      await mount(t, _two());
      await _open(t, e.key);
      expect(find.byType(e.value), findsOneWidget, reason: e.key);
      await _end(t);
    }
  });

  pinnedTest('the weight card shows only without a weight', (t) async {
    await mount(t, _two(), weight: null);
    expect(find.text('Add weight in profile'), findsOneWidget);
    await _end(t);
    await mount(t, _two());
    expect(find.text('Add weight in profile'), findsNothing);
    await _end(t);
  });

  pinnedTest('Help does not offer the guides that lead to the old tabs', (
    t,
  ) async {
    await mount(t, const [], home: const HelpScreen());
    for (final id in [
      'heart-rate-zones',
      'delete-workout',
      'start-workout',
      'log-past-workout',
    ]) {
      expect(find.byKey(HelpScreen.guideRowKey(id)), findsNothing, reason: id);
    }
    // The others are still there.
    expect(
      find.byKey(HelpScreen.guideRowKey('alarm-schedule')),
      findsOneWidget,
    );
    await _end(t);
    // The Activity page's own Help has no guide of its own left, so it opens
    // the whole list instead of a page saying there are none.
    await mount(
      t,
      const [],
      home: const HelpScreen(topic: GuideTopic.activity),
    );
    expect(find.byKey(HelpScreen.emptyKey), findsNothing);
    expect(
      find.byKey(HelpScreen.guideRowKey('alarm-schedule')),
      findsOneWidget,
    );
    await _end(t);
  });

  pinnedTest('a failed or refused import is answered on the page', (t) async {
    await mount(t, _two());
    expect(find.text('Workout import needs you'), findsNothing);
    hsImportProblem.value = 'Health Connect did not grant workouts.';
    await t.pump();
    expect(find.text('Workout import needs you'), findsOneWidget);
    await t.tap(find.text('Open import'));
    await _settle(t);
    expect(find.text('Log a past workout'), findsOneWidget);
    await _end(t);
  });
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await t.pump(const Duration(milliseconds: 200));
  }
}

/// Tap a door on the page, then wait for the page it opens to load.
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
