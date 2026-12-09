// Run WITHOUT --dart-define=HS_CLOUD_FEATURES: this is what ships. No _test
// suffix, so the shards (which turn the flag on) do not pick it up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/app.dart';
import 'package:openstrap_edge/coach/coach_chatgpt.dart';
import 'package:openstrap_edge/coach/coach_config.dart';
import 'package:openstrap_edge/data/off_lookup.dart';
import 'package:openstrap_edge/hs/locales.dart';
import 'package:openstrap_edge/hs_flags.dart';
import 'package:openstrap_edge/integrations/openrouter.dart';
import 'package:openstrap_edge/l10n/date_text.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

void main() {
  test('cut features are shut in the shipped configuration', () {
    expect(kHsCloudFeatures, isFalse);
    expect(screenForRoute('/ai/morning'), isNull);
    expect(screenForRoute('/ai/evening'), isNull);
    expect(offLookupAllowed, isFalse);
    expect(CoachConfig.defaultBaseUrl, isEmpty);
    expect(kChatGptIssuer, isEmpty);
    expect(kChatGptApiBase, isEmpty);
    expect(kChatGptUsageUrl, isEmpty);
    expect(kOpenRouterBaseUrl, isEmpty);
    expect(kDiscordUrl, isEmpty);
    expect(kOffSite, isEmpty);
    // One theme (light): a stored "dark" choice still paints light.
    expect(ThemeController.seed(AppThemeChoice.dark, Brightness.dark).isDark,
        isFalse);
  });

  // The suites run with the flag on, so the dark-only capitals are seen here.
  testWidgets('a screen title is uppercase, and read out as written', (t) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: const Scaffold(body: ScreenTitle('Sleep')),
    ));
    expect(find.text('SLEEP'), findsOneWidget);
    expect(find.bySemanticsLabel('Sleep'), findsOneWidget);
    semantics.dispose();
  });

  test('English keeps the phone\'s country, so dates follow it', () {
    Locale pick(List<Locale> device) =>
        hsResolveLocale(device, hsSupportedLocales);
    expect(pick(const [Locale('en', 'NZ')]), const Locale('en', 'NZ'));
    expect(pick(const [Locale('en', 'GB')]), const Locale('en', 'GB'));
    expect(pick(const [Locale('en', 'US')]), const Locale('en', 'US'));
    // A country we do not list, or none, reads as New Zealand.
    expect(pick(const [Locale('en', 'KE')]), const Locale('en', 'NZ'));
    expect(pick(const [Locale('en')]), const Locale('en', 'NZ'));
    expect(pick(const [Locale('de', 'AT')]), const Locale('de'));
    expect(pick(const [Locale('ja', 'JP')]), const Locale('en', 'NZ'));
    // Choosing English in the app keeps the phone's English country.
    expect(
        hsOverrideLocale(const Locale('en'),
            const [Locale('de', 'DE'), Locale('en', 'GB')]),
        const Locale('en', 'GB'));
    expect(hsOverrideLocale(const Locale('en'), const [Locale('de', 'DE')]),
        const Locale('en'));
    expect(hsOverrideLocale(const Locale('de'), const [Locale('de', 'AT')]),
        const Locale('de'));
    expect(hsOverrideLocale(null, const [Locale('en', 'GB')]), isNull);
  });

  test('app text dates follow the country', () {
    final d = DateTime(2026, 8, 27);
    expect(localizedDate(d, 'en_NZ'), '27 Aug 2026');
    expect(localizedDate(d, 'en_US'), 'Aug 27, 2026');
    // A country intl does not know falls back to the language.
    expect(localizedDate(d, 'de_XX'), localizedDate(d, 'de'));
  });
}
