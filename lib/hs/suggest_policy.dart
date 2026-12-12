// Which detected efforts Health asks about, and how loudly (card
// b_1d1ebb8ecc80, H2). Pure: facts in, verdicts out. Every threshold is a
// named constant here and nowhere else, because they are first guesses (Neon's
// design review) to be tuned on the owner's own data, on the phone. The
// in-app "why this was shown / hidden" list prints each check's result.
library;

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

/// Active hours, local: a bout starting outside them fails the time check.
const int kSugActiveFromHour = 6;
const int kSugActiveToHour = 22;

/// A bout starting within this many minutes (time of day) of an effort the
/// user said was not a workout fails the routine check.
const int kSugRoutineWindowMin = 30;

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

  int get minutes => end.difference(start).inMinutes;

  /// Elevated from this bpm: the lower of RHR + [kSugRhrPlusBpm] and
  /// [kSugMaxHrShare] of max. Null with neither.
  int? get threshold => hsElevatedFrom(restingBpm, maxBpm);
}

int? hsElevatedFrom(int? restingBpm, int? maxBpm) => null; // STUB (fail-first)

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

/// STUB (fail-first): today's behaviour, every detected bout is asked about.
bool hsIsRoutine(DateTime start, Iterable<int> routines) => false;

HsVerdict hsJudge(HsBoutFacts f, {Iterable<int> routines = const []}) =>
    HsVerdict(f, [
      for (final id in HsCheckId.values) HsCheck(id, 1, '', ''),
    ], HsTier.strong);

List<HsPlaced> hsPlace(
  List<HsBoutFacts> bouts,
  DateTime now, {
  Iterable<int> routines = const [],
}) => [for (final b in bouts) HsPlaced(hsJudge(b), HsHidden.none)];

/// The hidden reason in words, for the "why" list.
String hsHiddenWhy(HsPlaced p) => switch (p.hidden) {
  HsHidden.none =>
    p.verdict.tier == HsTier.strong ? 'Shown as a card' : 'Shown as a "Maybe"',
  HsHidden.weak => 'Hidden: weak signal',
  HsHidden.dropped => 'Hidden: ${p.verdict.dropReason}',
  HsHidden.expired => 'Hidden: older than ${kSugExpiry.inHours} h',
  HsHidden.dailyCap => 'Hidden: over $kSugPerDay a day',
};
