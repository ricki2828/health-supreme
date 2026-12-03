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
  final zones = zoneLower == null || zoneLower.length != 5 ? null : List<int>.filled(5, 0);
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
  return n == 0 ? const HsStats() : HsStats(avg: (sum / n).round(), peak: peak, zoneSecs: zones);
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

/// Fits the shape of a match (four equal quarters, two short breaks and a half
/// time) to the heart rate, keeping the placing where play stands furthest
/// above the breaks. Null when nothing stands out by [minContrast] bpm: a
/// training session, or too little heart rate to say.
HsMatch? hsFindQuarters(List<HsBeat> beats, {int minContrast = 12}) {
  if (beats.isEmpty) return null;
  final t0 = beats.first.sec;
  final bins = (beats.last.sec - t0) ~/ _step + 1;
  if (bins < 60 * 60 ~/ _step) return null;
  final sum = List<double>.filled(bins, 0), count = List<int>.filled(bins, 0);
  for (final b in beats) {
    final i = (b.sec - t0) ~/ _step;
    if (i < 0 || i >= bins) continue;
    sum[i] += b.hr;
    count[i]++;
  }
  // Prefix sums over the bins that have any heart rate.
  final value = List<double>.filled(bins + 1, 0);
  final have = List<int>.filled(bins + 1, 0);
  for (var i = 0; i < bins; i++) {
    value[i + 1] = value[i] + (count[i] == 0 ? 0 : sum[i] / count[i]);
    have[i + 1] = have[i] + (count[i] == 0 ? 0 : 1);
  }
  const perMin = 60 ~/ _step;
  double best = double.negativeInfinity;
  List<int>? at;
  for (var q = 15 * perMin; q <= 18 * perMin; q += perMin) {
    for (var b1 = perMin; b1 <= 4 * perMin; b1 += 2) {
      for (var half = 4 * perMin; half <= 12 * perMin; half += 2) {
        for (var b3 = perMin; b3 <= 4 * perMin; b3 += 2) {
          final length = 4 * q + b1 + half + b3;
          for (var s = 0; s + length <= bins; s++) {
            final q2 = s + q + b1, q3 = q2 + q + half, q4 = q3 + q + b3;
            var play = 0.0, playN = 0;
            for (final a in [s, q2, q3, q4]) {
              play += value[a + q] - value[a];
              playN += have[a + q] - have[a];
            }
            // Every quarter and break needs most of its heart rate.
            if (playN < 4 * q * 0.8) continue;
            final restV = value[q2] - value[s + q] + value[q3] - value[q2 + q] + value[q4] - value[q3 + q];
            final restN = have[q2] - have[s + q] + have[q3] - have[q2 + q] + have[q4] - have[q3 + q];
            if (restN < (b1 + half + b3) * 0.8) continue;
            final score = play / playN - restV / restN;
            if (score > best) {
              best = score;
              at = [s, q, q2, q3, q4];
            }
          }
        }
      }
    }
  }
  if (at == null || best < minContrast) return null;
  final q = at[1] * _step;
  final quarters = [
    for (final a in [at[0], at[2], at[3], at[4]]) HsPeriod(t0 + a * _step, t0 + a * _step + q),
  ];
  return HsMatch(quarters, contrast: best.round(), recoveryBpm: _recovery(beats, quarters));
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
  return falls.isEmpty ? null : (falls.reduce((a, b) => a + b) / falls.length).round();
}
