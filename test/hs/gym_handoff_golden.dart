// Run by the CI "goldens" job: the picker and the Activity tab with weights
// opening Gym Supreme (card b_554fd6f2b408). All figures are made up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/ui2/activity/picker.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/bundled_fonts.dart';

class _Repo extends LocalRepository {
  @override
  Future<Map<String, dynamic>> getProfile() async => {'weight_kg': 70.0};
  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async => {
    'workouts': const <Map<String, Object?>>[],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget frame(double scale, Widget home) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (c, child) => MediaQuery(
      data: MediaQuery.of(
        c,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: child!,
    ),
    home: home,
  );

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';

    testWidgets('picker_weights$suffix', (t) async {
      t.view.physicalSize = const Size(360 * 2, 800 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(frame(scale, const ActivityPicker(weightKg: 70)));
      await t.pump(const Duration(milliseconds: 200));
      await t.enterText(find.byType(TextField), 'weight');
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/gym_picker_weights$suffix.png'),
      );
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    });

    for (final tab in ['for_you', 'activities']) {
      testWidgets('activity_tab_$tab$suffix', (t) async {
        t.view.physicalSize = const Size(360 * 2, 2600 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final app = AppState.forTesting();
        addTearDown(app.dispose);
        app.repo = _Repo();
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
            child: frame(scale, const Scaffold(body: WorkoutScreen())),
          ),
        );
        // The tab reads its data in real async time: give it that, then
        // pump until the spinner is gone.
        for (var i = 0; i < 6; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)),
          );
          await t.pump(const Duration(milliseconds: 200));
        }
        // The spinner is gone and the quick tiles are drawn.
        expect(find.byType(WorkoutQuickTile), findsWidgets);
        if (tab == 'activities') {
          await t.tap(find.text('Activities'));
          for (var i = 0; i < 10; i++) {
            await t.pump(const Duration(milliseconds: 200));
          }
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/gym_activity_tab_$tab$suffix.png'),
        );
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 30));
      });
    }
  }
}
