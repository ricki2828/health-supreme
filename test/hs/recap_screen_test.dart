// The recap's behaviour: chapters, haptics, the end card, reduce motion.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/recap_screen.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import 'recap_fixtures.dart';

void main() {
  Future<List<MethodCall>> open(
    WidgetTester t, {
    int page = 0,
    bool still = false,
  }) async {
    t.view.physicalSize = const Size(360 * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final haptics = <MethodCall>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics.add(call);
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(disableAnimations: still),
          child: child!,
        ),
        home: HsRecapScreen(initialPage: page, loader: () async => fullWeek()),
      ),
    );
    await t.pump();
    return haptics;
  }

  String number(WidgetTester t, int i) =>
      t.widget<Text>(find.byKey(ValueKey('recap-number-$i'))).data!;

  testWidgets('one haptic a chapter, none on opening', (t) async {
    final haptics = await open(t);
    await t.pumpAndSettle();
    expect(haptics, isEmpty);
    await t.fling(find.byType(PageView), const Offset(0, -400), 2000);
    await t.pumpAndSettle();
    expect(haptics.length, 1);
    expect(number(t, 1), '2');
  });

  testWidgets('the first number counts up', (t) async {
    await open(t);
    await t.pump(const Duration(milliseconds: 100));
    expect(number(t, 0), isNot('24.6'));
    await t.pumpAndSettle();
    expect(number(t, 0), '24.6');
  });

  testWidgets('reduce motion shows the figure at once', (t) async {
    await open(t, still: true);
    expect(number(t, 0), '24.6');
  });

  testWidgets('the end card switches and opens the days', (t) async {
    final semantics = t.ensureSemantics();
    await open(t, page: 4);
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('24.6'), findsOneWidget);
    expect(find.text('13.4 km'), findsNothing);
    await t.tap(find.text('Show the days'));
    await t.pumpAndSettle();
    expect(find.text('13.4 km'), findsOneWidget);
    await t.tap(find.text('Gym'));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('2'), findsOneWidget);
    expect(find.text('13.4 km'), findsNothing);
    expect(find.text('55m'), findsOneWidget);
    await t.tap(find.text('Hide the days'));
    await t.pumpAndSettle();
    expect(find.text('55m'), findsNothing);
    semantics.dispose();
  });
}
