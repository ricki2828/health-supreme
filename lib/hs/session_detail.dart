// Gathers one session's numbers from what Edge stored, with the same figures for
// earlier sessions of its kind. Read-only; nothing is sent.
library;

import '../data/db.dart';
import 'match.dart';
import 'timeline.dart';

/// How many earlier sessions of the same kind are compared with.
const int kHsCompareWith = 4;

abstract interface class HsSessionData {
  /// Edge `sessions` rows starting within [from, to), epoch seconds.
  Future<List<Map<String, dynamic>>> sessions(int from, int to);
  Future<List<HsBeat>> beats(int from, int to);

  /// Lower bpm of zones 1..5 as Edge sets them for this session, or null.
  Future<List<int>?> zoneLower(String sessionId);
}

class HsLocalSessionData implements HsSessionData {
  const HsLocalSessionData(this.workout);

  /// Edge's own session reply (`repo.getWorkout`), for its zone set.
  final Future<Map<String, dynamic>> Function(String id) workout;

  @override
  Future<List<Map<String, dynamic>>> sessions(int from, int to) => LocalDb.sessionsInRange(from, to);

  @override
  Future<List<HsBeat>> beats(int from, int to) async => [
        for (final r in await LocalDb.hrSamplesInRange(from, to))
          (sec: (r['rec_ts'] as num).toInt(), hr: (r['hr'] as num).toInt()),
      ];

  @override
  Future<List<int>?> zoneLower(String sessionId) async {
    final bands = (await workout(sessionId))['zone_bands'];
    if (bands is! List || bands.length != 5) return null;
    return [for (final b in bands) ((b as Map)['lo'] as num).toInt()];
  }
}

class HsSessionDetail {
  const HsSessionDetail({
    required this.kind,
    required this.start,
    required this.end,
    required this.stats,
    required this.beats,
    this.strain,
    this.match,
    this.quarters = const [],
    this.earlier = const [],
  });

  final String kind;
  final DateTime start, end;
  final double? strain;
  final HsStats stats;
  final List<HsBeat> beats;

  /// Hockey only, and only when four quarters stand out.
  final HsMatch? match;
  final List<HsStats> quarters;

  /// Strain and stats of up to [kHsCompareWith] earlier sessions of this kind.
  final List<({double? strain, HsStats stats})> earlier;

  /// 'strain 2nd highest', 'average HR +6', ... against [earlier].
  List<String> get compared {
    final out = <String>[];
    final strains = [for (final e in earlier) ?e.strain];
    if (strain != null && strains.isNotEmpty) {
      final rank = strains.where((s) => s > strain!).length + 1;
      const places = ['highest', '2nd highest', '3rd highest', '4th highest', 'lowest'];
      out.add('strain ${rank > strains.length ? 'lowest' : places[rank - 1]}');
    }
    void change(String name, int? mine, List<int> theirs, String unit) {
      if (mine == null || theirs.isEmpty) return;
      final d = mine - (theirs.reduce((a, b) => a + b) / theirs.length).round();
      out.add(d == 0 ? '$name as usual' : '$name ${d > 0 ? '+' : '−'}${d.abs()}$unit');
    }

    change('average HR', stats.avg, [for (final e in earlier) ?e.stats.avg], '');
    final z = stats.z45Sec;
    change('zone 4-5', z == null ? null : (z / 60).round(),
        [for (final e in earlier) if (e.stats.z45Sec case final s?) (s / 60).round()], ' min');
    return out;
  }
}

double? _strain(Map<String, dynamic> row) => row['strain'] is num ? (row['strain'] as num).toDouble() : null;

/// Null when [row] is not a finished session.
Future<HsSessionDetail?> hsLoadSession(HsSessionData data, Map<String, dynamic> row) async {
  final session = hsStrapSession(row);
  final start = row['start_ts'], end = row['end_ts'];
  if (session == null || start is! int || end is! int) return null;
  Future<List<int>?> zonesOf(Map<String, dynamic> r) async {
    try {
      return await data.zoneLower('${r['id']}');
    } catch (_) {
      return null; // zones then show as unknown
    }
  }

  final zones = await zonesOf(row);
  final beats = await data.beats(start, end);
  final match = session.kind == 'hockey' ? hsFindQuarters(beats) : null;
  final before = [
    for (final r in await data.sessions(start - 120 * 86400, start))
      if (hsStrapSession(r) case final s? when s.kind == session.kind && r['id'] != row['id']) r,
  ]..sort((a, b) => (b['start_ts'] as int).compareTo(a['start_ts'] as int));
  final earlier = <({double? strain, HsStats stats})>[];
  for (final r in before.take(kHsCompareWith)) {
    final theirs = await data.beats(r['start_ts'] as int, r['end_ts'] as int);
    earlier.add((strain: _strain(r), stats: hsStats(theirs, await zonesOf(r))));
  }
  return HsSessionDetail(
    kind: session.kind,
    start: session.start,
    end: session.end,
    strain: _strain(row),
    stats: hsStats(beats, zones),
    beats: beats,
    match: match,
    quarters: [
      for (final p in match?.quarters ?? const <HsPeriod>[])
        hsStats(beats.where((b) => b.sec >= p.start && b.sec < p.end), zones),
    ],
    earlier: earlier,
  );
}
