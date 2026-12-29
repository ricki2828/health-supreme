// The row that goes off the edge, and the thing that says so.
//
// Two halves. The first is the measurement that justifies the affordance at
// all — the Wellness and Health tab sets against the width they actually get
// on the phone sizes we ship to, at the four text scales the design
// system claims to survive. Those numbers are the reason `ScrollHint` exists
// and the reason the alternative (make it fit) was refused, so they are
// asserted rather than written in a comment nobody re-runs.
//
// The second is the honesty contract: absent when the content fits, present
// when it does not, gone at the end of the scroll.


import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'support/bundled_fonts.dart';
import 'support/kit_icon_finder.dart';

/// The type the app ships. Without it the harness measures its fallback
/// glyphs, and a width assertion against the wrong font is a width assertion
/// against nothing.
Future<void> _loadType() => loadFonts();

/// One `SubTabs` chip: the label at its own weight, plus S.x3 of padding on
/// each side, floored at the 44 pt tap minimum.
double _chip(String label, double scale, {required bool active}) {
  final t = TextPainter(
    text: TextSpan(
      text: label,
      style:
          F.cap.copyWith(fontWeight: active ? FontWeight.w600 : FontWeight.w500),
    ),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.linear(scale),
  )..layout();
  final w = t.width + 2 * S.x3;
  return w < S.tap ? S.tap : w;
}

/// The row's laid-out width: every chip plus a S.x1 separator between them.
double _row(List<String> labels, double scale) {
  var w = S.x1 * (labels.length - 1);
  for (var i = 0; i < labels.length; i++) {
    w += _chip(labels[i], scale, active: i == 0);
  }
  return w;
}

const _wellness = ['Mind', 'Recovery', 'Habits', 'Medication', 'Cycle'];
const _health = ['Overview', 'Explore', 'Trends', 'Vitals', 'Labs'];

/// Screen width minus the S.x4 gutter each side that every screen holding a
/// `SubTabs` puts around it.
double _viewport(double screen) => screen - 2 * S.x4;

Widget _harness(Widget child, {double scale = 1.0}) => MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: S.x4),
              child: SizedBox(height: S.tap, child: ScrollHint(child: child)),
            ),
          ),
        ),
      ),
    );

ListView _pills(int n) => ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: n,
      separatorBuilder: (_, _) => const SizedBox(width: S.x2),
      itemBuilder: (_, i) => Pill('Tab $i', C.blue),
    );

