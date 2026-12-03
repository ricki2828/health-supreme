// Gathers one session's numbers from Edge's own session reply (which keeps a
// frozen trace once the raw heart rate is pruned), with the same figures for
// earlier sessions of its kind. Nothing is sent.
//
// Asking Edge for a session can rescore it and store the result, exactly as
// opening Edge's own workout screen does.
library;

import 'package:flutter/foundation.dart';

import '../data/db.dart';
import 'match.dart';
import 'route.dart';
import 'timeline.dart';
import 'watch_route.dart';

Future<List<Map<String, dynamic>>> hsImportedWorkouts() => LocalDb.importedWorkouts(limit: 1 << 30);

/// How many earlier sessions of the same kind are compared with.
const int kHsCompareWith = 4;

/// Share of a session that needs heart rate before its figures are compared.
const int kHsMinCoveragePct = 90;

abstract interface class HsSessionData {
  /// Edge `sessions` rows starting within [from, to), epoch seconds.
  Future<List<Map<String, dynamic>>> sessions(int from, int to);

  /// Raw heart rate; kept by Edge for a few days only.
  Future<List<HsBeat>> beats(int from, int to);

  /// Edge's `getWorkout` reply.
  Future<Map<String, dynamic>> workout(String id);

  /// GPS fixes for the session, in time order; empty without a route, null
  /// when the user did not share it.
  Future<List<HsFix>?> route(int from, int to);
}

class HsLocalSessionData implements HsSessionData {
  const HsLocalSessionData(this.reply, {this.onScreen});
  final Future<Map<String, dynamic>> Function(String id) reply;
  final bool Function()? onScreen;

  @override
  Future<List<Map<String, dynamic>>> sessions(int from, int to) => LocalDb.sessionsInRange(from, to);

  @override
  Future<List<HsBeat>> beats(int from, int to) async => [
        for (final r in await LocalDb.hrSamplesInRange(from, to))
          (sec: (r['rec_ts'] as num).toInt(), hr: (r['hr'] as num).toInt()),
      ];

  @override
  Future<Map<String, dynamic>> workout(String id) => reply(id);

  @override
  Future<List<HsFix>?> route(int from, int to) async =>
      HsWatchRoutes(await hsRouteDir(), imports: hsImportedWorkouts).forSession(from, to, mayAsk: onScreen);
}

/// What Edge says about one session; any part may be unknown.
class HsFigures {
  const HsFigures({this.strain, this.avg, this.peak, this.zoneMin, this.zoneLower, this.coveragePct, this.curve = const []});

  final double? strain;
  final int? avg, peak, coveragePct;

  /// Minutes in zones 1..5, and each zone's lower bpm.
  final List<double>? zoneMin;
  final List<int>? zoneLower;

  /// One point a minute.
  final List<HsBeat> curve;

  /// Enough of the session to compare it with another.
  bool get comparable => (coveragePct ?? 0) >= kHsMinCoveragePct;

  /// Share of the zoned time spent in zones 4 and 5.
  double? get z45Pct {
    final z = zoneMin, s = coveragePct;
    if (z == null || s == null) return null;
    final total = z.fold<double>(0, (a, b) => a + b);
    return total == 0 ? 0 : 100 * (z[3] + z[4]) / total;
  }

  static HsFigures from(Map<String, dynamic> row, Map<String, dynamic> reply) {
    num? n(Object? v) => v is num && v.isFinite ? v : null;
    final bands = reply['zone_bands'];
    final zoned = bands is List && bands.length == 5 && bands.every((b) => b is Map && b['lo'] is num && b['min'] is num);
    final hr = reply['hr'];
    return HsFigures(
      strain: (n(reply['strain']) ?? n(row['strain']))?.toDouble(),
      avg: n(reply['avg_hr'])?.round(),
      peak: n(reply['max_hr'])?.round(),
      coveragePct: n(reply['trace_coverage_pct'])?.round(),
      zoneMin: zoned ? [for (final b in bands) ((b as Map)['min'] as num).toDouble()] : null,
      zoneLower: zoned ? [for (final b in bands) ((b as Map)['lo'] as num).toInt()] : null,
      curve: [
        if (hr is List)
          for (final p in hr)
            if (p is Map && p['t'] is num && p['v'] is num)
              (sec: (p['t'] as num).toInt(), hr: (p['v'] as num).toInt()),
      ],
    );
  }
}

class HsSessionDetail {
  const HsSessionDetail({
    required this.kind,
    required this.start,
    required this.end,
    required this.figures,
    this.fullHr = false,
    this.tooLong = false,
    this.match,
    this.quarters = const [],
    this.move,
    this.routeDeclined = false,
    this.quarterMoves = const [],
    this.earlier = const [],
  });

  final String kind;
  final DateTime start, end;
  final HsFigures figures;

