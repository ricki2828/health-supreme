// The active sub-tab wash is one pill that slides to the chosen tab
// (motion pass M6, 15-Dec-2026): 220 ms ease-out, no overshoot, painted on the
// first frame, placed without animation on first show, and a straight cut under
// reduced motion. Never slides out of a disabled tab.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

Widget _harness(
  int index, {
  bool reduce = false,
  double scale = 1,
  Set<int> disabled = const {},
  List<String> items = const ['7 days', '30 days', '90 days'],
}) =>
    MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          disableAnimations: reduce,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: SubTabs(items, index, (_) {}, disabled: disabled),
        ),
      ),
    );

final _pill = find.byKey(const ValueKey('subtabs-pill'));

Rect _rect(WidgetTester t) => t.getRect(_pill);

/// The fill of the tab's own decoration (the nearest DecoratedBox above the label).
Color? _tabFill(WidgetTester t, String label) {
  final box = t.widget<DecoratedBox>(find
      .ancestor(of: find.text(label), matching: find.byType(DecoratedBox))
      .first);
  return (box.decoration as BoxDecoration).color;
}

bool _transparent(Color? c) => c == null || c.a == 0;

Future<void> _settleFirst(WidgetTester t, Widget w) async {
  await t.pumpWidget(w);
  await t.pump(); // post-frame measure
  await t.pump();
}

void main() {
  testWidgets('frame 1 already shows the active wash (no pop-in on frame 2)',
      (t) async {
    await t.pumpWidget(_harness(1));
    expect(_pill, findsNothing);
    expect(_transparent(_tabFill(t, '30 days')), isFalse);
    expect(_transparent(_tabFill(t, '7 days')), isTrue);
    await t.pump();
    await t.pump();
    // Handed over to the pill: exactly one wash, not two stacked.
    expect(_pill, findsOneWidget);
    expect(_transparent(_tabFill(t, '30 days')), isTrue);
  });

  testWidgets('pill wraps the active tab: size and position', (t) async {
    await _settleFirst(t, _harness(1));
    final r = _rect(t);
    final label = t.getRect(find.text('30 days'));
    expect(r.width, greaterThanOrEqualTo(label.width));
    expect(r.height, greaterThanOrEqualTo(label.height));
    expect(r.contains(label.topLeft), isTrue);
    expect(r.contains(label.bottomRight), isTrue);
    // Snug: label plus the tab's horizontal padding, not an oversized blob.
    expect(r.width, closeTo(label.width + 2 * S.x3, 1.5));
    expect(r.height, closeTo(S.tap, 1.5)); // the tab's own 44 pt slot
    // Does not cover its neighbours' labels.
    expect(r.overlaps(t.getRect(find.text('7 days'))), isFalse);
    expect(r.overlaps(t.getRect(find.text('90 days'))), isFalse);
    // Vertically centred on the label row.
    expect((r.center.dy - label.center.dy).abs(), lessThan(1));
  });

  testWidgets('index change slides: mid-flight is between, end on target',
      (t) async {
    await _settleFirst(t, _harness(0));
    final start = _rect(t).left;
    await t.pumpWidget(_harness(2));
    await t.pump(); // measure target
    await t.pump(const Duration(milliseconds: 100));
    final mid = _rect(t).left;
    await t.pumpAndSettle();
    final end = _rect(t);
    expect(mid, greaterThan(start));
    expect(mid, lessThan(end.left));
    expect(end.contains(t.getRect(find.text('90 days')).center), isTrue);
  });

  testWidgets('no overshoot: monotonic, never passes target, 220 ms',
      (t) async {
    await _settleFirst(t, _harness(0));
    final start = _rect(t).left;
    await t.pumpWidget(_harness(2));
    await t.pump();
    // Target = where it ends up.
    final probe = await _runTo(t);
    final target = probe.last;
    expect(target, greaterThan(start));
    var prev = start - 0.01;
    for (final x in probe) {
      expect(x, greaterThanOrEqualTo(prev - 0.01));
      expect(x, lessThanOrEqualTo(target + 0.01));
      prev = x;
    }
    // Has not finished halfway through; has finished by 260 ms.
    expect(probe[3], lessThan(target - 1)); // 4 x 15 ms = 60 ms in
    expect(probe[17], closeTo(target, 0.5)); // 18 x 15 ms = 270 ms: done
  });

  testWidgets('five tabs, last one active: pill sits under it', (t) async {
    await _settleFirst(
      t,
      _harness(4, items: const ['One', 'Two', 'Three', 'Four', 'Five']),
    );
    await t.pumpAndSettle();
    final label = t.getRect(find.text('Five'));
    expect(_rect(t).contains(label.center), isTrue);
    expect(_rect(t).overlaps(t.getRect(find.text('Four'))), isFalse);
  });

  testWidgets('text scale 1.5x: pill still wraps the tab', (t) async {
    await _settleFirst(t, _harness(1, scale: 1.5));
    await t.pumpAndSettle();
    final label = t.getRect(find.text('30 days'));
    expect(_rect(t).contains(label.topLeft), isTrue);
    expect(_rect(t).contains(label.bottomRight), isTrue);
    expect(_rect(t).height, greaterThan(label.height));
  });

  testWidgets('a disabled tab carries no pill, and the pill leaves it',
      (t) async {
    await _settleFirst(t, _harness(1));
    expect(_pill, findsOneWidget);
    // Selected tab becomes disabled: pill goes, tab shows its disabled fill.
    await t.pumpWidget(_harness(1, disabled: const {1}));
    await t.pump();
    await t.pump();
    await t.pumpAndSettle();
    expect(_pill, findsNothing);
    // Re-enabled: it comes back under the tab without sliding in from elsewhere.
    await t.pumpWidget(_harness(1));
    await t.pump();
    await t.pump();
    expect(_pill, findsOneWidget);
    expect(_rect(t).contains(t.getRect(find.text('30 days')).center), isTrue);
  });

  testWidgets('moving selection onto a disabled index drops the pill',
      (t) async {
    await _settleFirst(t, _harness(0));
    expect(_pill, findsOneWidget);
    await t.pumpWidget(_harness(2, disabled: const {2}));
    await t.pump();
    await t.pump();
    await t.pumpAndSettle();
    expect(_pill, findsNothing);
  });

  testWidgets('a disabled tab starting selected shows no pill', (t) async {
    await _settleFirst(t, _harness(2, disabled: const {2}));
    await t.pumpAndSettle();
    expect(_pill, findsNothing);
  });

  testWidgets('reduced motion: target on the very next frame, no tween',
      (t) async {
    await _settleFirst(t, _harness(0, reduce: true));
    await t.pumpWidget(_harness(2, reduce: true));
    await t.pump(); // measure
    await t.pump(); // apply
    final now = _rect(t);
    await t.pumpAndSettle();
    final target = _rect(t);
    expect(now, target);
    expect(target.contains(t.getRect(find.text('90 days')).center), isTrue);
  });
}

Future<List<double>> _runTo(WidgetTester t) async {
  final xs = <double>[];
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 15));
    xs.add(_rect(t).left);
  }
  await t.pumpAndSettle();
  xs.add(_rect(t).left);
  return xs;
}
