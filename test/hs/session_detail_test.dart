import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/match.dart';
import 'package:openstrap_edge/hs/route.dart';
import 'package:openstrap_edge/hs/session_detail.dart';
import 'package:openstrap_edge/hs/timeline.dart';

import 'match_test.dart' as m;
import 'route_test.dart' show track;

/// Edge's session reply, as `getWorkout` shapes it.
Map<String, dynamic> reply({int coverage = 100, int avg = 143, List<double> z = const [28, 7, 19, 41, 0], int start = 0}) => {
      'avg_hr': avg,
      'max_hr': 168,
      'trace_coverage_pct': coverage,
      'zone_bands': [
        for (var i = 0; i < 5; i++) {'zone': i + 1, 'lo': [90, 120, 140, 160, 175][i], 'min': z[i]},
      ],
      'hr': [for (var i = 0; i < 100; i++) {'t': start + i * 60, 'v': 130 + i % 30}],
    };

class FakeData implements HsSessionData {
  FakeData(this.rows, {this.replies = const {}, this.fail = false, this.rawKept = true, this.gps = false, this.allowed = true});
  final List<Map<String, dynamic>> rows;
  final Map<String, Map<String, dynamic>> replies;
  final bool fail, rawKept, gps;

  final bool allowed;
  int asked = 0, reads = 0;

  @override
  Future<bool> watchAllowed() async {
    asked++;
    return allowed;
  }

  /// A watch that records every five seconds.
  @override
  Future<List<HsBeat>> watchBeats(int from, int to, String source) async {
    reads++;
    return source == 'watch.app' ? [for (final b in m.beats(m.match, from: from)) if (b.sec % 5 == 0) b] : const [];
  }

  @override
  Future<List<HsFix>?> route(int from, int to) async =>
      gps ? track([for (var i = 0; i < 100; i++) ...[(50, 2.0), (4, 6.5)]], fromMs: from * 1000) : const [];

  @override
  Future<List<Map<String, dynamic>>> sessions(int from, int to) async =>
      [for (final r in rows) if ((r['start_ts'] as int) >= from && (r['start_ts'] as int) < to) r];

  @override
  Future<List<HsBeat>> beats(int from, int to) async => rawKept ? m.beats(m.match, from: from) : [];

  @override
  Future<Map<String, dynamic>> workout(String id) async => fail
      ? throw StateError('no reply')
      : replies[id] ?? reply(start: rows.firstWhere((r) => r['id'] == id)['start_ts'] as int);
}

Map<String, dynamic> row(String id, int start, {String type = 'hockey', num strain = 12}) => {
      'id': id,
      'status': 'done',
      'type': type,
      'start_ts': start,
      'end_ts': start + 105 * 60,
      'strain': strain,
    };

Future<HsSessionDetail?> load(FakeData data, Map<String, dynamic> r) =>
    hsLoadSession(data, r, find: (b) async => hsFindQuarters(b));

