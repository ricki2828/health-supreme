// Run by the CI "goldens" job: the start cards without the upstream mascot.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/screens/start_card.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';

void main() {
  setUpAll(loadFonts);

  for (final v in const {'': (1.0, false), '_x13': (1.3, false), '_still': (1.0, true)}.entries) {
  testWidgets('start cards${v.key}', (t) async {
    final (scale, still) = v.value;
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
      home: Scaffold(
        body: ListView(children: const [
          StartCard(label: 'START A SESSION', count: 71, noun: 'activities', asset: 'mascot_workout.png', accent: C.purple, deep: C.indigo),
          SizedBox(height: 12),
          StartCard(label: 'START A SITTING', count: 3, noun: 'exercises', asset: 'mascot_wellness.png', accent: C.domMind, deep: C.teal),
        ]),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/start_cards${v.key}.png'));
  });
  }
}
