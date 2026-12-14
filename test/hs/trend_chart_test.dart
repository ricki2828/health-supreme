// Trend chart logic and behaviour. Fixtures are synthetic: no stored data.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/trend_chart.dart';
import 'package:openstrap_edge/hs/trend_measure.dart';
import 'package:openstrap_edge/hs/trend_rule.dart' show TrendBand;
import 'package:openstrap_edge/hs/trend_segments.dart';
import 'package:openstrap_edge/ui2/theme.dart';

void main() {
  group('snap and tick', () {
    final slots = <double?>[50, 52, null, null, 52, 55];
    test(
      'a gap is never selectable: snaps to the nearest night with a value',
      () {
        // Slot 2 and 3 are empty; x for slot 2 (width 360, pad 14) is about 14 + 2 * 66.4.
        expect(hsSnapSlot(slots, 14 + 2 * 66.4, 360), 1);
        expect(hsSnapSlot(slots, 0, 360), 0);
        expect(hsSnapSlot(slots, 400, 360), 5);
        expect(hsSnapSlot(const [null, null], 100, 360), isNull);
        expect(hsSnapSlot(const [], 100, 360), isNull);
      },
    );
    test('a tick only when the value under the cursor changes', () {
      expect(hsTicks(slots, 0, 1), isTrue);
      expect(
        hsTicks(slots, 1, 4),
        isFalse,
        reason: '52 -> 52 across a gap: unchanged',
      );
      expect(hsTicks(slots, 4, 5), isTrue);
      expect(hsTicks(slots, 5, 5), isFalse);
      expect(hsTicks(slots, null, 3), isFalse);
      expect(hsTicks(slots, 0, 5), isTrue);
    });
  });

  test(
    'ranges: open once the history fills them; ALL once it passes a week',
    () {
      String open(int span) => [
        for (final r in hsRangesFor(span))
          if (r.open) r.label,
      ].join(' ');
      expect(open(5), '7D');
      expect(open(8), '7D ALL');
      expect(open(29), '7D ALL');
      expect(open(30), '7D 30D ALL');
      expect(open(120), '7D 30D 90D ALL');
      expect(open(365), '7D 30D 90D 1Y ALL');
      expect(hsDefaultRange(hsRangesFor(11)), 0);
      expect(hsDefaultRange(hsRangesFor(60)), 1);
    },
  );

  test('a closed range says why, with the one count it was gated on', () {
    final r = hsRangesFor(120);
    expect(
      hsLockedText(r[3], 120),
      '1Y opens at 365 days of history. You have 120.',
    );
    expect(
      hsLockedText(r[4], 5),
      'ALL opens at 8 days of history. You have 5.',
    );
  });

  test('ALL: the text never says "after 7" to someone who has 7', () {
    expect(hsRangesFor(7)[4].open, isFalse);
    expect(hsRangesFor(8)[4].open, isTrue);
    final t = hsLockedText(hsRangesFor(7)[4], 7);
    expect(t, 'ALL opens at 8 days of history. You have 7.');
  });

  test('the snap respects the plot insets', () {
    final slots = <double?>[50, 52, 53, 54, 55];
    // Plot from 34 to 350 of 360: slot 2 sits at 34 + 316 / 2.
    expect(hsSnapSlot(slots, 192, 360, left: 34, right: 10), 2);
    expect(hsSnapSlot(slots, 0, 360, left: 34, right: 10), 0);
  });

  Widget host(Widget child, {bool still = false}) => MaterialApp(
    theme: buildTheme(Brightness.light),
    builder: (c, w) => MediaQuery(
      data: MediaQuery.of(c).copyWith(disableAnimations: still),
      child: w!,
    ),
    home: Scaffold(
      body: Center(child: SizedBox(width: 360, child: child)),
    ),
  );

  testWidgets(
    'dragging across changing values ticks, and the callback gets the slot',
    (t) async {
      var ticks = 0;
      int? sel;
      final slots = <double?>[for (var i = 0; i < 20; i++) 50.0 + i];
      await t.pumpWidget(
        host(
          StatefulBuilder(
            builder: (c, set) => HsTrendChart(
              raw: slots,
              line: slots,
              bands: List.filled(slots.length, null),
              color: Colors.teal,
              selected: sel,
              onTick: () => ticks++,
              onSelect: (i) => set(() => sel = i),
            ),
          ),
          still: true,
        ),
      );
      await t.pump(const Duration(milliseconds: 50));
      final g = await t.startGesture(
        t.getTopLeft(find.byType(HsTrendChart)) + const Offset(20, 100),
      );
      // The first pick has nothing before it, so it never ticks; later moves do.
      for (var k = 0; k < 3; k++) {
        await g.moveBy(const Offset(60, 0));
        await t.pump(const Duration(milliseconds: 50));
      }
      await g.up();
      expect(sel, isNotNull);
      expect(sel!, greaterThan(5), reason: 'the cursor followed the finger');
      expect(ticks, greaterThanOrEqualTo(1));
      expect(ticks, lessThanOrEqualTo(3));
    },
  );

  testWidgets('equal values under the cursor give no tick', (t) async {
    var ticks = 0;
    int? sel = 0;
    final flat = <double?>[for (var i = 0; i < 20; i++) 55.0];
    await t.pumpWidget(
      host(
        StatefulBuilder(
          builder: (c, set) => HsTrendChart(
            raw: flat,
            line: flat,
            bands: List.filled(flat.length, null),
            color: Colors.teal,
            selected: sel,
            onTick: () => ticks++,
            onSelect: (i) => set(() => sel = i),
          ),
        ),
        still: true,
      ),
    );
    await t.pump(const Duration(milliseconds: 50));
    final g = await t.startGesture(
      t.getTopLeft(find.byType(HsTrendChart)) + const Offset(20, 100),
    );
    await g.moveBy(const Offset(200, 0));
    await t.pump(const Duration(milliseconds: 50));
    await g.up();
    expect(ticks, 0);
  });

  testWidgets('the compact strip is not draggable', (t) async {
    int? sel;
    final line = <double?>[for (var i = 0; i < 20; i++) 50.0 + i];
    await t.pumpWidget(
      host(
        HsTrendChart(
          raw: line,
          line: line,
          bands: List.filled(20, null),
          color: Colors.teal,
          compact: true,
          height: 58,
          onSelect: (i) => sel = i,
        ),
      ),
    );
    await t.tapAt(
      t.getTopLeft(find.byType(HsTrendChart)) + const Offset(100, 30),
    );
    expect(sel, isNull);
  });

  test(
    'the band is drawn in stretches, never across a stretch with no usual',
    () {
      const b = TrendBand(1, 2);
      final bands = <TrendBand?>[null, null, b, b, b, null, null, b, b, null];
      expect(hsBandRuns(bands), [
        [2, 3, 4],
        [7, 8],
      ]);
      expect(hsBandRuns(List<TrendBand?>.filled(4, null)), isEmpty);
      expect(hsBandRuns(List<TrendBand?>.filled(4, b)), [
        [0, 1, 2, 3],
      ]);
    },
  );

  testWidgets(
    'the chart reads out a night and steps by increase and decrease',
    (t) async {
      final h = t.ensureSemantics();
      int? sel;
      final line = <double?>[
        for (var i = 0; i < 10; i++) i == 6 ? null : 50.0 + i,
      ];
      await t.pumpWidget(
        host(
          StatefulBuilder(
            builder: (c, set) => HsTrendChart(
              raw: line,
              line: line,
              bands: List.filled(10, null),
              color: Colors.teal,
              selected: sel,
              readingLabel: (i) => 'night $i, ${line[i]} average',
              onSelect: (i) => set(() => sel = i),
            ),
          ),
          still: true,
        ),
      );
      await t.pump(const Duration(milliseconds: 50));
      final node = t.getSemantics(find.bySemanticsLabel('Trend chart'));
      expect(node.value, 'night 9, 59.0 average');
      // Only read and step: the touch gestures add no scroll or tap actions
      // that a screen reader would run before them.
      final data = node.getSemanticsData();
      expect(data.hasAction(SemanticsAction.scrollLeft), isFalse);
      expect(data.hasAction(SemanticsAction.scrollRight), isFalse);
      expect(data.hasAction(SemanticsAction.tap), isFalse);
      expect(data.hasAction(SemanticsAction.decrease), isTrue);
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.increase),
        isFalse,
      );
      t.semantics.performAction(
        find.semantics.byLabel('Trend chart'),
        SemanticsAction.decrease,
      );
      await t.pump();
      expect(sel, 8);
      t.semantics.performAction(
        find.semantics.byLabel('Trend chart'),
        SemanticsAction.decrease,
      );
      await t.pump();
      expect(sel, 7);
      // Night 6 has no reading: the next step down skips it.
      t.semantics.performAction(
        find.semantics.byLabel('Trend chart'),
        SemanticsAction.decrease,
      );
      await t.pump();
      expect(sel, 5);
      h.dispose();
    },
  );

  testWidgets('a locked range announces why, and its text clears 4.5:1', (
    t,
  ) async {
    final h = t.ensureSemantics();
    late P p;
    await t.pumpWidget(
      host(
        Builder(
          builder: (c) {
            p = P.of(c);
            return HsRangeSegments(
              ranges: hsRangesFor(10),
              on: 0,
              span: 10,
              onOpen: (_) {},
              onLocked: (_) {},
            );
          },
        ),
      ),
    );
    final node = t.getSemantics(find.bySemanticsLabel('1Y'));
    expect(node.hint, '1Y opens at 365 days of history. You have 10.');
    double lum(Color c) {
      double f(double v) => v <= .03928
          ? v / 12.92
          : math.pow((v + .055) / 1.055, 2.4).toDouble();
      return .2126 * f(c.r) + .7152 * f(c.g) + .0722 * f(c.b);
    }

    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (math.max(x, y) + .05) / (math.min(x, y) + .05);
    }

    expect(ratio(p.ink3, p.card2), greaterThanOrEqualTo(4.5));
    h.dispose();
  });

  test('a year keeps the gap a month shows', () {
    final year = List<double?>.filled(365, 50);
    expect(hsLineSegments(year, year), hasLength(52));
    // Three nights in the middle of one week, its two ends present.
    final gap = [...year];
    for (final i in [359, 360, 361]) {
      gap[i] = null;
    }
    expect(gap[364], isNotNull);
    expect(gap[357], isNotNull);
    final drawn = hsLineSegments(gap, gap);
    expect(drawn, hasLength(51));
    expect(drawn.any((s) => s.$1 == 357), isFalse);
    // Short ranges: a night without a reading is dashed, not left out.
    final raw = List<double?>.filled(30, 50)..[10] = null;
    final short = hsLineSegments(List<double?>.filled(30, 50), raw);
    expect(short, hasLength(29));
    expect(short.where((s) => s.$3), hasLength(2));
  });
}
