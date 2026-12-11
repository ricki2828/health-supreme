// Run by the CI "goldens" job: the Health tab with nothing measured yet.
// Synthetic: no data at all.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

import '../support/bundled_fonts.dart';

void main() {
  setUpAll(loadFonts);

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';
    testWidgets('health_tab_none$suffix', (t) async {
      t.view.physicalSize = const Size(360 * 2, 800 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: ChangeNotifierProvider<AppState>.value(
          value: app,
          child: const Scaffold(body: SafeArea(child: HealthScreen(data: HealthData()))),
        ),
      ));
      await t.pumpAndSettle();
      await t.runAsync(() => precacheImage(
          const AssetImage('assets/art/health_cloud_rest.webp'), t.element(find.byType(Scaffold))));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/health_tab_none$suffix.png'));
    });
  }
}
