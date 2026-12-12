// Which detected efforts Health asks about, and how loudly (card
// b_1d1ebb8ecc80, H2). Pure: facts in, verdicts out. Every threshold is a
// named constant here and nowhere else, because they are first guesses (Neon's
// design review) to be tuned on the owner's own data, on the phone. The
// in-app "why this was shown / hidden" list prints each check's result.
library;

import '../models/activity_suggestion.dart';

/// Seconds of a bout that must have heart rate, as a share of the bout, for
/// the signal check to pass.
const double kSugSignalPass = 0.80;

/// Below this share of heart-rate cover a bout is dropped outright: the
/// 04:00 "Other · No reading" ghosts.
const double kSugSignalDrop = 0.50;

/// Minutes for the duration check to pass.
const int kSugMinPassMin = 18;

/// Shorter than this a bout is dropped outright.
const int kSugMinDropMin = 12;

/// A second counts as elevated at resting HR + this many bpm...
const int kSugRhrPlusBpm = 45;

/// ...or at this share of max HR, whichever is lower.
const double kSugMaxHrShare = 0.65;

/// Share of the measured seconds that must be elevated for the HR check.
const double kSugElevatedPass = 0.70;

/// Elevated share for half credit on the HR check.
const double kSugElevatedHalf = 0.50;

/// Active hours, local: a bout starting outside them gets
/// [kSugOffHoursCredit] on the time check, never a hard drop, so a perfect
/// early run can still be strong.
const int kSugActiveFromHour = 6;
const int kSugActiveToHour = 22;
const double kSugOffHoursCredit = 0.5;

/// "Not a workout" on this many different days (the bouts' local start days),
/// within [kSugRoutineWindowMin] of each other, teaches a time of day. One
/// dismissal teaches nothing.
const int kSugRoutineMinDays = 2;

/// A bout starting within this many minutes (time of day) of a learned time
/// fails the time check: it can still show as a "Maybe", never notifies.
const int kSugRoutineWindowMin = 30;

/// A dismissal older than this many days no longer counts: habits change.
const int kSugRoutineMaxAgeDays = 60;

/// Score out of 4 for a strong suggestion (card), and for a moderate one
/// (one-line "Maybe" chip). Lower is hidden behind "N weak signals hidden".
const double kSugStrongScore = 3.5;
const double kSugModerateScore = 2.5;

/// At most this many suggestions shown per local day (strongest first).
const int kSugPerDay = 2;

/// A suggestion is not shown once its bout ended this long ago.
const Duration kSugExpiry = Duration(hours: 48);

/// What the band measured over one bout. All local to the phone.
class HsBoutFacts {
  const HsBoutFacts({
    required this.id,
    required this.start,
    required this.end,
    required this.covered,
    required this.elevated,
    this.avgBpm,
    this.restingBpm,
    this.maxBpm,
    this.sport,
    this.trace = const [],
    this.suggestion,
    this.read = true,
  });

  final String id;

  /// Local wall-clock start and end.
  final DateTime start, end;

  /// Share of the bout with heart rate, 0..1.
  final double covered;

  /// Share of the MEASURED seconds at or above [threshold], 0..1. Null when
  /// there is no baseline to say what elevated means.
  final double? elevated;
  final int? avgBpm, restingBpm, maxBpm;

  /// The detector's guess, if any. Shown as a resemblance, never a fact.
  final String? sport;

  /// Per-minute mean HR for the card's trace; null minutes are gaps.
  final List<double?> trace;

  /// The stored row, for "Review anyway" on a hidden one.
  final ActivitySuggestion? suggestion;

  /// False when the band data was never read (an expired bout): its checks
  /// say nothing and the why list shows only the reason.
  final bool read;

  int get minutes => end.difference(start).inMinutes;

  /// Elevated from this bpm: the lower of RHR + [kSugRhrPlusBpm] and
  /// [kSugMaxHrShare] of max. Null with neither.
  int? get threshold => hsElevatedFrom(restingBpm, maxBpm);
}

int? hsElevatedFrom(int? restingBpm, int? maxBpm) {
  final a = restingBpm == null ? null : restingBpm + kSugRhrPlusBpm;
  final b = maxBpm == null ? null : (maxBpm * kSugMaxHrShare).round();
  if (a == null) return b;
  if (b == null) return a;
  return a < b ? a : b;
}

enum HsCheckId { duration, heartRate, signal, time }

/// One check: its credit (0, 0.5 or 1), and what it saw, in words.
class HsCheck {
  const HsCheck(this.id, this.credit, this.label, this.seen);
  final HsCheckId id;
  final double credit;

  /// The rule, e.g. "Duration ≥ 18 min".
  final String label;

  /// What this bout had, e.g. "42 min".
  final String seen;
  bool get passed => credit >= 1;
}

