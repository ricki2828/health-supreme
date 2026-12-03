// Run by the CI "goldens" job: the start cards without the upstream mascot.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/screens/start_card.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';

void main() {
  setUpAll(loadFonts);

  testWidgets('start cards', (t) async {
    t.view.physicalSize = const Size(412 * 2, 460 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.dark),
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
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/start_cards.png'));
  });
}
