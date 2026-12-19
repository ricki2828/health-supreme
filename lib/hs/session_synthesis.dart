// What the band saw of a Run Supreme session, worked out from the stored 1 Hz
// heart rate and encoded for the `session_synthesis` push (contract:
// test/fixtures/session_synthesis_v1.json). Pure: no database, no channel.
//
// Strain and cover are NOT computed here. They are the figures the strain push
// already sent for the window (`sibling_strain_push.dart`, scored by the one
// `HsWindowScorer`), so the two pushes cannot disagree. This file adds what
// that one has no field for: average and peak HR, seconds in each zone, and
// heart-rate recovery. Every one of them is absent when it cannot be worked out.
library;

import 'package:openstrap_analytics/onehz.dart' as ana;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../compute/hr_max.dart' show cadenceAwareMaxHrAt, hrCeilingForAge, kHrFloorBpm, smoothedMaxHrAt;
import '../compute/inputs/garmin_inputs.dart' show kHrCadenceSec;
import '../compute/manual_session.dart' show sampleSpansSec;

/// Under this cover a receiver refuses the record (same bar as the strain push).
const double kHsSynthesisMinCover = 0.8;

/// Seconds past the session end the stored heart rate must reach before the
/// recovery tail counts as settled: the +60 s sample, the +-3 s around it and
/// the 30 s hole `ana.hrRecovery` tolerates between them. Rounded up.
const int kHsSynthesisTailSec = 100;

/// Seconds after the session end past which the final is sent whatever the
/// band's sync has or has not delivered (recovery then absent if it cannot be
/// measured): a final must not wait forever on a strap that never syncs, or on
/// a wearable or chest strap with no primary-band edge to read.
const int kHsSynthesisFinalCutoffSec = 900;

/// The last stretch of the session the recovery peak is looked for in.
const int kHsHrrPeakSearchSec = 120;

/// Fewest worn samples that stretch must hold: half of it at 1 Hz. Less and the
/// peak is a guess about a minute nobody measured.
const int kHsHrrMinPeakSamples = 60;

const int _kSkewSec = 300;
const int _kMaxWindowSec = 86400;
const int _kZoneSlackSec = 60;
final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');

/// What one session's stored heart rate adds to the strain figure.
class HsSynthesisFields {
  const HsSynthesisFields({this.avgHr, this.maxHr, this.zoneS, this.hrr60Bpm, this.lastRecTs});

  /// Newest `rec_ts` among the rows the read returned: the edge of THIS source's
  /// data for the window, whichever source (band, wearable, sensor) served it.
  final int? lastRecTs;

  /// Mean HR over the window, each sample weighted by the seconds it stands for.
  final int? avgHr;

  /// Spike-suppressed peak (5-sample median), never below [avgHr].
  final int? maxHr;

  /// Seconds in zones 1..5 by HS's own zone set; time below zone 1 is in none.
  final List<int>? zoneS;

  /// Peak (5-sample median, last [kHsHrrPeakSearchSec] s) minus HR 60 s later.
  final int? hrr60Bpm;
}

/// The contract's own checks, as the receiver runs them. The last gate before
/// anything is sent, and what the fixture test drives.
bool hsSynthesisPayloadValid(Map<String, Object?> p, {required int now}) {
  try {
    if (p['v'] is! int || p['v'] != 1) return false;
    // Run only: a Gym package never receives this.
    if (p['app'] != 'run') return false;
    final id = p['id'];
    if (id is! String || !_idPattern.hasMatch(id)) return false;
    final s = p['start_ts'], e = p['end_ts'], scored = p['scored_at'], sentAt = p['sent_at'];
    if (s is! int || e is! int || scored is! int || sentAt is! int) return false;
    if (s <= 0 || e <= s || e - s > _kMaxWindowSec) return false;
    if (scored <= 0 || sentAt <= 0) return false;
    final limit = now + _kSkewSec;
    if (s > limit || e > limit || scored > limit || sentAt > limit) return false;
    final strain = p['strain'], cover = p['covered'];
    if (strain is! double || !strain.isFinite || strain < 0 || strain > 21) return false;
    if (strain == 0 && strain.isNegative) return false;
    if (cover is! double || !cover.isFinite || cover < kHsSynthesisMinCover || cover > 1.0) return false;
    final avg = p['avg_hr'], max = p['max_hr'];
    if (avg != null && (avg is! int || avg < 30 || avg > 250)) return false;
    if (max != null && (max is! int || max < 30 || max > 250)) return false;
    if (avg is int && max is int && max < avg) return false;
    final zones = p['zone_s'];
    if (zones != null) {
      if (zones is! List || zones.length != 5) return false;
      var sum = 0;
      for (final z in zones) {
        if (z is! int || z < 0 || z > 86400) return false;
        sum += z;
      }
      if (sum > (e - s) + _kZoneSlackSec) return false;
    }
    final hrr = p['hrr60_bpm'];
    if (hrr != null && (hrr is! int || hrr < 0 || hrr > 120)) return false;
    final eta = p['recovery_eta_h'];
    if (eta != null && (eta is! int || eta < 0 || eta > 96)) return false;
    if (p['final'] is! bool) return false;
    return true;
  } catch (_) {
    return false;
  }
}

