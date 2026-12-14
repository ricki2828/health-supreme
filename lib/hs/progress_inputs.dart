// Turns stored daily series into Progress inputs (pure Dart, no I/O).
//
// Every series is DENSE: one slot per calendar day, oldest first, ending today,
// null where nothing was recorded. A missing day is never treated as zero.
library;

import '../ui2/trend.dart' show UsualRange;
import 'progress_score.dart';

/// Daily series the hub already stores, plus your own usual ranges.
class HsProgressSeries {
  const HsProgressSeries({
    this.recovery = const [],
    this.strain = const [],
    this.rhr = const [],
    this.hrv = const [],
    this.sleepMin = const [],
    this.rhrBand,
    this.hrvBand,
    this.failed = const {},
  });

  /// Keys whose read failed: empty is not "nothing recorded" for these.
  final Set<String> failed;

  /// Recovery 0-100, day strain 0-21, resting HR bpm, HRV ms, time asleep min.
  final List<double?> recovery, strain, rhr, hrv, sleepMin;
  final UsualRange? rhrBand, hrvBand;

  /// Only the newest [n] slots: the window the rule and the score read, however
  /// much more history was fetched for a past day.
  HsProgressSeries lastDays(int n) {
    List<double?> tail(List<double?> v) =>
        v.length <= n ? v : v.sublist(v.length - n);
    return HsProgressSeries(
      recovery: tail(recovery),
      strain: tail(strain),
      rhr: tail(rhr),
      hrv: tail(hrv),
      sleepMin: tail(sleepMin),
      rhrBand: rhrBand,
      hrvBand: hrvBand,
      failed: failed,
    );
  }

  /// This read, but a key that failed this time keeps what [old] had for it
  /// (list and band): one bad read must not blank a tile that was good.
  ///
  /// [daysPassed] is how many calendar days the old read is behind this one:
  /// its lists end on an earlier day, so each is padded with one empty slot per
  /// day passed, or yesterday's value would show as today's.
  HsProgressSeries keepingFailed(
    HsProgressSeries? older, {
    int daysPassed = 0,
  }) {
    if (older == null || failed.isEmpty) return this;
    final old = older.padded(daysPassed);
    List<double?> olderOf(String k) => switch (k) {
      'readiness' => old.recovery,
      'strain' => old.strain,
      'resting_hr' => old.rhr,
      'hrv' => old.hrv,
      _ => old.sleepMin,
    };
    // An older list of empty slots is nothing to keep: the key stays failed.
    bool keep(String k) =>
        failed.contains(k) && olderOf(k).any((v) => v != null);
    return HsProgressSeries(
      recovery: keep('readiness') ? old.recovery : recovery,
      strain: keep('strain') ? old.strain : strain,
      rhr: keep('resting_hr') ? old.rhr : rhr,
      hrv: keep('hrv') ? old.hrv : hrv,
      sleepMin: keep('sleep') ? old.sleepMin : sleepMin,
      rhrBand: keep('resting_hr') ? old.rhrBand : rhrBand,
      hrvBand: keep('hrv') ? old.hrvBand : hrvBand,
      // Still failed only where there is nothing older to show.
      failed: {
        for (final k in failed)
          if (!keep(k)) k,
      },
    );
  }

  /// This read seen [days] calendar days later: one empty slot for each, so
  /// the lists end on the later day.
  HsProgressSeries padded(int days) {
    if (days <= 0) return this;
    List<double?> pad(List<double?> v) =>
        v.isEmpty ? v : [...v, ...List<double?>.filled(days, null)];
    return HsProgressSeries(
      recovery: pad(recovery),
      strain: pad(strain),
      rhr: pad(rhr),
      hrv: pad(hrv),
      sleepMin: pad(sleepMin),
      rhrBand: rhrBand,
      hrvBand: hrvBand,
      failed: failed,
    );
  }

  /// The same history as it stood [back] days ago: every slot after that day
  /// dropped. The stored usual bands are today's, so a past day works its own
  /// out from what it had.
  HsProgressSeries endingBack(int back) {
    if (back <= 0) return this;
    List<double?> cut(List<double?> v) =>
        v.length <= back ? const [] : v.sublist(0, v.length - back);
    return HsProgressSeries(
      recovery: cut(recovery),
      strain: cut(strain),
      rhr: cut(rhr),
      hrv: cut(hrv),
      sleepMin: cut(sleepMin),
      failed: failed,
    );
  }
}

/// Present values in the [days] slots ending [back] days before the newest.
List<double> hsWindow(List<double?> s, int back, int days) {
  final end = s.length - 1 - back;
  if (end < 0) return const [];
  final out = <double>[];
  for (var i = end; i > end - days && i >= 0; i--) {
    final v = s[i];
    if (v != null && v.isFinite) out.add(v);
  }
  return out;
}

double _mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;

/// Fewest days of the last 7 that count as "this week" for Load, and for a
/// health reading.
const int kProgressMinWeekDays = 4, kProgressMinReadingDays = 3;

/// 7 days of strain per week, from the days that have a value (a day with no
/// strap is not a zero-strain day): the mean of the present days times 7.
/// Null under [kProgressMinWeekDays] present days.
double? hsWeeklyStrain(List<double?> strain, int back) {
  final w = hsWindow(strain, back, 7);
  return w.length < kProgressMinWeekDays ? null : _mean(w) * 7;
}

/// Your own usual weekly strain from the last 28 days. Null under
/// [kProgressLoadMinDays] present days.
double? hsUsualWeeklyStrain(List<double?> strain, int back) {
  final w = hsWindow(strain, back, 28);
  return w.length < kProgressLoadMinDays ? null : _mean(w) * 7;
}

/// Progress as it stood [back] days ago (0 = today). Today's band is used for
/// the past too, since the stored bands are not dated.
HsProgress hsProgressAt(
  HsProgressSeries s,
  int back, {
  HsProgressWeights weights = const HsProgressWeights(),
}) {
  final rec = back < s.recovery.length
      ? s.recovery[s.recovery.length - 1 - back]
      : null;
  // Strain builds up through a day, so Load reads the days before that one.
  final usual = hsUsualWeeklyStrain(s.strain, back + 1);
  final presentDays = hsWindow(s.strain, back + 1, 28).length;
  final load = hsLoadPart(
    hsWeeklyStrain(s.strain, back + 1),
    usual,
    presentDays,
  );

  HsBandReading? reading(List<double?> v, UsualRange? band) {
    final w = hsWindow(v, back, 7);
    if (band == null || w.length < kProgressMinReadingDays) return null;
    return (value: _mean(w), lo: band.lo, hi: band.hi);
  }

  final sleep = hsWindow(s.sleepMin, back, 7);
  final health = hsHealthPart(
    restingHr: reading(s.rhr, s.rhrBand),
    hrv: reading(s.hrv, s.hrvBand),
    sleepHours7: sleep.length < kProgressMinWeekDays ? null : _mean(sleep) / 60,
    // Bedtime is not a stored series yet, so regularity is not scored.
  );
  return hsProgress(
    recovery: hsRecoveryPart(rec),
    load: load,
    health: health,
    weights: weights,
  );
}