enum HsTier { strong, moderate, weak, dropped }

/// Why a suggestion is not on screen, when it is not.
enum HsHidden { none, weak, dropped, expired, dailyCap }

class HsVerdict {
  const HsVerdict(this.facts, this.checks, this.tier, {this.dropReason});
  final HsBoutFacts facts;
  final List<HsCheck> checks;
  final HsTier tier;

  /// Set when [tier] is dropped: the hard rule that removed it.
  final String? dropReason;
  double get score => checks.fold(0.0, (a, c) => a + c.credit);
}

/// A verdict placed: shown as [tier], or hidden and why.
class HsPlaced {
  const HsPlaced(this.verdict, this.hidden);
  final HsVerdict verdict;
  final HsHidden hidden;
  bool get shown => hidden == HsHidden.none;
  String get id => verdict.facts.id;
}

/// Minutes since midnight.
int _mod(DateTime t) => t.hour * 60 + t.minute;

/// Signed minutes from [a] to [b] around the clock, -720..719.
int _arc(int a, int b) => ((b - a + 720) % 1440 + 1440) % 1440 - 720;

/// Whether [start] falls within [kSugRoutineWindowMin] of any [routines]
/// (minutes since midnight), across midnight too.
bool hsIsRoutine(DateTime start, Iterable<int> routines) {
  final m = _mod(start);
  for (final r in routines) {
    if (_arc(r, m).abs() <= kSugRoutineWindowMin) return true;
  }
  return false;
}

/// One "Not a workout" on a strong card: which bout, its local start day
/// (yyyy-mm-dd) and minute of the day.
class HsDismissal {
  const HsDismissal(this.id, this.day, this.minute);
  HsDismissal.of(String id, DateTime start)
    : this(id, hsDayKey(start), _mod(start));
  final String id, day;
  final int minute;

  String encode() => '$day|$minute|$id';
  static HsDismissal? decode(String s) {
    final p = s.split('|');
    if (p.length < 3) return null;
    final m = int.tryParse(p[1]);
    if (m == null || m < 0 || m >= 1440) return null;
    return HsDismissal(p.sublist(2).join('|'), p[0], m);
  }
}

String hsDayKey(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}';

/// A time of day learned from [from]: dismissals on at least
/// [kSugRoutineMinDays] different days.
class HsLearnedTime {
  const HsLearnedTime(this.minute, this.from);
  final int minute;
  final List<HsDismissal> from;
}

/// Whether [d]'s day is more than [kSugRoutineMaxAgeDays] before [now].
bool hsDismissalAged(HsDismissal d, DateTime now) {
  final day = DateTime.tryParse(d.day);
  if (day == null) return true;
  // Calendar dates compared as UTC midnights: a DST change in between must
  // not move the cut-off by an hour, and so a day.
  final then = DateTime.utc(day.year, day.month, day.day);
  final today = DateTime.utc(now.year, now.month, now.day);
  return today.difference(then).inDays > kSugRoutineMaxAgeDays;
}

/// Groups [all] by time of day (each group within [kSugRoutineWindowMin] of
/// its earliest-clock member) and keeps the groups seen on enough different
/// days. Several dismissals on one day count once.
/// With [now], dismissals past [kSugRoutineMaxAgeDays] are ignored.
List<HsLearnedTime> hsLearnedTimes(List<HsDismissal> all, {DateTime? now}) {
  final left =
      [
        for (final d in all)
          if (now == null || !hsDismissalAged(d, now)) d,
      ]..sort((a, b) {
        final m = a.minute.compareTo(b.minute);
        if (m != 0) return m;
        final d = a.day.compareTo(b.day);
        return d != 0 ? d : a.id.compareTo(b.id);
      });
  final out = <HsLearnedTime>[];
  while (left.isNotEmpty) {
    final anchor = left.first;
    final group = [
      for (final d in left)
        if (_arc(anchor.minute, d.minute).abs() <= kSugRoutineWindowMin) d,
    ];
    left.removeWhere(group.contains);
    if (group.map((d) => d.day).toSet().length < kSugRoutineMinDays) continue;
    final mean =
        group.fold<int>(0, (a, d) => a + _arc(anchor.minute, d.minute)) /
        group.length;
    out.add(HsLearnedTime((anchor.minute + mean.round()) % 1440, group));
  }
  out.sort((a, b) => a.minute.compareTo(b.minute));
  return out;
}