/// A phone, not the 800 pt default surface. The whole question is what fits,
/// so the width the widgets are handed has to be a width we ship to.
void _phone(WidgetTester t, [double width = 390]) {
  t.view.physicalSize = Size(width * 3, 844 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

void main() {
  setUpAll(_loadType);

  group('the five-tab rows do not fit a small phone', () {
    // 360 is the Android floor we design against. If the rows fitted there the
    // honest fix would be to stop them scrolling, not to decorate them.
    test('360 pt, 1.0x text', () {
      final vp = _viewport(360);
      expect(_row(_wellness, 1.0), greaterThan(vp),
          reason: 'Wellness fits — drop ScrollHint rather than ship it');
      expect(_row(_health, 1.0), greaterThan(vp),
          reason: 'Health fits — drop ScrollHint rather than ship it');
    });

    test('at accessibility text sizes it is not close', () {
      for (final scale in const [1.5, 2.0, 3.1]) {
        for (final labels in const [_wellness, _health]) {
          expect(_row(labels, scale), greaterThan(_viewport(430)),
              reason: 'even the widest phone at ${scale}x');
        }
      }
    });
  });

  group('the last tab is never wholly off screen', () {
    for (final screen in const [360.0, 390.0]) {
      for (final labels in const [_wellness, _health]) {
        final name = '${labels.last} at ${screen.toInt()} pt';

        test('$name is at least partly visible', () {
          final chip = _chip(labels.last, 1.0, active: false);
          final shown = chip - (_row(labels, 1.0) - _viewport(screen));
          expect(shown, greaterThan(0),
              reason: '${labels.last} shows ${shown.toStringAsFixed(1)} pt');
        });

        testWidgets('SubTabs puts part of $name on screen', (t) async {
          _phone(t, screen);
          await t.pumpWidget(MaterialApp(
            theme: buildTheme(Brightness.light),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.symmetric(horizontal: S.x4),
                child: SubTabs(labels, 0, (_) {}),
              ),
            ),
          ));
          await t.pumpAndSettle();
          final chip = find.ancestor(
              of: find.text(labels.last), matching: find.byType(Pressable));
          expect(t.getTopLeft(chip).dx, lessThan(screen - S.x4));
        });
      }
    }
  });

  group('ScrollHint is honest', () {
    testWidgets('draws nothing at all when the content fits', (t) async {
      _phone(t);
      await t.pumpWidget(_harness(_pills(2)));
      await t.pumpAndSettle();
      expect(findGlyph(LucideIcons.chevronRight), findsNothing);
    });

    testWidgets('marks the edge when the content does not fit', (t) async {
      _phone(t);
      await t.pumpWidget(_harness(_pills(12)));
      await t.pumpAndSettle();
      expect(findGlyph(LucideIcons.chevronRight), findsOneWidget);
    });

    testWidgets('and is gone once you reach the end', (t) async {
      _phone(t);
      await t.pumpWidget(_harness(_pills(12)));
      await t.pumpAndSettle();
      await t.fling(find.byType(ScrollHint), const Offset(-2000, 0), 4000);
      await t.pumpAndSettle();
      expect(findGlyph(LucideIcons.chevronRight), findsNothing);
    });

    // The bug the first draft of this widget shipped, caught here rather than
    // on a phone. Lifting the mask off the tree when the hint has nothing to
    // say moves the scrollable to a different slot, which remounts it on a
    // fresh ScrollPosition at offset 0 — so reaching the end of the row threw
    // you back to the start of it, and the hint reappeared because there was
    // once again content off the edge. The row must not move when the hint
    // goes away.
    testWidgets('keeps its place when the hint goes away', (t) async {
      _phone(t);
      await t.pumpWidget(_harness(_pills(12)));
      await t.pumpAndSettle();
      await t.fling(find.byType(ScrollHint), const Offset(-2000, 0), 4000);
      await t.pumpAndSettle();
      final at = t.state<ScrollableState>(find.byType(Scrollable)).position;
      expect(at.extentAfter, 0, reason: 'the row sprang back to the start');
      expect(findGlyph(LucideIcons.chevronRight), findsNothing);
    });

    testWidgets('appears when a text size pushes a fitting row over',
        (t) async {
      _phone(t);
      await t.pumpWidget(_harness(_pills(4)));
      await t.pumpAndSettle();
      expect(findGlyph(LucideIcons.chevronRight), findsNothing);
      await t.pumpWidget(_harness(_pills(4), scale: 3.1));
      await t.pumpAndSettle();
      expect(findGlyph(LucideIcons.chevronRight), findsOneWidget);
    });

    testWidgets('never takes a tap from the chip underneath', (t) async {
      _phone(t);
      var tapped = -1;
      await t.pumpWidget(MediaQuery(
        data: const MediaQueryData(),
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                height: S.tap,
                child: ScrollHint(
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: 6,
                    separatorBuilder: (_, _) => const SizedBox(width: S.x2),
                    itemBuilder: (_, i) => Pressable(
                      onTap: () => tapped = i,
                      child: SizedBox(
                          width: 300,
                          child: Center(child: Pill('Tab $i', C.blue))),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
      // The last pixel of the row, where the chevron sits. The items are wide
      // enough that this cannot land in a separator, so a miss here is the
      // overlay eating the touch and nothing else.
      final box = t.getRect(find.byType(ScrollHint));
      await t.tapAt(Offset(box.right - 1, box.center.dy));
      await t.pumpAndSettle();
      expect(tapped, isNot(-1), reason: 'the overlay swallowed the tap');
    });

    testWidgets('symmetric left and right shader fades track both edges', (
      t,
    ) async {
      _phone(t);
      final boundaryKey = GlobalKey();
      final controller = ScrollController();
      addTearDown(controller.dispose);

      Widget probe(double contentWidth) => MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: buildTheme(Brightness.light),
              home: ColoredBox(
                color: Colors.transparent,
                child: Center(
                  child: RepaintBoundary(
                    key: boundaryKey,
                    child: SizedBox(
                      width: 240,
                      height: S.tap,
                      child: ScrollHint(
                        child: SingleChildScrollView(
                          controller: controller,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: contentWidth,
                            height: S.tap,
                            child: const ColoredBox(color: Color(0xFF111317)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

      Future<({int left, int mid, int right})> sampleAlpha() async {
        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        int alphaAt(int x) {
          final y = image.height ~/ 2;
          return bytes.getUint8((y * image.width + x) * 4 + 3);
        }

        final res = (
          left: alphaAt(2),
          mid: alphaAt(image.width ~/ 2),
          right: alphaAt(image.width - 3),
        );
        image.dispose();
        return res;
      }

      // 1. At scroll start: leading edge is opaque, trailing edge fades.
      await t.pumpWidget(probe(600));
      await t.pumpAndSettle();
      final atStart = await t.runAsync(sampleAlpha);
      expect(atStart!.left, greaterThan(230));
      expect(atStart.mid, greaterThan(230));
      expect(atStart.right, lessThan(80));

      // 2. Small scroll offset: leading edge still dissolves to transparent
      // at the boundary instead of hard-clipping at high alpha.
      controller.jumpTo(8);
      await t.pumpAndSettle();
      final atSmall = await t.runAsync(sampleAlpha);
      expect(atSmall!.left, lessThan(120));
      expect(atSmall.mid, greaterThan(230));
      expect(atSmall.right, lessThan(80));

      // 3. Scrolled to middle: BOTH leading and trailing edges fade symmetrically.
      controller.jumpTo(150);
      await t.pumpAndSettle();
      final atMid = await t.runAsync(sampleAlpha);
      expect(atMid!.left, lessThan(80));
      expect(atMid.mid, greaterThan(230));
      expect(atMid.right, lessThan(80));

      // 4. Scrolled to end: leading edge fades, trailing edge is opaque.
      controller.jumpTo(controller.position.maxScrollExtent);
      await t.pumpAndSettle();
      final atEnd = await t.runAsync(sampleAlpha);
      expect(atEnd!.left, lessThan(80));
      expect(atEnd.mid, greaterThan(230));
      expect(atEnd.right, greaterThan(230));
      expect(findGlyph(LucideIcons.chevronRight), findsNothing);

      // 5. Content fits exactly: neither edge fades.
      await t.pumpWidget(probe(240));
      await t.pumpAndSettle();
      final fits = await t.runAsync(sampleAlpha);
      expect(fits!.left, greaterThan(230));
      expect(fits.right, greaterThan(230));
    });

    testWidgets('leading edge fade never takes a tap from the chip underneath',
        (t) async {
      _phone(t);
      var tapped = -1;
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await t.pumpWidget(MediaQuery(
        data: const MediaQueryData(),
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                height: S.tap,
                child: ScrollHint(
                  child: ListView.separated(
                    controller: controller,
                    scrollDirection: Axis.horizontal,
                    itemCount: 6,
                    separatorBuilder: (_, _) => const SizedBox(width: S.x2),
                    itemBuilder: (_, i) => Pressable(
                      onTap: () => tapped = i,
                      child: SizedBox(
                          width: 300,
                          child: Center(child: Pill('Tab $i', C.blue))),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
      controller.jumpTo(150);
      await t.pumpAndSettle();
      final box = t.getRect(find.byType(ScrollHint));
      await t.tapAt(Offset(box.left + 1, box.center.dy));
      await t.pumpAndSettle();
      expect(tapped, isNot(-1), reason: 'leading fade swallowed the tap');
    });
  });
}
