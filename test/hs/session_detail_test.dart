import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/match.dart';
import 'package:openstrap_edge/hs/session_detail.dart';

import 'match_test.dart' as m;

class FakeData implements HsSessionData {
  FakeData(this.rows, {this.zones = const [90, 120, 140, 160, 175], this.zonesFail = false});
  final List<Map<String, dynamic>> rows;
  final List<int> zones;
  final bool zonesFail;

  @override
  Future<List<Map<String, dynamic>>> sessions(int from, int to) async =>
      [for (final r in rows) if ((r['start_ts'] as int) >= from && (r['start_ts'] as int) < to) r];

  @override
  Future<List<HsBeat>> beats(int from, int to) async => m.beats(m.match, from: from);

  @override
  Future<List<int>?> zoneLower(String id) async => zonesFail ? throw StateError('no zones') : zones;
}

Map<String, dynamic> row(String id, int start, {String type = 'hockey', num strain = 12}) => {
      'id': id,
      'status': 'done',
      'type': type,
      'start_ts': start,
      'end_ts': start + 105 * 60,
      'strain': strain,
    };

void main() {
  const now = 1795000000, week = 7 * 86400;

  test('compares with the last four of the same kind only', () async {
    final today = row('now', now, strain: 14.6);
    final data = FakeData([
      today,
      for (var i = 1; i <= 6; i++) row('h$i', now - i * week, strain: i == 1 ? 15 : 10),
      row('walk', now - 86400, type: 'walking', strain: 20),
    ]);
    final d = (await hsLoadSession(data, today))!;
    expect(d.earlier, hasLength(4));
    expect(d.compared.first, 'strain 2nd highest');
    expect(d.compared, contains('average HR as usual'));
    expect(d.quarters, hasLength(4));
  });

  test('without zones the zone figures stay unknown', () async {
    final today = row('now', now);
    final d = (await hsLoadSession(FakeData([today], zonesFail: true), today))!;
    expect(d.stats.zoneSecs, isNull);
    expect(d.compared, isEmpty);
    expect(d.stats.avg, isNotNull);
  });

  test('quarters are looked for in hockey only; a live row gives nothing', () async {
    final walk = row('w', now, type: 'walking');
    expect((await hsLoadSession(FakeData([walk]), walk))!.match, isNull);
    expect(await hsLoadSession(FakeData([]), {...walk, 'status': 'live'}), isNull);
  });
}
