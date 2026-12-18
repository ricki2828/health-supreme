// The Activity page and recap must still list a workout whose strap copy was
// hidden for a report only the phone has; a band 'other' row matches a Run row.
// Synthetic data.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/activities.dart';
import 'package:openstrap_edge/hs/timeline.dart';

class _Rows implements HsSessionSource {
  _Rows(this.rows);
  final List<Map<String, dynamic>> rows;
  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) async => rows;
}

void main() {
  final now = DateTime(2026, 12, 18, 20);
  final start = DateTime(2026, 12, 18, 9);
  HsSession phoneRun() => HsSession(
        start: start, end: start.add(const Duration(minutes: 40)), kind: 'run', from: HsFrom.run, estimated: true);

  test('a report only the phone has is listed, with no server row to cover it', () async {
    final m = HsActivities(host: null, strap: _Rows(const []), phone: () async => [phoneRun()], now: () => now);
    await m.load();
    expect(m.sessions.map((s) => s.from), [HsFrom.run]);
  });

  test('a failing phone read leaves the rest of the list alone', () async {
    final m = HsActivities(host: null, strap: _Rows(const []), phone: () async => throw StateError('x'), now: () => now);
    await m.load();
    expect(m.sessions, isEmpty);
    expect(m.loadFailed, isFalse);
  });

  test('a strap workout typed "other" is the strap copy of an overlapping Run row', () async {
    final s = start.millisecondsSinceEpoch ~/ 1000;
    final row = {'id': 'suggestion:a', 'status': 'done', 'type': 'other', 'start_ts': s, 'end_ts': s + 2400, 'strain': 5.0};
    final m = HsActivities(host: null, strap: _Rows([row]), now: () => now);
    await m.load();
    expect(m.localRow(phoneRun()), isNotNull);
  });

  Map<String, dynamic> row(String id, {String source = 'manual', String? supersededBy, String type = 'running'}) {
    final s = start.millisecondsSinceEpoch ~/ 1000;
    return {
      'id': id, 'status': 'done', 'type': type, 'start_ts': s + 60, 'end_ts': s + 2300, 'strain': 5.0,
      'source': source, 'superseded_by': supersededBy,
    };
  }

  test('a typed workout over a phone or Health Connect report is still listed', () async {
    final m = HsActivities(host: null, strap: _Rows([row('manual:1')]), phone: () async => [phoneRun()], now: () => now);
    await m.load();
    expect(m.sessions.map((s) => s.from).toSet(), {HsFrom.run, HsFrom.strap});
    expect(m.sessions, hasLength(2));
  });

  test('a workout kept with "Keep both" is still listed over a report', () async {
    final m = HsActivities(
        host: null,
        strap: _Rows([row('suggestion:k', source: 'strap', supersededBy: '')]),
        phone: () async => [phoneRun()],
        now: () => now);
    await m.load();
    expect(m.sessions, hasLength(2));
  });

  test('a plain detection over a report is still the report\'s copy: listed once', () async {
    final m = HsActivities(
        host: null, strap: _Rows([row('suggestion:d', source: 'strap')]), phone: () async => [phoneRun()], now: () => now);
    await m.load();
    expect(m.sessions.map((s) => s.from), [HsFrom.run]);
  });
}
