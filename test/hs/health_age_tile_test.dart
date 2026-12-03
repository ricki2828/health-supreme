import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/health_age_tile.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

void main() {
  test('chips say measured, estimated, self or missing; unknown has none', () {
    expect(factorChip(FactorStatus.ok, 'measured')?.label, 'measured');
    expect(factorChip(FactorStatus.ok, 'self')?.label, 'self');
    expect(factorChip(FactorStatus.estimated, 'estimate')?.label, 'estimated');
    expect(factorChip(FactorStatus.missing, 'measured')?.label, 'missing');
    expect(factorChip(FactorStatus.ok, null), isNull);
    expect(factorChip(FactorStatus.estimated, null), isNull);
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
