// Weights open Gym Supreme; the interval timers keep the in-app recorder
// (card b_554fd6f2b408). Synthetic data only.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:openstrap_edge/app.dart' show AppMainShell;
import 'package:openstrap_edge/coach/coach_config.dart';
import 'package:openstrap_edge/coach/coach_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/launch.dart';
import 'package:openstrap_edge/hs/run_handoff.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/live.dart';
import 'package:openstrap_edge/ui2/activity/picker.dart';
import 'package:openstrap_edge/ui2/activity/setup.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/guides/guide_content.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

import '../support/guide_r2_scenes.dart' show r2OpenDb;
import '../support/kit_icon_finder.dart';
import '../support/live_guide_harness.dart';

class _Launcher implements HsLauncher {
  _Launcher(this.installed, {this.storeOpens = true});
  final Set<String> installed;
  final bool storeOpens;
  final List<String> opened = [], stores = [];
  @override
  Future<bool> openApp(String p) async {
    if (!installed.contains(p)) return false;
    opened.add(p);
    return true;
  }

  @override
  Future<bool> openStore(String p) async {
    stores.add(p);
    return storeOpens;
  }
}

class _Repo extends LocalRepository {
  _Repo([this.workouts = const []]);
  final List<Map<String, Object?>> workouts;
  final started = <String>[];
  @override
  Future<Map<String, dynamic>> getProfile() async => {'weight_kg': 70.0};
  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async => {
    'workouts': workouts,
  };
  @override
  Future<Map<String, dynamic>> startWorkout(
    String type, {
    String? title,
  }) async {
    started.add(type);
    return {'workout_id': 'w1', 'type': type};
  }
}

Widget _frame(Widget child) =>
    MaterialApp(theme: buildTheme(Brightness.light), home: child);

Widget _tab(AppState app) => MultiProvider(
  providers: [
    ChangeNotifierProvider<AppState>.value(value: app),
    ChangeNotifierProvider<LocaleController>.value(
      value: LocaleController.seed(null),
    ),
    ChangeNotifierProvider<UnitsController>(
      create: (_) => UnitsController.seed(UnitSystem.metric),
    ),
  ],
  child: _frame(const Scaffold(body: WorkoutScreen())),
);

/// Every catalogue activity tracked in sets, by stored key and shown name.
final Map<String, String> _gymTypes = {
  for (final a in allActivities)
    // Kettlebell is weights though the catalogue times it as an interval.
    if (a.track == Track.sets || a.typeKey == 'kettlebell') a.typeKey: a.name,
};

const _intervalTypes = ['crossfit', 'hiit', 'circuit_training'];

/// Replies with the tool call, then a plain answer.
class _StubClient extends http.BaseClient {
  _StubClient(this.replies);
  final List<Map<String, dynamic>> replies;
  int calls = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final reply = replies[calls < replies.length ? calls : replies.length - 1];
    calls++;
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(reply))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  @override
  void close() {}
}

Map<String, dynamic> _toolReply(String tool, String arguments) => {
  'choices': [
    {
      'message': {
        'role': 'assistant',
        'content': null,
        'tool_calls': [
          {
            'id': 'call_1',
            'type': 'function',
            'function': {'name': tool, 'arguments': arguments},
          },
        ],
      },
    },
  ],
};

const Map<String, dynamic> _finalReply = {
  'choices': [
    {
      'message': {'role': 'assistant', 'content': 'Nothing was written.'},
    },
  ],
};

