import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/health_age_tile.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

void main() {
  testWidgets('the number carries the day it was computed', (t) async {
    final host = hostFor(
      FakeServer(healthAge: {'value': 47.2, 'computed_on': '2026-11-23'}),
      MemoryTokens('tok'),
    );
    await t.runAsync(host.load);
    await withClock(Clock.fixed(kNow), () async {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
              child: HsHealthAgeTile(controller: host.controller)),
        ),
      ));
    });
    expect(find.text('47.2'), findsOneWidget);
    expect(find.text('as of 23 Nov'), findsOneWidget);
  });

  testWidgets('factors and range live behind Why this number', (t) async {
    final host = hostFor(
      FakeServer(healthAge: {
        'value': 47.2,
        'band_y': 3,
        'factors': [
          {'key': 'rhr', 'years': -0.8, 'status': 'ok'},
        ],
      }),
      MemoryTokens('tok'),
    );
    await t.runAsync(host.load);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
            child: HsHealthAgeTile(controller: host.controller)),
      ),
    ));
    expect(find.textContaining('Resting heart rate'), findsNothing);
    expect(find.textContaining('rough range'), findsNothing);
    await t.tap(find.byKey(const ValueKey('hs-why-button')));
    await t.pumpAndSettle();
    expect(find.text('Resting heart rate'), findsOneWidget);
    expect(find.text('rough range 44-50'), findsOneWidget);
  });

  test('chips say measured, estimated, self or missing; unknown has none', () {
    expect(factorChip(FactorStatus.ok, 'measured')?.label, 'measured');
    expect(factorChip(FactorStatus.ok, 'self')?.label, 'self');
    expect(factorChip(FactorStatus.estimated, 'estimate')?.label, 'estimated');
    expect(factorChip(FactorStatus.missing, 'measured')?.label, 'missing');
    expect(factorChip(FactorStatus.ok, null), isNull);
    expect(factorChip(FactorStatus.estimated, null), isNull);
  });

  test('the VO2 date reads as day and month, with the year when it differs', () {
    final on = DateTime(2026, 12, 3);
    expect(hsVo2From('2026-09-27', on), 'from 27 Sep');
    expect(hsVo2From('2025-09-27', on), 'from 27 Sep 2025');
    expect(hsVo2From(null, on), isNull);
    expect(hsVo2From('soon', on), isNull);
  });

  test('the VO2 date is read off the factor', () async {
    final host = hostFor(
      FakeServer(healthAge: {
        'value': 47.2,
        'factors': [
          {'key': 'vo2', 'years': -1, 'status': 'estimated', 'source': 'estimate', 'vo2_as_of': '2026-09-27'},
        ],
      }),
      MemoryTokens('tok'),
    );
    await host.load();
    expect(host.factorSources, {'vo2': 'estimate', kHsVo2AsOf: '2026-09-27'});
  });

  test('factor sources are read off the overlay reply', () async {
    final host = hostFor(
      FakeServer(healthAge: {
        'value': 47.2,
        'factors': [
          {'key': 'rhr', 'years': -1, 'status': 'ok', 'source': 'measured'},
        ],
      }),
      MemoryTokens('tok'),
    );
    await host.load();
    expect(host.factorSources, {'rhr': 'measured'});
  });

  test('sources survive an offline restart and go with the link', () async {
    final dir = Directory.systemTemp.createTempSync('hs_sources_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tokens = MemoryTokens('tok');
    HsOverlayHost make(FakeServer server) => HsOverlayHost(
        transport: server, tokens: tokens, dataDir: dir, now: () => kNow);
    await make(FakeServer(healthAge: {
      'value': 47.2,
      'factors': [
        {'key': 'rhr', 'years': -1, 'status': 'ok', 'source': 'measured'},
      ],
    })).load();
    final offline = make(FakeServer(offline: true));
    await offline.load();
    expect(offline.factorSources, {'rhr': 'measured'});
    await offline.switchOff(); // offline: nothing removed
    expect(File('${dir.path}/factor_sources.json').existsSync(), isTrue);
    final online = make(FakeServer());
    await online.load();
    await online.switchOff();
    expect(File('${dir.path}/factor_sources.json').existsSync(), isFalse);
  });
}
