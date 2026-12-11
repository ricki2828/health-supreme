// Run by the CI "goldens" job: what the Sleep tab itself shows, with a night
// and without one. Synthetic data. The plan and alarm footers need app state
// and are not drawn here.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/locales.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/ui2/screens/sleep_detail.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';

final _onset = DateTime(2026, 11, 23, 23, 7).millisecondsSinceEpoch ~/ 1000;

final _night = <String, dynamic>{
  'duration_min': 443,
  'in_bed_min': 486,
  'awake_min': 20,
  'efficiency': .91,
  'onset_ts': _onset,
  'wake_ts': _onset + 486 * 60,
  'light_min': 263,
  'deep_min': 85,
  'rem_min': 95,
  'hypnogram': [
    {'t': _onset, 'stage': 'light'},
    {'t': _onset + 3600, 'stage': 'deep'},
    {'t': _onset + 7200, 'stage': 'rem'},
    {'t': _onset + 486 * 60, 'stage': 'awake'},
  ],
};

void main() {
  setUpAll(loadFonts);

  const variants = {'': (1.0, false), '_x13': (1.3, false), '_still': (1.0, true)};
  final cases = {
    'sleep_tab': SleepData(day: '2026-11-24', latestDay: '2026-11-24', night: _night),
    'sleep_tab_none': const SleepData(day: '2026-11-24', latestDay: '2026-11-24'),
  };

  for (final v in variants.entries) {
    final (scale, still) = v.value;
    for (final e in cases.entries) {
      final name = '${e.key}${v.key}';
      testWidgets(name, (t) async {
        t.view.physicalSize = const Size(360 * 2, 800 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: still),
            child: child!,
          ),
          home: Scaffold(body: SafeArea(child: SleepDetail(data: e.value, embedded: true))),
        ));
        await t.pumpAndSettle();
        // Decoded before the picture, or the empty state's art draws blank.
        await t.runAsync(() => precacheImage(
            const AssetImage('assets/art/health_cloud_rest.webp'), t.element(find.byType(Scaffold))));
        await t.pumpAndSettle();
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
        // The rest of a night sits below the fold.
        if (e.key == 'sleep_tab') {
          await t.drag(find.byType(ListView).first, const Offset(0, -700));
          await t.pumpAndSettle();
          await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/${e.key}_lower${v.key}.png'));
        }
      });
    }
  }

  // "Set the times myself" opens this straight after the sleep card.
  testWidgets('time_picker', (t) async {
    t.view.physicalSize = const Size(360 * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      locale: const Locale('en', 'NZ'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: hsSupportedLocales,
      localeListResolutionCallback: hsResolveLocale,
      home: Scaffold(
        body: Builder(
          builder: (c) => TextButton(
            onPressed: () => showTimePicker(context: c, initialTime: const TimeOfDay(hour: 23, minute: 7)),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/time_picker.png'));
  });

  testWidgets('time_picker_24h', (t) async {
    t.view.physicalSize = const Size(360 * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      locale: const Locale('en', 'NZ'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: hsSupportedLocales,
      localeListResolutionCallback: hsResolveLocale,
      // What the app sets when the phone is on 24-hour time.
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (c) => TextButton(
            onPressed: () => showTimePicker(context: c, initialTime: const TimeOfDay(hour: 23, minute: 7)),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/time_picker_24h.png'));
  });

  // A 12-hour choice on a phone whose English is 24-hour by default.
  testWidgets('time_picker_gb_12h', (t) async {
    t.view.physicalSize = const Size(360 * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      locale: const Locale('en', 'GB'),
      localizationsDelegates: const [
        ClockMaterialLocalizationsDelegate(twelveHour: true),
        ...AppLocalizations.localizationsDelegates,
      ],
      supportedLocales: hsSupportedLocales,
      localeListResolutionCallback: hsResolveLocale,
      home: Scaffold(
        body: Builder(
          builder: (c) => TextButton(
            onPressed: () => showTimePicker(context: c, initialTime: const TimeOfDay(hour: 23, minute: 7)),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('PM'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/time_picker_gb_12h.png'));
  });

  // The add-a-past-session sheet opens this; it had never been rendered.
  for (final v in const {'': 1.0, '_x13': 1.3}.entries) {
    testWidgets('date_picker${v.key}', (t) async {
      t.view.physicalSize = const Size(360 * 2, 800 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        locale: const Locale('en', 'NZ'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: hsSupportedLocales,
        localeListResolutionCallback: hsResolveLocale,
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(v.value)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => showDatePicker(
                  context: c,
                  initialDate: DateTime(2026, 11, 24),
                  firstDate: DateTime(2026, 11, 18),
                  lastDate: DateTime(2026, 11, 24),
                  // Fixed, or the "today" ring moves with the clock.
                  currentDate: DateTime(2026, 11, 24)),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/date_picker${v.key}.png'));
    });
  }
}
