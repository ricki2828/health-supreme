// The live activity screen, which the Supreme theme must leave alone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/live.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';

void main() {
  setUpAll(loadFonts);

  for (final key in ['running', 'weight_training', 'weight_training_picker']) {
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
            liveFor(activityByName(key.replaceAll('_picker', ''))!)),
      ));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      if (key.endsWith('_picker')) {
        await t.tap(find.textContaining('xercise').last);
        for (var i = 0; i < 5; i++) {
          await t.pump(const Duration(milliseconds: 200));
        }
      }
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('goldens/live_$key.png'));
      await t.pumpWidget(const SizedBox());
    });
  }
}
