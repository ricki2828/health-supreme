// What a session's heart rate says about it: zones, peaks, and for hockey where
// the four quarters most likely were. Pure; nothing is stored or sent.
library;

import 'dart:math' as math;

/// One heart-rate reading: epoch seconds and bpm.
typedef HsBeat = ({int sec, int hr});

class HsStats {
  const HsStats({this.avg, this.peak, this.zoneSecs});
  final int? avg, peak;

  /// Seconds in zones 1..5; null when the zones are not known.
  final List<int>? zoneSecs;

  int? get z45Sec => zoneSecs == null ? null : zoneSecs![3] + zoneSecs![4];
}

/// [zoneLower] is the lower bpm of zones 1..5, or null.
HsStats hsStats(Iterable<HsBeat> beats, List<int>? zoneLower) {
  var n = 0, sum = 0, peak = 0;
  final zones = zoneLower == null || zoneLower.length != 5
      ? null
      : List<int>.filled(5, 0);
  for (final b in beats) {
    n++;
    sum += b.hr;
    if (b.hr > peak) peak = b.hr;
    if (zones != null) {
      for (var z = 4; z >= 0; z--) {
        if (b.hr >= zoneLower![z]) {
          zones[z]++;
          break;
        }
      }
    }
  }
  return n == 0
      ? const HsStats()
      : HsStats(avg: (sum / n).round(), peak: peak, zoneSecs: zones);
}

class HsPeriod {
  const HsPeriod(this.start, this.end);

  /// Epoch seconds, end exclusive.
  final int start, end;
}

class HsMatch {
  const HsMatch(this.quarters, {required this.contrast, this.recoveryBpm});

  final List<HsPeriod> quarters;

  /// Average bpm in the quarters less that in the three breaks.
  final int contrast;

  /// Average fall from a quarter's last half minute to the low of its break.
  final int? recoveryBpm;
}

const int _step = 15;
const int _perMin = 60 ~/ _step;

/// How far below the quarters either side of it a break has to sit.
const int _dip = 12;

/// Longest session searched: past this it is a forgotten stop, not a match.
const int kHsMaxSearchSec = 4 * 3600;

