// Run by the CI "goldens" job: the Sleep page, to be looked at beside the
// approved picture. Synthetic data. Clock pinned weeks in the past.
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/locales.dart';
import 'package:openstrap_edge/hs/sleep_one.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/screens/sleep_detail.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';
import 'sleep_check.dart' show data, night;

const _today = '2026-11-24';

void main() {
  setUpAll(loadFonts);

  final cases = <String, SleepData Function()>{
    'sleep_one': () => data(_today),
    'sleep_one_young': () => data(_today, nights: 5),
    'sleep_one_short': () => data(_today, n: night(tst: 300), last: 300),
    'sleep_one_past': () => data('2026-11-22', n: night(tst: 450), last: 450),
    'sleep_one_none': () => data(_today, n: {'sleep_source': 'rejected'}),
    'sleep_one_missed': () =>
        data(_today, n: {'sleep_source': 'auto', 'has_sleep': false}),
    'sleep_one_failed_correction': () => data(_today),
    'sleep_one_failed_trend': () => data(_today, failed: {'sleep'}),
  };
  for (final scale in [1.0, 1.3]) {
    for (final e in cases.entries) {
      final name = '${e.key}${scale == 1.0 ? '' : '_x13'}';
      testWidgets(name, (t) async {
        t.view.physicalSize = const Size(360 * 2, 900 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        sleepCorrectionFailures.clearAll();
        addTearDown(sleepCorrectionFailures.clearAll);
        if (e.key == 'sleep_one_failed_correction') {
          sleepCorrectionFailures.set(
            _today,
            'The night wasn\u2019t re-analysed; another run was busy or it '
            'failed. Your times are saved: open Your data and tap '
            'Re-analyze everything.',
          );
        }
        await withClock(Clock.fixed(DateTime(2026, 11, 24, 9)), () async {
          await t.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(Brightness.light),
              locale: const Locale('en', 'NZ'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: hsSupportedLocales,
              localeListResolutionCallback: hsResolveLocale,
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: SafeArea(
                  child: HsSleepPage(data: e.value(), embedded: true),
                ),
              ),
            ),
          );
          for (var i = 0; i < 10; i++) {
            await t.pump(const Duration(milliseconds: 50));
          }
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
          if (e.key == 'sleep_one') {
            await t.drag(find.byType(ListView).first, const Offset(0, -900));
            await t.pump(const Duration(milliseconds: 100));
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('goldens/${name}_lower.png'),
            );
          }
        });
      });
    }
  }
}
