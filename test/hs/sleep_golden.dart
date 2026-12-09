// Run by the CI "goldens" job: the sleep signal card and the daybook.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/daybook.dart';
import 'package:openstrap_edge/hs/daybook_screen.dart';
import 'package:openstrap_edge/hs/sleep_card.dart';
import 'package:openstrap_edge/hs/sleep_model.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';

class _Model extends HsSleepModel {
  _Model(List<HsNight> seven)
      : super(days: const HsLocalDays(), hrNight: (_) async => null, now: DateTime.now) {
    nights = seven;
  }
  @override
  Future<void> load() async {}
}

/// Oldest first; null is a missing night.
List<HsNight> _week(List<(double, int)?> v) => [
      for (var i = 0; i < v.length; i++)
        HsNight('2026-11-${18 + i}', coveragePct: v[i]?.$1, midMin: v[i]?.$2),
    ];

void main() {
  setUpAll(loadFonts);

  Future<void> shoot(WidgetTester t, String name, double scale, Widget home, {bool still = false}) async {
    t.view.physicalSize = const Size(360 * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: still),
        child: child!,
      ),
      home: home,
    ));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  }

  final cases = {
    'sleep': _week([(92, 185), (88, 200), null, (95, 170), (71, 232), (90, 190), (87, 178)]),
    'sleep_missing': _week([null, null, (92, 185), null, null, (88, 200), null]),
    'sleep_low': _week([(92, 1430), (88, 20), (95, 1405), (90, 5), (71, 1420), (90, 10), (43, 200)]),
  };

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';
    testWidgets('daybook$suffix', (t) async {
      final dir = Directory.systemTemp.createTempSync('daybook');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/notes.json').writeAsStringSync(
          '{"2026-11-24":"Legs heavy after training.","2026-11-22":"Late dinner, slept badly."}');
      final book = HsDaybook(dir);
      // Real file reads do not finish under the test's fake clock.
      await t.runAsync(book.load);
      await shoot(t, 'daybook$suffix', scale,
          HsDaybookScreen(book: _Loaded(dir, book.notes), now: () => DateTime(2026, 11, 24, 20)));
    });

    for (final e in cases.entries) {
      testWidgets('${e.key}$suffix', (t) async {
        await shoot(
          t,
          '${e.key}$suffix',
          scale,
          Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(S.x4),
              children: [HsSleepCard(model: _Model(e.value))],
            ),
          ),
        );
      });
    }

  }

    testWidgets('daybook_still', (t) async {
      final dir = Directory.systemTemp.createTempSync('daybook');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/notes.json').writeAsStringSync(
          '{"2026-11-24":"Legs heavy after training.","2026-11-22":"Late dinner, slept badly."}');
      final book = HsDaybook(dir);
      // Real file reads do not finish under the test's fake clock.
      await t.runAsync(book.load);
      await shoot(t, 'daybook_still', 1.0, still: true,
          HsDaybookScreen(book: _Loaded(dir, book.notes), now: () => DateTime(2026, 11, 24, 20)));
      // A past day's heading reads as a date too.
      await t.tap(find.text('Sun 22 Nov'));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/daybook_past.png'));
    });
}

class _Loaded extends HsDaybook {
  _Loaded(super.dir, Map<String, String> held) {
    notes.addAll(held);
  }
  @override
  Future<void> load() async {}
}
