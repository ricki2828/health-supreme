// Run by the CI "goldens" job: an imported WHOOP workout's zone card, at 1.0
// and 1.3 text scale, beside the app's own zones for comparison. Synthetic.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';

void main() {
  setUpAll(loadFonts);

  ActivityResult result(String? source, num? maxHr) => ActivityResult(
    allActivities.firstWhere((a) => archOf(a) == Arch.basic),
    start: DateTime(2026, 11, 24, 18),
    duration: const Duration(minutes: 52),
    strain: 11.2,
    calories: 612,
    avgHr: 142,
    maxHr: 171,
    zoneMinutes: const [5, 10, 16, 13, 8],
    zoneSource: source,
    zoneMaxHr: maxHr,
    zoneLowerBpm: source == null ? const [95, 114, 133, 152, 171] : null,
  );

  for (final (name, source, scale) in [
    ('whoop_zones', 'whoop', 1.0),
    ('whoop_zones_x13', 'whoop', 1.3),
    ('own_zones', null, 1.0),
  ]) {
    testWidgets(name, (t) async {
      t.view.physicalSize = const Size(412 * 2, 1500 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: ActivitySummary(
            result(source, source == null ? 190 : null),
            weightKg: 72.4,
          ),
        ),
      );
      await t.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
