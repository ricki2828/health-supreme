import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/health_age_tile.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

void main() {
  test('chips say measured, estimated, self or missing', () {
    expect(factorChip(FactorStatus.ok, 'measured').label, 'measured');
    expect(factorChip(FactorStatus.ok, 'self').label, 'self');
    expect(factorChip(FactorStatus.estimated, 'estimate').label, 'estimated');
    expect(factorChip(FactorStatus.missing, 'measured').label, 'missing');
    expect(factorChip(FactorStatus.ok, null).label, 'counted');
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
}