/// Clock time for a minute of the day, "07:05".
String hsClock(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:'
    '${(minute % 60).toString().padLeft(2, '0')}';

String _pct(double v) => '${(v * 100).round()}%';

HsVerdict hsJudge(HsBoutFacts f, {Iterable<int> routines = const []}) {
  final min = f.minutes;
  final duration = HsCheck(
    HsCheckId.duration,
    min >= kSugMinPassMin ? 1 : (min >= kSugMinDropMin ? 0.5 : 0),
    'Duration ≥ $kSugMinPassMin min',
    '$min min',
  );
  final el = f.elevated;
  final thr = f.threshold;
  final heart = HsCheck(
    HsCheckId.heartRate,
    el == null
        ? 0
        : el >= kSugElevatedPass
        ? 1
        : (el >= kSugElevatedHalf ? 0.5 : 0),
    'HR ≥ ${thr ?? 'RHR + $kSugRhrPlusBpm'} bpm for '
    '${_pct(kSugElevatedPass)} of it',
    el == null ? 'No resting or max HR on file' : '${_pct(el)} of it',
  );
  final signal = HsCheck(
    HsCheckId.signal,
    f.covered >= kSugSignalPass ? 1 : (f.covered >= kSugSignalDrop ? 0.5 : 0),
    'Band signal ≥ ${_pct(kSugSignalPass)}',
    _pct(f.covered),
  );
  final h = f.start.hour;
  final inHours = h >= kSugActiveFromHour && h < kSugActiveToHour;
  final routine = hsIsRoutine(f.start, routines);
  final time = HsCheck(
    HsCheckId.time,
    routine
        ? 0
        : inHours
        ? 1
        : kSugOffHoursCredit,
    'Between ${kSugActiveFromHour.toString().padLeft(2, '0')}:00 and '
    '$kSugActiveToHour:00, not a time you marked not a workout',
    routine
        ? 'Near a time you marked not a workout'
        : 'Started ${_hm(f.start)}',
  );
  final checks = [duration, heart, signal, time];
  String? drop;
  if (min < kSugMinDropMin) drop = 'Shorter than $kSugMinDropMin min';
  if (f.covered < kSugSignalDrop) {
    drop = 'Band signal under ${_pct(kSugSignalDrop)}';
  }
  final score = checks.fold(0.0, (a, c) => a + c.credit);
  final tier = drop != null
      ? HsTier.dropped
      : score >= kSugStrongScore
      ? HsTier.strong
      : score >= kSugModerateScore
      ? HsTier.moderate
      : HsTier.weak;
  return HsVerdict(f, checks, tier, dropReason: drop);
}

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Whether a bout that ended at [end] is past [kSugExpiry] at [now]. Checked
/// before its heart rate is read.
bool hsExpired(DateTime end, DateTime now) => now.difference(end) > kSugExpiry;

/// Judge every bout and place it: expired, dropped and weak ones hidden,
/// then at most [kSugPerDay] per local day of start, strongest first (ties:
/// the later one, then id). The rest are hidden as over the daily cap.
/// Newest first, then id.
List<HsPlaced> hsPlace(
  List<HsBoutFacts> bouts,
  DateTime now, {
  Iterable<int> routines = const [],
}) {
  final verdicts = [for (final b in bouts) hsJudge(b, routines: routines)];
  final placed = <String, HsHidden>{};
  final byDay = <String, List<HsVerdict>>{};
  for (final v in verdicts) {
    final f = v.facts;
    if (hsExpired(f.end, now)) {
      placed[f.id] = HsHidden.expired;
    } else if (v.tier == HsTier.dropped) {
      placed[f.id] = HsHidden.dropped;
    } else if (v.tier == HsTier.weak) {
      placed[f.id] = HsHidden.weak;
    } else {
      final day = '${f.start.year}-${f.start.month}-${f.start.day}';
      (byDay[day] ??= []).add(v);
    }
  }
  for (final day in byDay.values) {
    day.sort((a, b) {
      final s = b.score.compareTo(a.score);
      if (s != 0) return s;
      final t = b.facts.start.compareTo(a.facts.start);
      return t != 0 ? t : a.facts.id.compareTo(b.facts.id);
    });
    for (var i = 0; i < day.length; i++) {
      placed[day[i].facts.id] = i < kSugPerDay
          ? HsHidden.none
          : HsHidden.dailyCap;
    }
  }
  final out = [for (final v in verdicts) HsPlaced(v, placed[v.facts.id]!)];
  out.sort((a, b) {
    final t = b.verdict.facts.start.compareTo(a.verdict.facts.start);
    return t != 0 ? t : a.id.compareTo(b.id);
  });
  return out;
}

/// The hidden reason in words, for the "why" list.
String hsHiddenWhy(HsPlaced p) => switch (p.hidden) {
  HsHidden.none =>
    p.verdict.tier == HsTier.strong ? 'Shown as a card' : 'Shown as a "Maybe"',
  HsHidden.weak => 'Hidden: weak signal',
  HsHidden.dropped => 'Hidden: ${p.verdict.dropReason}',
  HsHidden.expired => 'Hidden: older than ${kSugExpiry.inHours} h',
  HsHidden.dailyCap => 'Hidden: over $kSugPerDay a day',
};
