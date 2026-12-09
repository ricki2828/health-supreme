// Run by the CI "goldens" job: one session in detail.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/session_screen.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';
import 'match_test.dart' as m;
import 'session_detail_test.dart' show FakeData, load, reply, row;

void main() {
  setUpAll(loadFonts);

  final start = DateTime(2026, 12, 6, 10, 15).millisecondsSinceEpoch ~/ 1000;
  final cases = {
    'session_hockey': (
      row('now', start, strain: 14.6),
      [for (var i = 1; i <= 4; i++) row('h$i', start - i * 7 * 86400, strain: 9 + i * 2)],
      false,
    ),
    'session_walk_no_zones': (row('now', start, type: 'walking', strain: 4.2), <Map<String, dynamic>>[], true),
  };

  final raw = m.beats(m.match, from: start);
  final minutes = [
    for (var i = 0; i + 60 <= raw.length; i += 60) {'t': raw[i].sec, 'v': raw[i].hr},
  ];

  for (final v in const {'': (1.0, false), '_x13': (1.3, false), '_still': (1.0, true)}.entries) {
    final (scale, still) = v.value;
    for (final e in cases.entries) {
      final name = '${e.key}${v.key}';
      testWidgets(name, (t) async {
        t.view.physicalSize = const Size(360 * 2, 1500 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final (today, earlier, noZones) = e.value;
        final detail = await load(
            FakeData([today, ...earlier],
                fail: noZones,
                gps: !noZones,
                // The drawn trace is the same heart rate the quarters come from.
                replies: noZones ? const {} : {'now': {...reply(), 'hr': minutes}}),
            today);
        await t.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: still),
            child: child!,
          ),
          home: HsSessionScreen(load: (_) async => detail),
        ));
        await t.pumpAndSettle();
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
      });
    }
  }
}
