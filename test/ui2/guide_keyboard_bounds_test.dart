// A keyboard taller than the room between the bars must not give the guide
// overlay a negative layout height (debug-only assertion).

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/live_guide_stage.dart';

void main() {
  testWidgets('the guide overlay lays out when the keyboard covers the page',
      (t) async {
    await pumpLiveStage(t, guide: stageGuide());
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull, reason: 'fixture');
    // Landscape phone with a tall keyboard.
    t.view.physicalSize = const Size(780, 360);
    t.view.padding = const FakeViewPadding(top: 40);
    t.view.viewInsets = const FakeViewPadding(bottom: 340);
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(t.takeException(), isNull);
  });
}
