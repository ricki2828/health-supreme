// Run by the CI "goldens" job, not by the test shards (no _test suffix).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/collector.dart';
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
      {double textScale = 1, HsDaySource? days}) async {
    tester.view.physicalSize = const Size(412 * 2, 915 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final host = hostFor(server, tokens, days: days);
    await tester.runAsync(host.load);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.dark),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: HsTodaySection(host: host),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  }

  testWidgets('empty: no number yet', (t) => shot(t, 'today_empty', FakeServer(why: const ['need_vo2', 'need_answers']), MemoryTokens('tok')));
  testWidgets('first week: no trend yet', (t) => shot(t, 'today_first_week', FakeServer(healthAge: {..._healthAge, 'change_28d': null, 'trend': false}), MemoryTokens('tok')));
  testWidgets('first week at 1.3x font', (t) => shot(t, 'today_first_week_x13', FakeServer(healthAge: {..._healthAge, 'change_28d': null, 'trend': false}), MemoryTokens('tok'), textScale: 1.3));
  testWidgets('why this number', (t) async {
    await shot(t, 'today_overlay_before_why', FakeServer(healthAge: _healthAge), MemoryTokens('tok'));
    await t.tap(find.byKey(const ValueKey('hs-why-button')));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/why_sheet.png'));
  });
  testWidgets('linked with a Health Age', (t) => shot(t, 'today_overlay', FakeServer(healthAge: _healthAge), MemoryTokens('tok')));
  testWidgets('first link: backfill offer', (t) => shot(t, 'today_backfill', FakeServer(healthAge: _healthAge), MemoryTokens('tok'), days: FakeDays.nights(12)));
  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';
    testWidgets('switch-off dialog$suffix', (t) async {
      await shot(t, 'today_before_switch_off$suffix', FakeServer(healthAge: _healthAge), MemoryTokens('tok'), textScale: scale);
      await t.ensureVisible(find.text('Switch off'));
      await t.tap(find.text('Switch off'));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/switch_off$suffix.png'));
    });
  }
  testWidgets('not linked', (t) => shot(t, 'today_link', FakeServer(), MemoryTokens()));
}
