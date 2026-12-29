// FoldColumn: a later child the bottom edge would cut to less than the peek
// starts at the edge; everything else is a plain column.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/fold_column.dart';

void main() {
  Future<List<double>> tops(
    WidgetTester t,
    List<double> heights, {
    double fold = 500,
    double peek = double.infinity,
  }) async {
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SingleChildScrollView(
          child: FoldColumn(
            fold: fold,
            peek: peek,
            children: [
              for (final (i, h) in heights.indexed)
                SizedBox(key: ValueKey(i), height: h),
            ],
          ),
        ),
      ),
    );
    return [
      for (var i = 0; i < heights.length; i++)
        t.getTopLeft(find.byKey(ValueKey(i))).dy,
    ];
  }

  testWidgets('what fits stays where a column puts it', (t) async {
    expect(await tops(t, [200, 100, 200]), [0, 200, 300]);
  });

  testWidgets('a cut block starts at the edge, and the rest follows', (
    t,
  ) async {
    expect(await tops(t, [450, 100, 80]), [0, 500, 600]);
    expect(t.getSize(find.byType(FoldColumn)).height, 680);
  });

  testWidgets('a block with enough of it showing is left alone', (t) async {
    expect(await tops(t, [380, 300], peek: 110), [0, 380]);
    expect(await tops(t, [400, 300], peek: 110), [0, 500]);
  });

  testWidgets('a first child longer than the screen moves nothing', (t) async {
    expect(await tops(t, [700, 100, 50]), [0, 700, 800]);
  });

  testWidgets('a new fold lays it out again', (t) async {
    expect(await tops(t, [450, 100]), [0, 500]);
    expect(await tops(t, [450, 100], fold: 600), [0, 450]);
  });

  testWidgets('children below the edge can be scrolled to and tapped', (
    t,
  ) async {
    var taps = 0;
    await t.pumpWidget(
      MaterialApp(
        home: ListView(
          children: [
            FoldColumn(
              fold: 600,
              children: [
                const SizedBox(height: 590),
                TextButton(onPressed: () => taps++, child: const Text('row')),
              ],
            ),
          ],
        ),
      ),
    );
    final row = find.text('row', skipOffstage: false);
    expect(t.getTopLeft(row).dy, greaterThanOrEqualTo(600));
    await t.ensureVisible(row);
    await t.pump();
    await t.tap(find.text('row'));
    expect(taps, 1);
    // What a screen reader outlines is where the row is drawn.
    final button = find.byType(TextButton);
    expect(t.getRect(button).bottom, lessThanOrEqualTo(600));
    var spoken = t.getSemantics(button).rect;
    for (SemanticsNode? n = t.getSemantics(button); n != null; n = n.parent) {
      final m = n.transform;
      if (m != null) spoken = MatrixUtils.transformRect(m, spoken);
    }
    // Semantics are in physical pixels at the root.
    final scale = t.view.devicePixelRatio;
    expect(spoken.top / scale, closeTo(t.getRect(button).top, .5));
    expect(spoken.bottom / scale, closeTo(t.getRect(button).bottom, .5));
  });
}