Future<({_Repo repo, CoachEngine engine, List<ActionRequest> confirmed})>
_coach(String type) async {
  final repo = _Repo();
  final config = CoachConfig();
  await config.save(
    api: CoachApi.chatCompletions,
    baseUrl: 'https://example.test/v1',
    model: 'test-model',
  );
  addTearDown(config.dispose);
  final engine = CoachEngine(
    config: config,
    api: repo,
    client: _StubClient([
      _toolReply('start_workout', '{"type":"$type"}'),
      _finalReply,
    ]),
  );
  addTearDown(engine.dispose);
  final confirmed = <ActionRequest>[];
  await engine.send(
    'Do that thing.',
    onItem: (_) {},
    onStatus: (_) {},
    confirm: (request) async {
      confirmed.add(request);
      return true;
    },
  );
  return (repo: repo, engine: engine, confirmed: confirmed);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Launcher gym;
  late _Launcher run;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    gym = _Launcher({'app.gymsupreme'});
    run = _Launcher({'app.runsupreme'});
    hsGymLauncher = gym;
    hsRunLauncher = run;
  });
  tearDown(() {
    hsGymLauncher = const HsAndroidLauncher();
    hsRunLauncher = const HsAndroidLauncher();
  });

  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(390 * 3, 3000 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  Future<AppState> openTab(
    WidgetTester t, [
    List<Map<String, Object?>> workouts = const [],
  ]) async {
    tall(t);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    app.repo = _Repo(workouts);
    await t.pumpWidget(_tab(app));
    await t.pumpAndSettle();
    return app;
  }

  Finder row(String type) =>
      find.byWidgetPredicate((w) => w is ActivityRow && w.a.typeKey == type);
  Finder chip(String type) =>
      find.byWidgetPredicate((w) => w is PickerQuick && w.a.typeKey == type);

  group('which types hand off', () {
    test('the catalogue activities tracked in sets, plus Kettlebell', () {
      expect(_gymTypes.keys, isNotEmpty);
      expect(kHsGymHandoffTypes, equals(_gymTypes.keys.toSet()));
      expect([
        for (final a in allActivities)
          if (hsIsGymHandoff(a)) a.typeKey,
      ], unorderedEquals(_gymTypes.keys));
    });

    test('the interval timers stay in Health, runs stay with Run Supreme', () {
      for (final k in _intervalTypes) {
        final a = activityByName(k)!;
        expect(a.track, Track.interval, reason: k);
        expect(hsIsHandoff(a), isFalse, reason: k);
      }
      expect(hsIsGymHandoff(activityByName('running')!), isFalse);
      expect(activityByName('kettlebell')!.track, Track.interval);
      expect(hsIsGymHandoff(activityByName('kettlebell')!), isTrue);
      expect(hsIsRunHandoff(activityByName('weight_training')!), isFalse);
      expect(hsIsHandoff(activityByName('weight_training')!), isTrue);
      expect(hsIsHandoff(activityByName('running')!), isTrue);
    });
  });

  group('picker', () {
    Future<void> search(WidgetTester t, String q) async {
      tall(t);
      await t.pumpWidget(_frame(const ActivityPicker(weightKg: 70)));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), q);
      await t.pumpAndSettle();
    }

    for (final e in _gymTypes.entries) {
      testWidgets('${e.value} opens Gym Supreme, not the setup screen', (
        t,
      ) async {
        await search(t, e.value);
        await t.tap(row(e.key));
        await t.pumpAndSettle();
        expect(find.byType(ActivitySetup), findsNothing);
        expect(gym.opened, ['app.gymsupreme']);
        expect(run.opened, isEmpty);
      });
    }

    testWidgets('a weights row names Gym Supreme, never Run Supreme', (
      t,
    ) async {
      await search(t, 'Powerlifting');
      expect(
        find.descendant(
          of: row('powerlifting'),
          matching: find.text('Gym Supreme'),
        ),
        findsOneWidget,
      );
      expect(find.text('Run Supreme'), findsNothing);
    });

    for (final e in {
      'weight_training': 'Weight training',
      'trail_running': 'Trail running',
      'kettlebell': 'Kettlebell',
    }.entries) {
      testWidgets(
        '${e.value} at 1.3 and 360 wide: whole name, app name under it',
        (t) async {
          t.view.physicalSize = const Size(360 * 3, 3000 * 3);
          t.view.devicePixelRatio = 3;
          addTearDown(t.view.reset);
          await t.pumpWidget(
            MaterialApp(
              theme: buildTheme(Brightness.light),
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
              home: const ActivityPicker(weightKg: 70),
            ),
          );
          await t.pumpAndSettle();
          await t.enterText(find.byType(TextField), e.value);
          await t.pumpAndSettle();
          final name = find.descendant(
            of: row(e.key),
            matching: find.text(e.value),
          );
          expect(name, findsOneWidget);
          final para = t.renderObject<RenderParagraph>(name);
          expect(para.didExceedMaxLines, isFalse, reason: 'name cut off');
          final app = e.key == 'trail_running' ? 'Run Supreme' : 'Gym Supreme';
          final appText = find.descendant(
            of: row(e.key),
            matching: find.text(app),
          );
          expect(appText, findsOneWidget);
          expect(
            t.getTopLeft(appText).dy,
            greaterThan(t.getBottomLeft(name).dy - 1),
            reason: 'app name sits under the name',
          );
        },
      );
    }

    for (final k in _intervalTypes) {
      testWidgets('$k still opens the in-app setup screen', (t) async {
        await search(t, activityByName(k)!.name);
        await t.tap(row(k));
        await t.pumpAndSettle();
        expect(find.byType(ActivitySetup), findsOneWidget);
        expect(gym.opened, isEmpty);
        expect(run.opened, isEmpty);
      });
    }

    testWidgets('re-typing a session: weights are only picked', (t) async {
      tall(t);
      Activity? picked;
      await t.pumpWidget(_frame(ActivityPicker(onPick: (_, a) => picked = a)));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Powerlifting');
      await t.pumpAndSettle();
      await t.tap(row('powerlifting'));
      await t.pumpAndSettle();
      expect(picked?.typeKey, 'powerlifting');
      expect(gym.opened, isEmpty);
    });

    testWidgets('the weights chip has the arrow, says Gym Supreme, hands off', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      tall(t);
      await t.pumpWidget(_frame(const ActivityPicker(weightKg: 70)));
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: chip('weight_training'),
          matching: findGlyph(LucideIcons.arrowUpRight),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('^Weight training, opens Gym Supreme')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('^Running, opens Run Supreme')),
        findsOneWidget,
      );
      await t.tap(chip('weight_training'));
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsNothing);
      expect(gym.opened, ['app.gymsupreme']);
      expect(run.opened, isEmpty);
      semantics.dispose();
    });

    testWidgets('MOST DONE with weights in it: that chip hands off too', (
      t,
    ) async {
      tall(t);
      await t.pumpWidget(
        _frame(
          ActivityPicker(
            weightKg: 70,
            mostUsed: [
              activityByName('cycling')!,
              activityByName('powerlifting')!,
            ],
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('MOST DONE'), findsOneWidget);
      expect(t.widget<PickerQuick>(chip('powerlifting')).handoff, isTrue);
      await t.tap(chip('powerlifting'));
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsNothing);
      expect(gym.opened, ['app.gymsupreme']);
    });

    testWidgets('the start-workout guide never points at weights', (t) async {
      tall(t);
      await t.pumpWidget(_frame(const ActivityPicker(weightKg: 70)));
      await t.pumpAndSettle();
      final l = lookupAppLocalizations(const Locale('en'));
      final root = t.element(find.byType(ActivityPicker));
      final weights = t.renderObject(chip('weight_training'));
      final chips = const PickerChips().resolve(root, l);
      expect(chips, isNotEmpty);
      expect(chips.map((f) => f.renderObject), isNot(contains(weights)));
      await t.tap(find.text('Strength'));
      await t.pumpAndSettle();
      final rows = const PickerRows(3).resolve(root, l);
      final handoffRows = [
        for (final k in _gymTypes.keys) t.renderObject(row(k)),
      ];
      for (final r in rows) {
        expect(handoffRows, isNot(contains(r.renderObject)));
      }
    });
  });

  group('Activity tab', () {
    testWidgets('For you: the weight training tile opens Gym, not the live '
        'screen', (t) async {
      await openTab(t);
      await t.tap(find.byType(WorkoutQuickTile).at(1));
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsNothing);
      expect(find.byType(LiveStrength), findsNothing);
      expect(gym.opened, ['app.gymsupreme']);
      expect(run.opened, isEmpty);
    });

    testWidgets('For you: the run tile still opens Run Supreme', (t) async {
      await openTab(t);
      await t.tap(find.byType(WorkoutQuickTile).first);
      await t.pumpAndSettle();
      expect(run.opened, ['app.runsupreme']);
      expect(gym.opened, isEmpty);
    });

    for (final e in _gymTypes.entries) {
      testWidgets('Activities: the ${e.value} row opens Gym Supreme', (
        t,
      ) async {
        await openTab(t);
        await t.tap(find.text('Activities'));
        await t.pumpAndSettle();
        final r = row(e.key);
        await t.ensureVisible(r);
        await t.pumpAndSettle();
        await t.tap(r);
        await t.pumpAndSettle();
        expect(find.byType(ActivitySetup), findsNothing);
        expect(gym.opened, ['app.gymsupreme']);
      });
    }

    testWidgets('Activities: the QUICK START weights tile opens Gym Supreme', (
      t,
    ) async {
      await openTab(t);
      await t.tap(find.text('Activities'));
      await t.pumpAndSettle();
      expect(find.text('QUICK START'), findsOneWidget);
      final tile = find.byWidgetPredicate(
        (w) => w is WorkoutQuickTile && w.a.typeKey == 'weight_training',
      );
      expect(tile, findsOneWidget);
      await t.ensureVisible(tile);
      await t.pumpAndSettle();
      await t.tap(tile);
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsNothing);
      expect(gym.opened, ['app.gymsupreme']);
    });

    testWidgets('Activities: HIIT still opens setup', (t) async {
      await openTab(t);
      await t.tap(find.text('Activities'));
      await t.pumpAndSettle();
      final r = row('hiit');
      await t.ensureVisible(r);
      await t.pumpAndSettle();
      await t.tap(r);
      await t.pumpAndSettle();
      expect(find.byType(ActivitySetup), findsOneWidget);
      expect(gym.opened, isEmpty);
    });

    testWidgets('History: a past strength session still opens its summary', (
      t,
    ) async {
      final start = DateTime.now().subtract(const Duration(days: 1));
      await openTab(t, [
        {
          'id': 'w1',
          'type': 'weight_training',
          'start_ts': start.millisecondsSinceEpoch ~/ 1000,
          'duration_min': 48,
          'avg_hr': 121,
          'strain': 8.4,
        },
      ]);
      await t.tap(find.text('History'));
      await t.pumpAndSettle();
      await t.tap(find.text('Weight training').first);
      await t.pumpAndSettle();
      expect(find.byType(ActivitySummary), findsOneWidget);
      expect(gym.opened, isEmpty);
    });

    testWidgets('no Gym Supreme installed: its store page opens', (t) async {
      gym = _Launcher({});
      hsGymLauncher = gym;
      await openTab(t);
      await t.tap(find.byType(WorkoutQuickTile).at(1));
      await t.pumpAndSettle();
      expect(gym.opened, isEmpty);
      expect(gym.stores, ['app.gymsupreme']);
      expect(find.byType(ActivitySetup), findsNothing);
    });

    testWidgets('the dogfood build is tried first', (t) async {
      gym = _Launcher({'app.gymsupreme.dogfood', 'app.gymsupreme'});
      hsGymLauncher = gym;
      await openTab(t);
      await t.tap(find.byType(WorkoutQuickTile).at(1));
      await t.pumpAndSettle();
      expect(gym.opened, ['app.gymsupreme.dogfood']);
    });

    testWidgets('neither the app nor the store opens: it says so', (t) async {
      gym = _Launcher({}, storeOpens: false);
      hsGymLauncher = gym;
      await openTab(t);
      await t.tap(find.byType(WorkoutQuickTile).at(1));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Could not open Gym Supreme.'), findsOneWidget);
      expect(find.byType(ActivitySetup), findsNothing);
    });
  });

  group('coach', () {
    for (final type in [
      'weight_training',
      'powerlifting',
      'bodyweight',
      'calisthenics',
      'functional',
      'Weight training',
      ' Power-lifting ',
      'weights',
      'Lifting',
      'lift',
      'gym',
      'Gym workout',
      'strength',
      'strength training',
      'resistance training',
      'weightlifting',
      'body weight',
      'calisthenic',
      'functional training',
      'Kettlebell',
      'kettlebells',
      'leg day',
      'Dumbbell workout',
      'weight training session',
    ]) {
      test(
        'start_workout $type: nothing starts, the reply names Gym Supreme',
        () async {
          final r = await _coach(type);
          expect(r.confirmed, isEmpty, reason: 'not even asked');
          expect(r.repo.started, isEmpty);
          final tool = r.engine.debugHistory.singleWhere(
            (m) => m['role'] == 'tool',
          );
          expect('${tool['content']}', contains('Gym Supreme'));
          expect('${tool['content']}', startsWith('Nothing was started'));
        },
      );
    }

    test('a run still names Run Supreme, not Gym Supreme', () async {
      final r = await _coach('running');
      final tool = r.engine.debugHistory.singleWhere(
        (m) => m['role'] == 'tool',
      );
      expect('${tool['content']}', contains('Run Supreme'));
      expect('${tool['content']}', isNot(contains('Gym Supreme')));
    });

    for (final type in ['HIIT', 'CrossFit', 'circuit training']) {
      test('start_workout $type still starts after the confirmation', () async {
        final r = await _coach(type);
        expect(r.confirmed, hasLength(1));
        expect(r.repo.started, [type]);
      });
    }
  });

  group('a strength session already running when the app updates', () {
    setUpAll(() => r2OpenDb('gym_handoff.db'));
    tearDownAll(LocalDb.close);

    testWidgets('the shell bar resumes it on the strength screen and it can '
        'be finished', (t) async {
      tolerateKnownNextOverflows();
      final semantics = t.ensureSemantics();
      final app = await pumpLiveGuideApp(t, home: const AppMainShell());
      final state = app.state;
      // The row an older build left behind: live, ten minutes old.
      await t.runAsync(() async {
        await LocalDb.putSession({
          'id': 'w-gym-resume',
          'start_ts': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 600,
          'end_ts': null,
          'type': 'weight_training',
          'status': 'live',
          'source': 'manual',
          'created_at': DateTime.now().millisecondsSinceEpoch - 600000,
        });
        await state.debugReconcileOrphanedLiveWorkout();
      });
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      for (var i = 0; i < 3; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(state.activeWorkout?.type, 'weight_training');
      expect(state.activeWorkout?.workoutId, 'w-gym-resume');
      // The bar names the session and says it is running.
      final bar = find.text('Session running');
      expect(bar, findsOneWidget);
      expect(find.text('Weight training'), findsWidgets);
      await t.tap(bar);
      // The resume reads the lifter's history first: real async time.
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(LiveStrength), findsOneWidget);
      expect(find.bySemanticsLabel('Finish session'), findsOneWidget);
      expect(gym.opened, isEmpty, reason: 'a resume never leaves for Gym');
      await t.runAsync(() => state.stopWorkout());
      await t.pump(const Duration(milliseconds: 200));
      expect(state.activeWorkout, isNull);
      final live = await t.runAsync(() => LocalDb.liveSessions());
      expect(live, isEmpty, reason: 'finished, not left open');
      semantics.dispose();
    });
  });
}
