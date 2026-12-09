// Trend chart logic and behaviour. Fixtures are synthetic: no stored data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/trend_chart.dart';
import 'package:openstrap_edge/hs/trend_page.dart';
import 'package:openstrap_edge/ui2/theme.dart';

void main() {
  group('snap and tick', () {
    final slots = <double?>[50, 52, null, null, 52, 55];
    test(
      'a gap is never selectable: snaps to the nearest night with a value',
      () {
        // Slot 2 and 3 are empty; x for slot 2 (width 360, pad 14) is about 14 + 2 * 66.4.
        expect(hsSnapSlot(slots, 14 + 2 * 66.4, 360), isNot(anyOf(2, 3)));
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
    'ranges: only those the history can fill; ALL once it passes the longest',
    () {
      expect([for (final r in hsRangesFor(5, 5)) r.label], ['7D']);
      expect([for (final r in hsRangesFor(30, 30)) r.label], ['7D', '30D']);
      expect(
        [for (final r in hsRangesFor(60, 60)) r.label],
        ['7D', '30D', 'ALL'],
      );
      expect(
        [for (final r in hsRangesFor(400, 400)) r.label],
        ['7D', '30D', '90D', '1Y', 'ALL'],
      );
      expect(
        [for (final r in hsRangesFor(365, 365)) r.label],
        ['7D', '30D', '90D', '1Y'],
      );
    },
  );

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
              slots: slots,
              color: kHsTrendInk,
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
            slots: flat,
            color: kHsTrendInk,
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

  testWidgets('reduce motion starts no ticker (no pulse, no draw-on)', (
    t,
  ) async {
    await t.pumpWidget(
      host(
        HsTrendChart(slots: const [50, 51, 52], color: kHsTrendInk),
        still: true,
      ),
    );
    expect(t.binding.transientCallbackCount, 0);
  });
}
