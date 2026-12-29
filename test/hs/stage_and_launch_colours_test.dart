// One colour per sleep stage on every screen, and Gym's own colour on the
// button that opens it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/activity_one.dart';
import 'package:openstrap_edge/theme/supreme_theme.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

void main() {
  const supreme = P(false, supreme: true);

  test('the hypnogram draws the Sleep tab colours as they are', () {
    expect(Hypnogram.cols(supreme), kSleepStageColors);
    expect(kSleepStageColors[SleepStage.rem], const Color(0xFF6D3FE0));
    expect(
      {for (final (_, c) in Hypnogram.legend(supreme)) c},
      {...kSleepStageColors.values},
    );
  });

  test('a stage colour used for words is readable', () {
    for (final c in kSleepStageColors.values) {
      expect(P.contrast(supreme.on(c), supreme.card), greaterThan(4.5));
    }
  });

  test('gym magenta takes white text', () {
    expect(SupremeColors.gym, const Color(0xFFC41E83));
    expect(P.contrast(SupremeColors.gym, C.white), greaterThan(4.5));
  });

  testWidgets('Weights is in Gym colour, Run and Other keep theirs', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HsStartButtons(
            onRun: () {},
            onWeights: () {},
            onOther: () {},
            runLabel: 'run',
            weightsLabel: 'weights',
            otherLabel: 'other',
          ),
        ),
      ),
    );
    Color? pill(String key) => t
        .widget<Material>(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(Material),
          ),
        )
        .color;
    expect(pill('hs-act-weights'), SupremeColors.gym);
    expect(pill('hs-act-run'), SupremeColors.sleep);
    expect(pill('hs-act-other'), SupremeColors.ink900);
  });
}
