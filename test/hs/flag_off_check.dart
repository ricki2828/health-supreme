// Run WITHOUT --dart-define=HS_CLOUD_FEATURES: this is what ships. No _test
// suffix, so the shards (which turn the flag on) do not pick it up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/app.dart';
import 'package:openstrap_edge/coach/coach_chatgpt.dart';
import 'package:openstrap_edge/coach/coach_config.dart';
import 'package:openstrap_edge/data/off_lookup.dart';
import 'package:openstrap_edge/hs_flags.dart';
import 'package:openstrap_edge/integrations/openrouter.dart';
import 'package:openstrap_edge/ui2/community_links.dart';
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
    // One theme: a stored "light" choice still paints dark.
    expect(ThemeController.seed(AppThemeChoice.light, Brightness.light).isDark,
        isTrue);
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
}
