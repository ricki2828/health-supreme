// Run by the CI "goldens" job, not by the test shards (no _test suffix).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/server_settings.dart';
import 'package:openstrap_edge/hs/today_hero.dart';
import 'package:openstrap_edge/hs/today_section.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';
import 'hs_fakes.dart';

const _healthAge = {
  'value': 47.2, 'chrono_age': 45, 'offset_y': 2.2, 'band_y': 3, 'change_28d': -0.4, 'trend': true,
  'computed_on': '2026-11-24', 'label': 'lifestyle score, population-median referent',
  'factors': [
    {'key': 'rhr', 'years': -0.8, 'status': 'ok', 'source': 'measured'},
    {'key': 'vo2', 'years': -2.1, 'status': 'estimated', 'source': 'estimate', 'vo2_as_of': '2026-09-27'},
    {'key': 'alcohol', 'years': 1.2, 'status': 'ok', 'source': 'self'},
    {'key': 'strength', 'years': 0, 'status': 'missing'},
  ],
};

void main() {
  setUpAll(loadFonts);

  Future<void> shot(WidgetTester tester, String name, FakeServer server, MemoryTokens tokens,
      {double textScale = 1, HsDaySource? days, bool settings = false}) async {
    tester.view.physicalSize = const Size(360 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final host = hostFor(server, tokens, days: days);
    await tester.runAsync(host.load);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: settings
          ? HsServerScreen(host: host)
          : Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(children: [HsTodayHero(host: host), HsTodaySection(host: host)]),
              ),
            ),
    ));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  }

  FakeServer full() => FakeServer(healthAge: _healthAge);
  final firstWeek = {..._healthAge, 'change_28d': null, 'trend': false};

  testWidgets('empty: no number yet', (t) => shot(t, 'today_empty', FakeServer(why: const ['need_vo2', 'need_answers']), MemoryTokens('tok')));
  testWidgets('first week: no trend yet', (t) => shot(t, 'today_first_week', FakeServer(healthAge: firstWeek), MemoryTokens('tok')));
  testWidgets('first week at 1.3x font', (t) => shot(t, 'today_first_week_x13', FakeServer(healthAge: firstWeek), MemoryTokens('tok'), textScale: 1.3));
  testWidgets('why this number', (t) async {
    await shot(t, 'today_overlay', full(), MemoryTokens('tok'));
    await t.tap(find.byKey(const ValueKey('hs-why-button')));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/why_sheet.png'));
  });
  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';
    testWidgets('server: not linked$suffix', (t) => shot(t, 'server_link$suffix', FakeServer(), MemoryTokens(), textScale: scale, settings: true));
    testWidgets('server: backfill offer$suffix', (t) => shot(t, 'server_backfill$suffix', full(), MemoryTokens('tok'), days: FakeDays.nights(12), textScale: scale, settings: true));
    testWidgets('server: switch off$suffix', (t) async {
      await shot(t, 'server_linked$suffix', full(), MemoryTokens('tok'), textScale: scale, settings: true);
      await t.ensureVisible(find.text('SWITCH OFF'));
      await t.tap(find.text('SWITCH OFF'));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/switch_off$suffix.png'));
      await t.tap(find.text('Keep on'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('DELETE FROM SERVER'));
      await t.tap(find.text('DELETE FROM SERVER'));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/delete_from_server$suffix.png'));
    });
  }
}
