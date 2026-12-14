import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/hs/today_usual.dart';
import 'package:openstrap_edge/hs/today_usual_view.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import 'today_usual_fixture.dart';

Widget _host(Widget w, {double scale = 1.0}) => MaterialApp(
  theme: buildTheme(Brightness.light),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(
      c,
    ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
    child: child!,
  ),
  home: Scaffold(body: ListView(children: [w])),
);

void main() {
  final today = DateTime(2026, 11, 24);

  testWidgets('every tile says where the week sits, in words', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: goodMorning(), today: today)),
    );
    expect(find.textContaining('Week: '), findsNWidgets(4));
    // "Usual" and its range are two texts, so a wrap falls after "Usual".
    expect(find.text('Usual'), findsNWidgets(4));
    expect(find.textContaining(RegExp(r'^\d.*–')), findsNWidgets(4));
  });

  testWidgets('a young history says what it needs, never a band', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: earlyDays(), today: today)),
    );
    expect(find.text('Week: building usual'), findsNWidgets(4));
    expect(find.text('Usual after 21 nights, 10 so far'), findsNWidgets(4));
  });

  testWidgets('no reading is a dash and no verdict, at 1.3 without overflow', (
    t,
  ) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final s = HsProgressSeries(
      recovery: List<double?>.filled(40, null)
        ..[10] = 60
        ..[39] = 62,
      hrv: List<double?>.filled(40, null)..[10] = 60,
    );
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: s, today: today), scale: 1.3),
    );
    expect(find.text('—'), findsWidgets);
    expect(find.text('Week: not enough nights'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('good morning at 1.3: no overflow', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: goodMorning(), today: today), scale: 1.3),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('a failed read says so once, between words, at 1.3', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    const s = HsProgressSeries(
      failed: {'resting_hr', 'hrv', 'readiness', 'sleep'},
    );
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: s, today: today), scale: 1.3),
    );
    expect(t.takeException(), isNull);
    expect(find.text("Couldn't read"), findsNWidgets(4));
    // Never the same words twice in one tile.
    expect(find.textContaining("couldn't be read"), findsNothing);
  });

  testWidgets('no range is cut at the tile edge at 1.3', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: goodMorning(), today: today), scale: 1.3),
    );
    expect(t.takeException(), isNull);
    final ranges = find.textContaining(RegExp(r'^\d.*–'));
    expect(ranges, findsNWidgets(4));
    for (final e in ranges.evaluate()) {
      final box = e.renderObject! as RenderBox;
      final right = box.localToGlobal(Offset(box.size.width, 0)).dx;
      expect(right, lessThanOrEqualTo(360.0));
    }
  });

  testWidgets('a past day: the tiles are that day, with the week before it', (
    t,
  ) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final s = goodMorning();
    await t.pumpWidget(
      _host(HsTodayProgressHost(series: s, today: today, back: 3)),
    );
    await t.pump();
    // No Progress hero on a past day.
    expect(find.text('PROGRESS'), findsNothing);
    final back3 = hsUsualViewOf(s.endingBack(3), DateTime(2026, 11, 21));
    expect(back3.tiles.first.value, s.recovery[s.recovery.length - 4]);
  });
}