  /// The raw heart rate still covers the session, so quarters could be sought.
  final bool fullHr;

  /// Too long for the quarter search to run.
  final bool tooLong;

  /// Hockey only, and only when four quarters stand out.
  final HsMatch? match;
  final List<HsStats> quarters;

  /// From the GPS route: the whole session, and each quarter. Null without one.
  final HsMove? move;
  final bool routeDeclined;
  final List<HsMove> quarterMoves;

  /// Up to [kHsCompareWith] earlier sessions of this kind.
  final List<HsFigures> earlier;

  /// 'strain 2nd highest', 'average HR +6', ... against [earlier]. Heart-rate
  /// figures only where both sides have nearly all of it.
  List<String> get compared {
    final out = <String>[];
    final mine = figures.strain;
    final strains = [for (final e in earlier) ?e.strain];
    if (mine != null && strains.isNotEmpty) {
      final above = strains.where((s) => s > mine).length, below = strains.where((s) => s < mine).length;
      const places = ['', '2nd ', '3rd ', '4th '];
      out.add(above == 0 && below == 0
          ? 'strain as usual'
          : below == 0
              ? 'strain lowest'
              : 'strain ${places[above]}highest');
    }
    void change(String name, num? now, List<num> theirs, String unit) {
      if (!figures.comparable || now == null || theirs.isEmpty) return;
      final d = (now - theirs.reduce((a, b) => a + b) / theirs.length).round();
      final of = theirs.length < strains.length ? ' (vs ${theirs.length})' : '';
      out.add(d == 0 ? '$name as usual$of' : '$name ${d > 0 ? '+' : '−'}${d.abs()}$unit$of');
    }

    final full = earlier.where((e) => e.comparable);
    change('average HR', figures.avg, [for (final e in full) ?e.avg], '');
    change('zone 4-5 share', figures.z45Pct, [for (final e in full) ?e.z45Pct], ' pts');
    return out;
  }
}

/// Off the UI thread: the search is a few million sums.
Future<HsMatch?> _search(List<HsBeat> beats) => compute(hsFindQuarters, beats);

/// Null when [row] is not a finished session.
Future<HsSessionDetail?> hsLoadSession(
  HsSessionData data,
  Map<String, dynamic> row, {
  Future<HsMatch?> Function(List<HsBeat>) find = _search,
}) async {
  final session = hsStrapSession(row);
  final start = row['start_ts'], end = row['end_ts'];
  if (session == null || start is! int || end is! int) return null;
  Future<HsFigures> figuresOf(Map<String, dynamic> r) async {
    try {
      return HsFigures.from(r, await data.workout('${r['id']}'));
    } catch (_) {
      return HsFigures.from(r, const {}); // heart-rate figures show as unknown
    }
  }

  final figures = await figuresOf(row);
  var fullHr = false, tooLong = false;
  HsMatch? match;
  var quarters = const <HsStats>[];
  if (session.kind == 'hockey') {
    final beats = await data.beats(start, end);
    fullHr = beats.length >= (end - start) * kHsMinCoveragePct / 100;
    tooLong = beats.isNotEmpty && beats.last.sec - beats.first.sec > kHsMaxSearchSec;
    if (fullHr) match = await find(beats);
    quarters = [
      for (final p in match?.quarters ?? const <HsPeriod>[])
        hsStats(beats.where((b) => b.sec >= p.start && b.sec < p.end), figures.zoneLower),
    ];
  }
  final shared = await data.route(start, end);
  // Only the session's own time, whatever the watch recorded around it.
  final fixes = [for (final f in shared ?? const <HsFix>[]) if (f.ms >= start * 1000 && f.ms < end * 1000) f];
  final moves = [
    if (fixes.isNotEmpty)
      for (final p in match?.quarters ?? const <HsPeriod>[])
        hsMove(fixes, fromMs: p.start * 1000, toMs: p.end * 1000),
  ];
  // Unrelated activities share 'other': there, the same Edge type only.
  bool alike(Map<String, dynamic> r) {
    final s = hsStrapSession(r);
    return s != null && s.kind == session.kind && r['id'] != row['id'] && (s.kind != 'other' || r['type'] == row['type']);
  }

  final before = [for (final r in await data.sessions(start - 120 * 86400, start)) if (alike(r)) r]
    ..sort((a, b) => (b['start_ts'] as int).compareTo(a['start_ts'] as int));
  return HsSessionDetail(
    kind: session.kind,
    start: session.start,
    end: session.end,
    figures: figures,
    fullHr: fullHr,
    tooLong: tooLong,
    match: match,
    quarters: quarters,
    move: fixes.isEmpty ? null : hsMove(fixes),
    routeDeclined: shared == null,
    quarterMoves: moves,
    earlier: [for (final r in before.take(kHsCompareWith)) await figuresOf(r)],
  );
}
