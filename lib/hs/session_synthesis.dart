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


/// Under this cover a receiver refuses the record (same bar as the strain push).
const double kHsSynthesisMinCover = 0.8;

/// Seconds past the session end the stored heart rate must reach before the
/// recovery tail counts as settled: the +60 s sample, the +-3 s around it and
/// the 30 s hole `ana.hrRecovery` tolerates between them. Rounded up.
const int kHsSynthesisTailSec = 100;

/// The last stretch of the session the recovery peak is looked for in.
const int kHsHrrPeakSearchSec = 120;

/// Fewest worn samples that stretch must hold: half of it at 1 Hz. Less and the
/// peak is a guess about a minute nobody measured.
const int kHsHrrMinPeakSamples = 60;


/// What one session's stored heart rate adds to the strain figure.
class HsSynthesisFields {
  const HsSynthesisFields({this.avgHr, this.maxHr, this.zoneS, this.hrr60Bpm});

  /// Mean HR over the window, each sample weighted by the seconds it stands for.
  final int? avgHr;

  /// Spike-suppressed peak (5-sample median), never below [avgHr].
  final int? maxHr;

  /// Seconds in zones 1..5 by HS's own zone set; time below zone 1 is in none.
  final List<int>? zoneS;

  /// Peak (5-sample median, last [kHsHrrPeakSearchSec] s) minus HR 60 s later.
  final int? hrr60Bpm;
}

/// STUB (red first): refuses everything.
bool hsSynthesisPayloadValid(Map<String, Object?> p, {required int now}) => false;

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
}) =>
    null;

bool hsSynthesisTailSettled({required int? lastRecTs, required int end}) => false;

HsSynthesisFields hsSynthesisFields({
  required List<Map<String, dynamic>> rows,
  required int start,
  required int end,
  required ana.HeartRateZoneSet? zones,
  int? age,
}) =>
    const HsSynthesisFields();
