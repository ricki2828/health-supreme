// The live activity screen, which the Supreme theme must leave alone. The
// committed goldens were rendered from main at 4ce62a82, before the theme, so
// CI compares and never rewrites them (this folder is outside the *_golden.dart
// glob that does).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/live.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../../support/bundled_fonts.dart';

void main() {
  setUpAll(loadFonts);

  for (final key in ['running', 'weight_training']) {
    testWidgets('live_$key', (t) async {
      t.view.physicalSize = const Size(360 * 2, 800 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      addTearDown(LiveDraft.clear);
      await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: classicLook(
            liveFor(activityByName(key)!)),
      ));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('goldens/live_$key.png'));
      await t.pumpWidget(const SizedBox());
    });
  }
}