void main() {
  const now = 1795000000, week = 7 * 86400;

  test('compares with the last four of the same kind only', () async {
    final today = row('now', now, strain: 14.6);
    final data = FakeData([
      today,
      for (var i = 1; i <= 6; i++) row('h$i', now - i * week, strain: i == 1 ? 15 : 10),
      row('walk', now - 86400, type: 'walking', strain: 20),
    ]);
    final d = (await load(data, today))!;
    expect(d.earlier, hasLength(4));
    expect(d.compared, ['strain 2nd highest', 'average HR as usual', 'zone 4-5 share as usual']);
    expect(d.quarters, hasLength(4));
  });

  test('verdict: strain against the usual, from three comparable sessions on', () async {
    Future<String?> verdict(num mine, {int earlier = 4, Map<String, Map<String, dynamic>> replies = const {}}) async {
      final today = row('now', now, strain: mine);
      final data = FakeData(
          [today, for (var i = 1; i <= earlier; i++) row('h$i', now - i * week, strain: 12)],
          replies: replies);
      return (await load(data, today))!.verdict;
    }

    expect(await verdict(14), 'Harder than your usual hockey');
    expect(await verdict(13), 'About your usual hockey');
    expect(await verdict(11), 'About your usual hockey');
    expect(await verdict(10), 'Easier than your usual hockey');
    expect(await verdict(14, earlier: 3), 'Harder than your usual hockey');
    expect(await verdict(14, earlier: 2), isNull);
    // Missing heart rate lowers strain: neither side may be partial.
    expect(await verdict(8, replies: {'now': reply(coverage: 20)}), isNull);
    expect(await verdict(14, earlier: 3, replies: {'h1': reply(coverage: 20)}), isNull);
  });

  test('a route gives distance and sprints, per quarter', () async {
    final today = row('now', now);
    final d = (await load(FakeData([today], gps: true), today))!;
    expect(d.move!.sprints, 100);
    expect(d.quarterMoves, hasLength(4));
    expect(d.quarterMoves.first.metres, greaterThan(1500));
    expect((await load(FakeData([today]), today))!.move, isNull);
  });

  test('a watch-only game: quarters and distance, no strain', () async {
    Map<String, dynamic> game(String id, int start) =>
        {'uuid': id, 'start_ts': start, 'end_ts': start + 105 * 60, 'kind': 'HOCKEY', 'source': 'watch.app'};
    final today = game('w1', now);
    final d = (await hsLoadWatchSession(
        FakeData([row('s', now - week)], gps: true), today, [today, game('w0', now - week)],
        find: (b) async => hsFindQuarters(b)))!;
    expect(d.fromWatch, isTrue);
    expect(d.figures.strain, isNull);
    expect(d.figures.coveragePct, greaterThan(89));
    expect(d.quarters, hasLength(4));
    expect(d.quarters.first.avg, closeTo(165, 3));
    expect(d.figures.zoneMin, isNotNull);
    expect(d.quarterMoves, hasLength(4));
    expect(d.earlier, hasLength(1));
    final other = (await hsLoadWatchSession(FakeData([]), {...today, 'source': 'x'}, const []))!;
    expect(other.figures.curve, isEmpty);
  });

  test('one question; a refusal reads nothing; two copies of a game are one', () async {
    Map<String, dynamic> game(String id, int start, [String source = 'watch.app']) =>
        {'uuid': id, 'start_ts': start, 'end_ts': start + 105 * 60, 'kind': 'HOCKEY', 'source': source};
    final today = game('copy', now, 'other.app');
    final all = [today, game('w1', now + 60), game('e1', now - week), game('e1b', now - week + 30, 'other.app')];
    final data = FakeData([]);
    final d = (await hsLoadWatchSession(data, today, all, find: (b) async => hsFindQuarters(b)))!;
    expect(data.asked, 1);
    expect(d.figures.curve, isNotEmpty, reason: 'taken from the copy that has it');
    expect(d.earlier, hasLength(1));
    final refused = FakeData([], allowed: false);
    final r = (await hsLoadWatchSession(refused, today, all))!;
    expect((refused.asked, refused.reads), (1, 0));
    expect(r.watchHrDenied, isTrue);
  });

  test('overlapping time is counted once', () {
    HsSession s(int from, int to) => HsSession(
        start: DateTime(2026, 12, 6, 10, from), end: DateTime(2026, 12, 6, 10, to), kind: 'hockey', from: HsFrom.strap);
    expect(hsTimeCovered([s(0, 50), s(10, 30), s(40, 55)]), const Duration(minutes: 55));
  });

  test('a scrap of strap time does not hide a watch game', () {
    HsSession s(int from, int to, HsFrom f) => HsSession(
        start: DateTime(2026, 12, 6, 10, from), end: DateTime(2026, 12, 6, 10, to), kind: 'hockey', from: f);
    final game = s(0, 50, HsFrom.watch);
    expect(hsMergeTimeline(server: [], pending: [], strap: [s(0, 5, HsFrom.strap)], watch: [game]), hasLength(2));
    expect(hsMergeTimeline(server: [], pending: [], strap: [s(0, 45, HsFrom.strap)], watch: [game]), hasLength(1));
  });

  test('readings are held for at most fifteen seconds', () {
    final s = hsPerSecond([(sec: 10, hr: 100), (sec: 12, hr: 110), (sec: 100, hr: 120)], 0, 200);
    expect(s.length, 2 + 15 + 1);
  });

  test('a partly covered session is not compared on heart rate', () async {
    final today = row('now', now);
    final data = FakeData(
      [today, row('h1', now - week), row('h2', now - 2 * week)],
      replies: {'now': reply(avg: 150), 'h1': reply(coverage: 20, avg: 100), 'h2': reply(avg: 140)},
    );
    final d = (await load(data, today))!;
    expect(d.compared, contains('average HR +10 (vs 1)'));
  });

  test('pruned heart rate: Edge\'s figures stay, quarters do not', () async {
    final today = row('now', now);
    final d = (await load(FakeData([today], rawKept: false), today))!;
    expect(d.fullHr, isFalse);
    expect(d.match, isNull);
    expect(d.figures.avg, 143);
    expect(d.figures.curve, isNotEmpty);
  });

  test('no reply: heart-rate figures unknown; strain still from the row', () async {
    final today = row('now', now);
    final d = (await load(FakeData([today], fail: true), today))!;
    expect(d.figures.zoneMin, isNull);
    expect(d.figures.avg, isNull);
    expect(d.figures.strain, 12);
    expect(d.compared, isEmpty);
  });

  test('quarters are looked for in hockey only; a live row gives nothing', () async {
    final walk = row('w', now, type: 'walking');
    expect((await load(FakeData([walk]), walk))!.match, isNull);
    expect(await load(FakeData([]), {...walk, 'status': 'live'}), isNull);
  });
}
