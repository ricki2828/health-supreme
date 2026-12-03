import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overnight_hook.dart';
import 'package:openstrap_edge/hs/overnight_nights.dart';
import 'package:openstrap_edge/hs/overnight_policy.dart';
import 'package:openstrap_edge/hs/overnight_row.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';

void main() {
  int at(int day, int h) =>
      DateTime(2026, 12, day, h).millisecondsSinceEpoch ~/ 1000;
  HrOnlyNight night({double coverage = 90}) => HrOnlyNight(
    onsetSec: at(3, 23),
    offsetSec: at(4, 7),
    rhr: 48,
    hrvMs: 40,
    coveragePct: coverage,
    hrSec: 7 * 3600,
  );
  final noon = DateTime(2026, 12, 4, 12);

  test('sends the night values and never the HRV', () {
    final body = hsApproxMeasured(
      '2026-12-04',
      night(),
      noon,
      OvernightMode.auto,
    )!.toJson();
    expect(body['source'], 'strap');
    expect(body['rhr'], 48);
    expect(body.containsKey('sleep_min'), isFalse);
    expect(body['sleep_mid_min'], 180);
    expect(body['coverage_pct'], 90);
    expect(body.containsKey('hrv_ms'), isFalse);
    expect(body.containsKey('steps'), isFalse);
  });

  test('holds a thin night, and today until noon', () {
    HsMeasured? send(HrOnlyNight n, DateTime now) =>
        hsApproxMeasured('2026-12-04', n, now, OvernightMode.auto);
    expect(send(night(coverage: 59), noon), isNull);
    expect(send(night(), DateTime(2026, 12, 4, 11, 59)), isNull);
    expect(send(night(), noon), isNotNull);
  });

  test('switched off sends nothing, even a night already captured', () {
    expect(
      hsApproxMeasured('2026-12-04', night(), noon, OvernightMode.off),
      isNull,
    );
  });

  test('a night is cached until its file grows', () async {
    final dir = await Directory.systemTemp.createTemp('hs_cache');
    addTearDown(() => dir.delete(recursive: true));
    final store = OvernightStore(dir);
    final from = at(3, 22);
    await store.add([
      for (var i = 0; i < 10 * 3600; i++)
        HrSample(from + i, i < 3600 || i >= 9 * 3600 ? 74 : 52),
    ]);
    expect((await store.night('2026-12-04', OvernightWindow.fallback))!.rhr, 52);
    expect(File('${dir.path}/night-2026-12-04.json').existsSync(), isTrue);
    expect((await store.night('2026-12-04', OvernightWindow.fallback))!.rhr, 52);
  });

  testWidgets('the row shows the mode and the coverage', (t) async {
    var taps = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Material(
          child: HsOvernightRowView(
            mode: OvernightMode.always,
            night: night(coverage: 41),
            onTap: () => taps++,
          ),
        ),
      ),
    );
    expect(find.text('Overnight live heart rate'), findsOneWidget);
    expect(find.text('Always'), findsOneWidget);
    expect(find.textContaining('Signal coverage 41%, too low'), findsOneWidget);
    await t.tap(find.text('Overnight live heart rate'));
    expect(taps, 1);
  });
}
