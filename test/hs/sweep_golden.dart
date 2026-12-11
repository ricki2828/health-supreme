// Run by the CI "goldens" job: the activity summary's Splits and Graphs tabs,
// two dialogs and the lift picker. All figures are made up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/exercise_picker.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/profile/devices.dart' show RenameBandDialog;
import 'package:openstrap_edge/ui2/profile/profile.dart' show ProfileAvatar;
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/bundled_fonts.dart';

final _at = DateTime(2026, 11, 24, 7, 15);
final _set = LoggedSet('bench_press', 8, loadKg: 60, rpe: 7, at: _at);

ActivityResult _result(Arch arch, {bool empty = false}) => ActivityResult(
  allActivities.firstWhere((a) => archOf(a) == arch),
  start: _at,
  duration: const Duration(minutes: 45, seconds: 28),
  hr: empty ? const [] : [for (var i = 0; i < 45; i++) 140.0 + (i * 37 % 23)],
  elevationM: empty || arch != Arch.route
      ? const []
      : [for (var i = 0; i < 45; i++) 20.0 + (i * 13 % 17)],
  splits: empty || arch != Arch.route
      ? const []
      : const [
          KmSplit(1, 308, avgHr: 152),
          KmSplit(1, 298, avgHr: 176),
          KmSplit(.4, 130),
        ],
  strength: arch == Arch.strength
      ? StrengthLog([
          _set,
          _set,
          LoggedSet('back_squat', 5, loadKg: 90, at: _at),
        ])
      : StrengthLog.empty,
  rounds: arch == Arch.interval
      ? const [
          IntervalRound(60, 30, avgHr: 160),
          IntervalRound(60, 30, avgHr: 168),
        ]
      : const [],
  lapSecs: arch == Arch.laps ? const [52, 49, 55] : const [],
);

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget summary(Arch a, {bool empty = false}) =>
      ActivitySummary(_result(a, empty: empty));

  Widget opener(void Function(BuildContext) open) => Builder(
    builder: (c) => Scaffold(
      body: TextButton(onPressed: () => open(c), child: const Text('go')),
    ),
  );

  final screens = <String, (Widget Function(), String)>{
    'splits_run': (() => summary(Arch.route), 'Splits'),
    'splits_strength': (() => summary(Arch.strength), 'Splits'),
    'splits_interval': (() => summary(Arch.interval), 'Splits'),
    'splits_laps': (() => summary(Arch.laps), 'Splits'),
    'splits_empty': (() => summary(Arch.route, empty: true), 'Splits'),
    'graphs': (() => summary(Arch.route), 'Graphs'),
    'graphs_empty': (() => summary(Arch.route, empty: true), 'Graphs'),
    'edit_set': (
      () => opener((c) => showEditSetDialog(c, set: _set, setIndex: 1)),
      'go',
    ),
    'rename_band': (
      () => opener(
        (c) => showDialog<void>(
          context: c,
          builder: (_) => const RenameBandDialog(current: 'Sample band'),
        ),
      ),
      'go',
    ),
    'confirm_remove': (
      () => opener(
        (c) => confirmRemove(
          c,
          title: 'Remove this result?',
          body: 'The result is deleted from this phone. There is no undo.',
        ),
      ),
      'go',
    ),
    'lift_picker': (
      () => opener(
        (c) => showExercisePicker(
          c,
          mode: ExercisePickMode.add,
          selectedKeys: {'bench_press'},
        ),
      ),
      'go',
    ),
  };

  // These run in the goldens job, where the Supreme theme is on (the sharded
  // suite builds with the cloud flag, which turns it off).
  testWidgets('the rename dialog title is in the heading type', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: RenameBandDialog(current: 'Sample band')),
      ),
    );
    await t.pumpAndSettle();
    final title = t.widget<DefaultTextStyle>(
      find
          .ancestor(
            of: find.text('Name this band'),
            matching: find.byType(DefaultTextStyle),
          )
          .first,
    );
    expect(title.style.fontFamily, F.head.fontFamily);
    expect(title.style.fontSize, F.head.fontSize);
  });

  testWidgets('profile button: Sleep lavender, Health Body blue, others kept',
      (t) async {
    final want = {
      C.domSleep: C.health,
      C.domHealth: C.body,
      C.domHome: C.domHome,
      C.domMove: C.domMove,
    };
    final seen = <Color>[];
    for (final e in want.entries) {
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(body: Center(child: ProfileAvatar(accent: e.key))),
        ),
      );
      await t.pumpAndSettle();
      final box = t.widget<Container>(
        find
            .descendant(
              of: find.byType(ProfileAvatar),
              matching: find.byType(Container),
            )
            .first,
      );
      final p = P.of(t.element(find.byType(ProfileAvatar)));
      final got = (box.decoration! as BoxDecoration).color!;
      expect(got, p.fill(e.value));
      seen.add(got);
    }
    expect(seen.toSet().length, 4, reason: 'four tabs, four colours');
  });

  testWidgets('set numbers on the Splits tab are lavender', (t) async {
    t.view.physicalSize = const Size(360 * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: summary(Arch.strength),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Splits'));
    await t.pumpAndSettle();
    final p = P.of(t.element(find.byType(ActivitySummary)));
    expect(t.widget<Text>(find.text('1').first).style?.color, p.on(C.health));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });

  for (final screen in screens.entries) {
    for (final scale in [1.0, 1.3]) {
      final suffix = scale == 1 ? '' : '_x13';
      testWidgets('${screen.key}$suffix', (t) async {
        t.view.physicalSize = const Size(360 * 2, 800 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final app = AppState.forTesting();
        addTearDown(app.dispose);
        await t.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: app,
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
              home: screen.value.$1(),
            ),
          ),
        );
        Future<void> settle() async {
          for (var i = 0; i < 10; i++) {
            await t.pump(const Duration(milliseconds: 200));
          }
        }

        await settle();
        await t.tap(find.text(screen.value.$2).first);
        await settle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/sw_${screen.key}$suffix.png'),
        );
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 30));
      });
    }
  }
}
