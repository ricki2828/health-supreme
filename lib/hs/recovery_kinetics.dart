// Recovery kinetics (display only): how fast the body absorbs hard work.
// HRR-60 itself is the analytics value already stored per bout (`hrr_bpm`,
// from `hrRecovery`); this file only compares it across time, and times the
// overnight HRV's return after a hard day. Pure Dart, no Flutter.
library;

import '../compute/strain_scale.dart' show oldStrainToNew;

/// A hard day: a session with strain at or above this (old 14 mapped onto the
/// new 0–21 strain scale).
final double kHardStrain = oldStrainToNew(14.0);

/// Median of the nights compared against; a rebound is the first night back
/// within this fraction of it.
const double kReboundFraction = 0.05;

/// Nights after a hard day the search runs; past it the session is not scored.
const int kReboundMaxNights = 5;

/// Recorded nights the pre-session baseline needs out of the 28 it reads.
const int kReboundBaselineMin = 14;

/// Scored sessions a summary needs on each side before it claims a number.
const int kReboundMinEvents = 3;

/// HRR-60 windows (days) and the days with a reading each needs.
const int kHrrRecentDays = 28;
const int kHrrBaseDays = 90;
const int kHrrRecentMin = 3;
const int kHrrBaseMin = 6;

/// A change in the median HRR-60 smaller than this (bpm) is steady.
const double kHrrMoveBpm = 3;

enum KineticsMove { faster, steady, slower }

class HrrTrend {
  const HrrTrend({
    this.recent,
    this.base,
    this.move,
    this.recentDays = 0,
    this.baseDays = 0,
  });
  final double? recent, base;
  final KineticsMove? move;
  final int recentDays, baseDays;
  double? get delta => recent == null || base == null ? null : recent! - base!;
}

/// Daily HRR-60 [slots] (bpm, oldest first, ending today, null = no bout that
/// day). Recent = the last [kHrrRecentDays]; base = the [kHrrBaseDays] before.
/// HRR is per bout and sparse, so each side is a MEDIAN over the days that have
/// a reading and needs a minimum of them: a week with one bout is not a trend.
HrrTrend hrrTrend(List<double?> slots) {
  final n = slots.length;
  final recent = <double>[], base = <double>[];
  for (var k = 0; k < n; k++) {
    final v = slots[k];
    if (v == null) continue;
    final back = n - 1 - k; // 0 = today
    if (back < kHrrRecentDays) {
      recent.add(v);
    } else if (back < kHrrRecentDays + kHrrBaseDays) {
      base.add(v);
    }
  }
  final r = recent.length >= kHrrRecentMin ? _median(recent) : null;
  final b = base.length >= kHrrBaseMin ? _median(base) : null;
  KineticsMove? move;
  if (r != null && b != null) {
    final d = r - b;
    move = d > kHrrMoveBpm
        ? KineticsMove.faster
        : d < -kHrrMoveBpm
        ? KineticsMove.slower
        : KineticsMove.steady;
  }
  return HrrTrend(
    recent: r,
    base: b,
    move: move,
    recentDays: recent.length,
    baseDays: base.length,
  );
}

double _median(List<double> v) {
  final w = [...v]..sort();
  final m = w.length ~/ 2;
  return w.length.isOdd ? w[m] : (w[m - 1] + w[m]) / 2;
}

/// One hard day's outcome. [nights] is the first night (1 = the night after
/// the hard day) whose HRV is back within [kReboundFraction] of the baseline;
/// null with [excluded] set when the session cannot be scored.
class ReboundEvent {
  const ReboundEvent({required this.day, this.nights, this.excluded});
  final int day;
  final int? nights;
  final String? excluded;
}

/// Each hard day in [hardDays] (slot indexes) against the overnight HRV
/// [hrv] (own nights, oldest first, ending today). The night in slot D is the
/// one that ENDS on morning D, so a session on day D first affects slot D+1.
List<ReboundEvent> reboundEvents(List<double?> hrv, Set<int> hardDays) {
  final n = hrv.length;
  final days = hardDays.where((d) => d >= 0 && d < n).toList()..sort();
  final out = <ReboundEvent>[];
  for (final d in days) {
    // The baseline: the 28 nights up to and including night d (which ends
    // before the session), never today's.
    final base = <double>[
      for (var k = d - 27; k <= d; k++)
        if (k >= 0 && hrv[k] != null) hrv[k]!,
    ];
    if (base.length < kReboundBaselineMin) {
      out.add(ReboundEvent(day: d, excluded: 'baseline too thin'));
      continue;
    }
    final floor = _median(base) * (1 - kReboundFraction);
    String? why;
    int? back;
    for (var k = 1; k <= kReboundMaxNights; k++) {
      final slot = d + k;
      if (slot >= n) {
        why = 'no night recorded after it yet';
        break;
      }
      // Another hard day before night d+k happened after session d and before
      // this night: it, not session d, is what the night recovers from.
      if (hardDays.any((h) => h > d && h < slot)) {
        why = 'another hard day before it rebounded';
        break;
      }
      final v = hrv[slot];
      if (v == null) {
        why = 'a night in between has no reading';
        break;
      }
      if (v >= floor) {
        back = k;
        break;
      }
    }
    if (back != null) {
      out.add(ReboundEvent(day: d, nights: back));
    } else {
      out.add(
        ReboundEvent(
          day: d,
          excluded: why ?? 'not back within $kReboundMaxNights nights',
        ),
      );
    }
  }
  return out;
}

class ReboundSummary {
  const ReboundSummary({
    this.recent,
    this.earlier,
    this.scored = 0,
    this.excluded = 0,
  });
  final double? recent, earlier;
  final int scored, excluded;
}

/// Median nights-to-rebound for hard days in the last 90 slots against the 90
/// before; each needs [kReboundMinEvents] scored events or it is null.
ReboundSummary reboundSummary(List<double?> hrv, Set<int> hardDays) {
  final n = hrv.length;
  final recent = <double>[], earlier = <double>[];
  var scored = 0, excluded = 0;
  for (final e in reboundEvents(hrv, hardDays)) {
    final back = n - 1 - e.day; // 0 = today
    if (back >= 2 * 90) continue;
    if (e.nights == null) {
      excluded++;
      continue;
    }
    scored++;
    (back < 90 ? recent : earlier).add(e.nights!.toDouble());
  }
  return ReboundSummary(
    recent: recent.length >= kReboundMinEvents ? _median(recent) : null,
    earlier: earlier.length >= kReboundMinEvents ? _median(earlier) : null,
    scored: scored,
    excluded: excluded,
  );
}