/// The extras for one session, or null when it must not be sent: a required
/// field out of range, cover under 80%, a bad id. An OPTIONAL field that is not
/// in range is left out (it is then "settling" or omitted at the receiver),
/// never clamped into a claim. [recoveryEtaH] is carried for the contract's
/// sake; HS has no stored source for it, so nothing passes it today.
Map<String, Object>? hsBuildSynthesisPayload({
  required String id,
  required int start,
  required int end,
  required double? strain,
  required double covered,
  required bool isFinal,
  required int scoredAt,
  required int now,
  int? avgHr,
  int? maxHr,
  List<int>? zoneS,
  int? hrr60Bpm,
  int? recoveryEtaH,
}) {
  if (strain == null || !strain.isFinite || !covered.isFinite) return null;
  if (covered < kHsSynthesisMinCover) return null;
  bool ok(int? v, int lo, int hi) => v != null && v >= lo && v <= hi;
  final avg = ok(avgHr, 30, 250) ? avgHr : null;
  var max = ok(maxHr, 30, 250) ? maxHr : null;
  // A peak under the mean cannot be: leave the peak out.
  if (avg != null && max != null && max < avg) max = null;
  final dur = end - start;
  List<int>? zones;
  if (zoneS != null && zoneS.length == 5) {
    var sum = 0, good = true;
    for (final z in zoneS) {
      if (z < 0 || z > 86400) good = false;
      sum += z;
    }
    if (good && sum <= dur + _kZoneSlackSec) zones = List<int>.unmodifiable(zoneS);
  }
  final p = <String, Object>{
    'v': 1,
    'app': 'run',
    'id': id,
    'start_ts': start,
    'end_ts': end,
    // -0.0 would read as a negative number.
    'strain': strain.clamp(0.0, 21.0) + 0.0,
    'covered': covered > 1.0 ? 1.0 : covered,
    'avg_hr': ?avg,
    'max_hr': ?max,
    'zone_s': ?zones,
    if (ok(hrr60Bpm, 0, 120)) 'hrr60_bpm': hrr60Bpm!,
    if (ok(recoveryEtaH, 0, 96)) 'recovery_eta_h': recoveryEtaH!,
    'final': isFinal,
    'scored_at': scoredAt > now ? now : scoredAt,
    'sent_at': now,
  };
  return hsSynthesisPayloadValid(p, now: now) ? p : null;
}

/// Whether the stored heart rate reaches far enough past [end] for the recovery
/// tail to be settled: either it is computable now or it never will be (a hole,
/// a strap taken off). [lastRecTs] is the newest second of the rows the window's
/// own read returned (not a primary-band edge, which a wearable has none of).
bool hsSynthesisTailSettled({required int? lastRecTs, required int end}) =>
    lastRecTs != null && lastRecTs >= end + kHsSynthesisTailSec;

/// Whether [now] is past the point where the final goes regardless.
bool hsSynthesisCutoffPassed({required int now, required int end}) => now >= end + kHsSynthesisFinalCutoffSec;

