// Trend page claims and idle behaviour. Synthetic nights only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/trend_chart.dart' show HsTrendChart;
import 'package:openstrap_edge/hs/trend_page.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;
import 'package:openstrap_edge/ui2/theme.dart';

MetricData nights(int n, {Set<int> gaps = const {}}) {
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  return MetricData(
    series: [
      for (var k = n - 1; k >= 0; k--)
        if (!gaps.contains(k))
          (
            t: noon.subtract(Duration(days: k)).millisecondsSinceEpoch ~/ 1000,
            v: 60.0 + k % 5,
          ),
    ],
    daysAvailable: n,
  );
}

Widget host(Widget page) =>
    MaterialApp(theme: buildTheme(Brightness.light), home: page);

HsTrendChart chart(WidgetTester t) =>
    t.widget<HsTrendChart>(find.byType(HsTrendChart));

void main() {
  testWidgets('the axis start matches the oldest night on screen', (t) async {
    await t.pumpWidget(host(HsTrendPage(data: nights(60))));
    await t.pump(const Duration(milliseconds: 1300));
    expect(chart(t).startLabel, '29 NIGHTS AGO');
    await t.tap(find.text('7D'));
    await t.pump(const Duration(milliseconds: 1300));
    expect(chart(t).startLabel, '6 NIGHTS AGO');
  });

  testWidgets('7D compares with earlier nights that are off screen', (t) async {
    await t.pumpWidget(host(HsTrendPage(data: nights(60))));
    await t.pump(const Duration(milliseconds: 1300));
    await t.tap(find.text('7D'));
    await t.pump(const Duration(milliseconds: 1300));
    chart(t).onSelect!(0);
    await t.pump();
    expect(find.textContaining('on your last 7 readings'), findsOneWidget);
    expect(find.textContaining('Not enough readings'), findsNothing);
  });

  testWidgets('no stat tiles and no method caption', (t) async {
    await t.pumpWidget(host(HsTrendPage(data: nights(60))));
    await t.pump(const Duration(milliseconds: 1300));
    for (final cut in ['AVG', 'USUAL', 'COVERAGE', 'TRENDS · HRV OVERNIGHT']) {
      expect(find.text(cut), findsNothing, reason: cut);
    }
    expect(find.textContaining('Drag across'), findsNothing);
  });

  testWidgets('a failed load does not read as no data', (t) async {
    await t.pumpWidget(
      host(HsTrendPage(loader: () async => throw StateError('synthetic'))),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('load HRV'), findsOneWidget);
    expect(find.textContaining('No HRV yet'), findsNothing);
  });

  testWidgets('no reading today: nothing keeps animating', (t) async {
    await t.pumpWidget(host(HsTrendPage(data: nights(60, gaps: {0}))));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 2000));
    await t.pump(const Duration(milliseconds: 2000));
    expect(t.binding.transientCallbackCount, 0);
  });
}
