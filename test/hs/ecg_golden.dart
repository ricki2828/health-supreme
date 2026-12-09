// Run by the CI "goldens" job: the ECG reading screen's title. Synthetic data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ecg/ecg_models.dart';
import 'package:openstrap_edge/hs/locales.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/ui2/screens/ecg.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';

final _reading = EcgReading(
  id: 'ecg_1',
  deviceId: '',
  wrist: EcgWrist.left,
  startTs: 1787823754,
  endTs: 1787823784,
  strapTerminalTs: 1787823784,
  strapTerminalSubsec: 0,
  resultCode: 1,
  category: EcgCategory.sinusRhythm,
  avgHr: 77,
  quality: 3,
  unreadableMask: 0,
  interruptions: 1,
  sampleCount: 0,
  minUv: -150,
  maxUv: 149,
  rmsUv: 86.6,
  missingSegments: 0,
  status: EcgReadingStatus.completed,
  notes: null,
  createdAt: 1787823784000,
);

void main() {
  setUpAll(loadFonts);

  for (final v in const {'': 1.0, '_x13': 1.3}.entries) {
    testWidgets('ecg_detail${v.key}', (t) async {
      t.view.physicalSize = const Size(360 * 2, 800 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: hsSupportedLocales,
        localeListResolutionCallback: hsResolveLocale,
        locale: const Locale('en', 'NZ'),
        builder: (c, child) {
          // As the app does, so the clock text reads as on the phone.
          bindClockLocalizations(MaterialLocalizations.of(c));
          return MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(v.value)),
            child: child!,
          );
        },
        home: EcgDetailScreen(
          data: EcgDetailData(reading: _reading, packets: const []),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.textContaining('27 Aug 2026, '), findsOneWidget);
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('goldens/ecg_detail${v.key}.png'));
    });
  }
}