/// Everything the stored rows say about [start]..[end], from ONE read.
///
/// [rows] are `{rec_ts, hr, source?}` ascending, epoch seconds (what
/// `LocalDb.hrSamplesInRange` returns), and may run past [end] so recovery has
/// its tail. Rows outside the window never reach the average, peak or zones.
/// [zones] is HS's zone set (null: no zone split). [age] feeds the same
/// physiological reject the rest of HS uses for the peak.
HsSynthesisFields hsSynthesisFields({
  required List<Map<String, dynamic>> rows,
  required int start,
  required int end,
  required ana.HeartRateZoneSet? zones,
  int? age,
}) {
  if (end <= start) return const HsSynthesisFields();
  final ts = <int>[], hr = <int>[], caps = <int>[];
  for (final r in rows) {
    final t = (r['rec_ts'] as num?)?.toInt();
    final v = (r['hr'] as num?)?.toInt();
    if (t == null || v == null || v <= 0) continue;
    // Ascending only: a repeat or step back is a corrupt read, skipped.
    if (ts.isNotEmpty && t <= ts.last) continue;
    ts.add(t);
    hr.add(v);
    caps.add(kHrCadenceSec[r['source']] ?? 1);
  }
  // The window itself: [start, end], both ends, as the scorer reads it.
  final inWin = <int>[];
  for (var i = 0; i < ts.length; i++) {
    if (ts[i] >= start && ts[i] <= end) inWin.add(i);
  }
  if (inWin.isEmpty) return const HsSynthesisFields();
  final wTs = [for (final i in inWin) ts[i]];
  final wHr = [for (final i in inWin) hr[i]];
  final wCaps = [for (final i in inWin) caps[i]];
  final spans = sampleSpansSec(wTs, capsSec: wCaps, endSec: end);
  var covered = 0, weighted = 0;
  for (var i = 0; i < wHr.length; i++) {
    covered += spans[i];
    weighted += wHr[i] * spans[i];
  }
  final avg = covered > 0 ? (weighted / covered).round() : null;

  // The peak: a lone spike must not define it (5-sample median).
  // Each sample smoothed at its own source's cadence, as HS does elsewhere.
  var peak = cadenceAwareMaxHrAt(wHr, wCaps, age: age)?.$1;
  if (peak != null && avg != null && peak < avg) peak = avg;

  List<int>? zoneS;
  if (zones != null) {
    final secs = List<int>.filled(5, 0);
    for (var i = 0; i < wHr.length; i++) {
      final z = zones.zoneNumber(wHr[i].toDouble());
      if (z >= 1 && z <= 5) secs[z - 1] += spans[i];
    }
    zoneS = secs;
  }

  return HsSynthesisFields(
    avgHr: avg,
    maxHr: peak,
    zoneS: zoneS,
    hrr60Bpm: _hrr60Safe(ts, hr, end, age),
    lastRecTs: ts.isEmpty ? null : ts.last,
  );
}

/// Heart-rate recovery: the session's peak (5-sample median over its last
/// [kHsHrrPeakSearchSec] s) minus the HR 60 s after that peak, read by
/// `ana.hrRecovery` on the CLOCK (`tsSec`), which refuses a hole across the
/// target (a gap over 30 s) or no sample within 3 s of it. Null when the last
/// two minutes are under half covered, the tail is missing or gappy, HR did not
/// fall, or the drop is over 120. Never a guess, never clamped.
int? _hrr60Safe(List<int> ts, List<int> hr, int end, int? age) {
  try {
    return _hrr60(ts, hr, end, age);
  } catch (_) {
    return null;
  }
}

int? _hrr60(List<int> ts, List<int> hr, int end, int? age) {
  final lo = end - kHsHrrPeakSearchSec;
  final idx = <int>[];
  for (var i = 0; i < ts.length; i++) {
    if (ts[i] > lo && ts[i] <= end) idx.add(i);
  }
  if (idx.length < kHsHrrMinPeakSamples) return null;
  final cand = [for (final i in idx) hr[i]];
  final peak = smoothedMaxHrAt(cand, age: age);
  if (peak == null) return null;
  // The smoother names the FIRST of equal peaks; recovery runs from the LAST
  // one, where the effort ended (a runner who holds a plateau and stops).
  final peakAt = idx[hsLastPeakAt(cand, peak.$1, peak.$2, age: age)];
  final peakTs = ts[peakAt];
  // 40 s before the peak (hrRecovery's own 30 s peak window, with margin) to
  // 120 s after it (the +60 s sample, +-3 s, and the 30 s hole it tolerates).
  final tail = <int>[];
  for (var i = 0; i < ts.length; i++) {
    if (ts[i] >= peakTs - 40 && ts[i] <= peakTs + 120) tail.add(i);
  }
  final at = tail.indexOf(peakAt);
  if (at < 0) return null;
  final m = ana.hrRecovery(
    [for (final i in tail) hr[i]],
    endIndex: at,
    recoverySec: 60,
    tsSec: [for (final i in tail) ts[i]],
  );
  if (!m.present) return null;
  final drop = peak.$1 - m.value!.hrAt60s;
  if (!drop.isFinite || drop <= 0 || drop > 120) return null;
  return drop.round();
}

/// The last index whose 5-sample median is [value] (the smoothed peak), else
/// [first]. The same physiological reject as `smoothedMaxHrAt` (under the floor
/// or over the age ceiling is dropped first), then the same 5-sample window, so
/// an artefact cannot pull the anchor away from the real peak.
@visibleForTesting
int hsLastPeakAt(List<int> hr, int value, int first, {int? age}) {
  final ceil = hrCeilingForAge(age);
  final vals = <int>[], src = <int>[];
  for (var i = 0; i < hr.length; i++) {
    if (hr[i] >= kHrFloorBpm && hr[i] <= ceil) {
      vals.add(hr[i]);
      src.add(i);
    }
  }
  for (var c = vals.length - 3; c >= 2; c--) {
    final w = vals.sublist(c - 2, c + 3)..sort();
    if (w[2] == value) return src[c];
  }
  return first;
}