/// Fits the shape of a match (four equal quarters, two short breaks and a half
/// time of at least five minutes) to the heart rate. A placing counts only if
/// every part has most of its heart rate, every break is clearly below the
/// quarters beside it, half time stays low throughout and every quarter is
/// mostly work. Of those, the one where play stands furthest above the breaks
/// wins. Null when none does by [minContrast] bpm: a training session, rolling
/// rests, or too little heart rate to say.
HsMatch? hsFindQuarters(List<HsBeat> beats, {int minContrast = 15}) {
  if (beats.isEmpty) return null;
  final t0 = beats.first.sec;
  if (beats.last.sec - t0 > kHsMaxSearchSec) return null;
  final bins = (beats.last.sec - t0) ~/ _step + 1;
  if (bins < 60 * _perMin) return null;
  final sum = List<double>.filled(bins, 0), count = List<int>.filled(bins, 0);
  for (final b in beats) {
    final i = (b.sec - t0) ~/ _step;
    if (i < 0 || i >= bins) continue;
    sum[i] += b.hr;
    count[i]++;
  }
  final mean = [
    for (var i = 0; i < bins; i++) count[i] == 0 ? null : sum[i] / count[i],
  ];
  // Prefix sums over the bins that have any heart rate.
  final value = List<double>.filled(bins + 1, 0);
  final have = List<int>.filled(bins + 1, 0);
  for (var i = 0; i < bins; i++) {
    value[i + 1] = value[i] + (mean[i] ?? 0);
    have[i + 1] = have[i] + (mean[i] == null ? 0 : 1);
  }
  // Average of [from, to), or null with under 80% of it.
  double? part(int from, int to) {
    final n = have[to] - have[from];
    return n < (to - from) * 0.8 ? null : (value[to] - value[from]) / n;
  }

  bool holds(int s, int q, int q2, int q3, int q4, double rest) {
    final quarters = [
      part(s, s + q),
      part(q2, q2 + q),
      part(q3, q3 + q),
      part(q4, q4 + q),
    ];
    final breaks = [part(s + q, q2), part(q2 + q, q3), part(q3 + q, q4)];
    if (quarters.contains(null) || breaks.contains(null)) return false;
    for (var i = 0; i < 3; i++) {
      if (breaks[i]! > math.min(quarters[i]!, quarters[i + 1]!) - _dip)
        return false;
    }
    // Half time, less the minute either side, never climbs back to play.
    final ceiling = math.min(quarters[1]!, quarters[2]!) - _dip;
    for (var i = q2 + q + _perMin; i < q3 - _perMin; i++) {
      if (mean[i] != null && mean[i]! > ceiling) return false;
    }
    for (final a in [s, q2, q3, q4]) {
      var work = 0, seen = 0;
      for (var i = a; i < a + q; i++) {
        if (mean[i] == null) continue;
        seen++;
        if (mean[i]! > rest + _dip) work++;
      }
      if (work < seen * 0.75) return false;
    }
    return true;
  }

  var best = minContrast.toDouble();
  List<int>? at;
  for (var q = 15 * _perMin; q <= 18 * _perMin; q += _perMin) {
    for (var b1 = _perMin; b1 <= 4 * _perMin; b1 += 2) {
      for (var half = 5 * _perMin; half <= 12 * _perMin; half += 2) {
        for (var b3 = _perMin; b3 <= 4 * _perMin; b3 += 2) {
          final length = 4 * q + b1 + half + b3;
          for (var s = 0; s + length <= bins; s++) {
            final q2 = s + q + b1, q3 = q2 + q + half, q4 = q3 + q + b3;
            final playN =
                have[s + q] -
                have[s] +
                have[q2 + q] -
                have[q2] +
                have[q3 + q] -
                have[q3] +
                have[q4 + q] -
                have[q4];
            final restN =
                have[q2] -
                have[s + q] +
                have[q3] -
                have[q2 + q] +
                have[q4] -
                have[q3 + q];
            if (playN == 0 || restN == 0) continue;
            final play =
                value[s + q] -
                value[s] +
                value[q2 + q] -
                value[q2] +
                value[q3 + q] -
                value[q3] +
                value[q4 + q] -
                value[q4];
            final restV =
                value[q2] -
                value[s + q] +
                value[q3] -
                value[q2 + q] +
                value[q4] -
                value[q3 + q];
            final rest = restV / restN, score = play / playN - rest;
            // The costly checks only for a placing that would win.
            if (score < best || !holds(s, q, q2, q3, q4, rest)) continue;
            best = score;
            at = [s, q, q2, q3, q4];
          }
        }
      }
    }
  }
  if (at == null) return null;
  final q = at[1] * _step;
  final quarters = [
    for (final a in [at[0], at[2], at[3], at[4]])
      HsPeriod(t0 + a * _step, t0 + a * _step + q),
  ];
  return HsMatch(
    quarters,
    contrast: best.round(),
    recoveryBpm: _recovery(beats, quarters),
  );
}

int? _recovery(List<HsBeat> beats, List<HsPeriod> quarters) {
  final falls = <double>[];
  for (var i = 0; i < 3; i++) {
    final end = quarters[i].end, next = quarters[i + 1].start;
    var sum = 0, n = 0, low = 1 << 30;
    for (final b in beats) {
      if (b.sec >= end - 30 && b.sec < end) {
        sum += b.hr;
        n++;
      } else if (b.sec >= end && b.sec < next) {
        low = math.min(low, b.hr);
      }
    }
    if (n > 0 && low < 1 << 30) falls.add(sum / n - low);
  }
  return falls.isEmpty
      ? null
      : (falls.reduce((a, b) => a + b) / falls.length).round();
}
