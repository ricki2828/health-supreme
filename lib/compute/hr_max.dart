// Spike-suppressed workout peak heart rate (issue #127).
//
// The Heart-rate page reports the max of per-MINUTE-averaged HR, so a brief PPG
// motion spike is averaged away (true peak ~143 bpm). The workout summary used
// to take a raw `hr.reduce(math.max)` over the 1 Hz samples with no artefact
// rejection, so a single transient could define the whole session's "max HR"
// (RR's report: 160 bpm summary vs a real 143 bpm peak). These helpers compute
// a peak that steps over such transients while STILL preserving a genuine brief
// effort peak — which a minute-mean would wrongly flatten. They are the single
// definition shared by all three producers (live tick, on-read recompute, and
// the workout-list fill) so the surfaces agree.
//
// Method:
//   1. Physiological reject — drop samples outside [kHrFloorBpm, ceiling]; the
//      ceiling is age-derived with headroom (real maxes exceed 220 − age) and
//      hard-capped. These are impossible readings, never effort.
//   2. Rolling median over a short odd window (~5 s at 1 Hz) — a 1–2 s spike can
//      never be the median of five samples, so the median steps over it; a
//      sustained climb survives because most of the window sits at the raised
//      level.
//   3. Peak = the maximum of that smoothed series.

import 'dart:math' as math;

import 'package:openstrap_analytics/onehz.dart' as ana;

import 'hr_zone_engine.dart';
import 'profile.dart' show plausibleAgeYears;

export 'hr_zone_engine.dart'
    show HrZoneMethod, HrZones, hrZoneMethodKey, hrZoneMethodFromKey;

/// Where the resolved max HR came from (Run's `MaxHrSource`).
enum MaxHrSource { typed, age, fallback, observed }

/// Typed max HR limits and the no-age default, as Run's `MaxHrRules`.
abstract final class MaxHrRules {
  static const int min = 120;
  static const int max = 220;
  static const int fallback = 190;
  static bool validTyped(num v) => v >= min && v <= max;
}

/// Typed resting HR limits for the reserve method (Run's `HrZoneRules`).
abstract final class RestingHrRules {
  static const int min = 30;
  static const int max = 120;
  static bool valid(num v) => v >= min && v <= max;
}

/// The resolved max HR, where it came from, and an observed ceiling that was
/// seen but held back by the guard (shown, not used).
class MaxHrResolution {
  const MaxHrResolution({
    required this.maxHr,
    required this.source,
    required this.base,
    this.observedHeldBack,
  });
  final int maxHr;
  final MaxHrSource source;

  /// The typed / age / fallback number before an observed value was applied.
  final int base;

  /// An observed ceiling above [base] that the guard did not apply.
  final int? observedHeldBack;
}

/// The zone choices saved on the profile map.
class HrZoneSettings {
  const HrZoneSettings({
    this.method = HrZoneMethod.percentMax,
    this.typedMaxHr,
    this.restingHr,
    this.customBottoms,
  });

  /// The chosen method (the applied one can differ: see [trainingZones]).
  final HrZoneMethod method;
  final int? typedMaxHr;
  final int? restingHr;

  /// Five ascending bottoms, Z1..Z5 (`hr_zone_bounds`).
  final List<int>? customBottoms;

  static HrZoneSettings fromProfile(Map<String, dynamic>? p) {
    final bounds = manualZoneBoundsFromProfile(p);
    final typed = (p?['max_hr'] as num?)?.round();
    // The zones' own resting HR (typed on the zones screen), else a resting
    // HR already on the profile. Kept apart from `resting_hr` so typing one
    // for zones does not also move strain and calories, which read that.
    // A zones resting HR the user cleared is saved as 0 ("none") and stays
    // blank: the profile's resting HR does not come back in its place.
    final zoneRest = p?['zone_resting_hr'] as num?;
    final rest = zoneRest != null
        ? (zoneRest > 0 ? zoneRest.round() : null)
        : (p?['resting_hr'] as num?)?.round();
    // Saved before there was a method: bounds alone meant "use my zones".
    final method = hrZoneMethodFromKey(p?['hr_zone_method']) ??
        (bounds != null ? HrZoneMethod.custom : HrZoneMethod.percentMax);
    return HrZoneSettings(
      method: method,
      typedMaxHr: typed != null && MaxHrRules.validTyped(typed) ? typed : null,
      restingHr: rest != null && RestingHrRules.valid(rest) ? rest : null,
      customBottoms: bounds,
    );
  }
}

// ── THE age-estimate ceiling for TRIMP / strain / calories ───────────────────
//
// There used to be five of these. `220 − age` at local_repository_impl.dart,
// app_state.dart and analytics' load_trimp; Tanaka `208 − 0.7·age` inlined in
// onehz_pipeline and crossday_pipeline; and `(220 − age) + 25` here. At 30 that
// is 190 vs 187, at 60 it is 160 vs 166 — so the same day's `zone_timeline` and
// the same day's session `zone_bands` were banded off different ceilings for
// one user, with nothing on screen saying so. [estimatedMaxHr] is the one
// definition; route every zone/TRIMP/calorie caller through it.
//
// `hrCeilingForAge` below is NOT one of them and is deliberately left alone: it
// is an artefact-plausibility bound with headroom above the estimate, whose job
// is to drop impossible samples before a spike defines a peak. Folding it into
// the training ceiling would clip real effort.

/// Estimated HRmax (bpm) for [age] — Tanaka (2001), `208 − 0.7 · age`. Null
/// only when the age is unknown.
///
/// THIS IS NOT DEVICE-GATED, AND IT WAS, AND THAT WAS THE BUG. Tanaka is a
/// population regression on AGE. It reads no sensor, no accelerometer and no
/// ADC; swapping the strap does not move the number by one bpm. Dispatching it
/// through `calibrationFor` therefore refused a ceiling for every row written
/// before schema 41 — `device_family` is NULL there and is never backfilled by
/// design — and with the ceiling went zones, TRIMP, strain, Keytel calories and
/// `max_hr_used` for a user's entire history. device.dart's contract is "unknown
/// family ⇒ refuse a CALIBRATION CONSTANT"; the test is *does the sensor change
/// the answer*, and here it does not.
///
/// [deviceFamily] is accepted and DELIBERATELY UNUSED, so the ~6 call sites that
/// already resolve the strap keep compiling and the parameter stays as the hook
/// for the day a family earns its own age line. Do not re-add a null return for
/// an unstamped strap.
///
/// What this returns is an ESTIMATE and every consumer must say so. Zones no
/// longer use it (they take Run's max, see [trainingZones]); TRIMP, strain and
/// calories still do. Older stored zones built on it say `tanaka`. The
/// device-dependent ceiling — the one
/// the band actually MEASURED — is `observedCeilingBpm`, and that one still
/// refuses for an unknown family, in analytics' `observed_max_hr.dart`.
double? estimatedMaxHr(num? age, String? deviceFamily) {
  // An age already stored before the profile forms checked it (a birth year,
  // a negative) gets no ceiling rather than a negative one.
  if (age == null || !plausibleAgeYears(age)) return null;
  return 208.0 - 0.7 * age.toDouble();
}

// ── THE zone set: Run Supreme's zones (11-Dec-2026) ─────────────────────────
//
// Owner: "Heart rate zones are inaccurate in health supreme. They're accurate
// in run supreme." So Health now builds zones exactly as Run does
// (run-solo `run_engine` hr_zones.dart / max_hr.dart, `lib/state/
// hr_zone_choice.dart`), ported in `hr_zone_engine.dart`:
//
// * max HR = max(typed ?? 220 − age ?? 190, observed), observed winning only
//   inside Run's artefact guard (typed + 15; untyped (220 − age ?? 190) + 10
//   and ≤ 200; never above 220). Run holds a value past the guard as
//   "pending" and asks; Health has no sheet for that, so the value is shown
//   on the zones screen as held back and typing it as the max applies it.
// * method = percent of max (default), heart-rate reserve with the typed
//   resting HR (falls back to percent of max without one, as Run does), or
//   custom bottoms (`hr_zone_bounds`, also what older saves hold).
//
// Before this, Health banded on Tanaka (208 − 0.7·age), switched itself to
// Karvonen 50/60/70/80/90 % of reserve off the 28-night median resting HR
// once an observed ceiling reached the age line, and had no typed max at all.
//
// ONE DELIBERATE DIFFERENCE: below the Z1 floor (50 % of max, 40 % of
// reserve, or the custom Z1) is zone 0 here. Run's in-run tracker calls it
// Z1; Health bins the whole waking day, where that would make every seated
// minute "Z1".
//
// `source` on the set (stored on days and sessions) says where the 100 % came
// from: `typed`, `age`, `fallback`, `observed` (percent of max), `reserve` or
// `custom`. Older stored rows still say `tanaka`, `karvonen` or `manual`.

/// THE app's zone set. Every surface that puts a heart rate in a zone gets
/// its set here: day zones and timeline, session bands, live workouts, the
/// route map, the 28-day distribution and the zones screen.
///
/// [profile] carries the typed max (`max_hr`), the method
/// (`hr_zone_method`), the typed resting HR (`zone_resting_hr`, else
/// `resting_hr`) and custom bottoms (`hr_zone_bounds`). [manualZoneLowerBpm] is the older override seam: used
/// as custom bottoms when there is no [profile].
///
/// Never null: with no age and nothing typed the max is 190, as in Run.
/// [deviceFamily] and [restingHrHistory] are accepted and unused (callers
/// still pass them; the reserve method reads the typed resting HR, as Run's).
ana.HeartRateZoneSet? trainingZones({
  num? age,
  String? deviceFamily,
  double? observedCeilingBpm,
  List<double> restingHrHistory = const [],
  List<int>? manualZoneLowerBpm,
  Map<String, dynamic>? profile,
}) {
  final settings = profile != null
      ? HrZoneSettings.fromProfile(profile)
      : manualZoneLowerBpm != null && validManualZoneBounds(manualZoneLowerBpm)
          ? HrZoneSettings(
              method: HrZoneMethod.custom,
              customBottoms: manualZoneLowerBpm,
            )
          : const HrZoneSettings();
  return trainingZoneSet(
    settings: settings,
    age: age,
    observedCeilingBpm: observedCeilingBpm,
  );
}

/// [trainingZones] with the settings already read.
TrainingZoneSet trainingZoneSet({
  required HrZoneSettings settings,
  num? age,
  double? observedCeilingBpm,
}) {
  final max = resolveMaxHr(
    age: age,
    typedMaxHr: settings.typedMaxHr,
    observedCeilingBpm: observedCeilingBpm,
  );
  final m = max.maxHr;
  switch (settings.method) {
    case HrZoneMethod.reserve:
      final rest = settings.restingHr;
      if (rest != null && rest < m) {
        return TrainingZoneSet._(HrZones.reserve(rest, m), max,
            chosen: settings.method, restingHr: rest);
      }
    case HrZoneMethod.custom:
      final c = settings.customBottoms;
      if (c != null) {
        return TrainingZoneSet._custom(c, max);
      }
    case HrZoneMethod.percentMax:
      break;
  }
  return TrainingZoneSet._(HrZones.percentMax(m), max, chosen: settings.method);
}

/// Run's max-HR resolver: `max(typed ?? 220 − age ?? 190, observed)`, the
/// observed ceiling applied only inside Run's artefact guard.
MaxHrResolution resolveMaxHr({
  num? age,
  int? typedMaxHr,
  double? observedCeilingBpm,
}) {
  final int base;
  final MaxHrSource baseSource;
  final a = age != null && plausibleAgeYears(age) ? age.round() : null;
  if (typedMaxHr != null) {
    base = typedMaxHr;
    baseSource = MaxHrSource.typed;
  } else if (a != null) {
    base = 220 - a;
    baseSource = MaxHrSource.age;
  } else {
    base = MaxHrRules.fallback;
    baseSource = MaxHrSource.fallback;
  }
  final obs = observedCeilingBpm == null || !(observedCeilingBpm > 0)
      ? null
      : observedCeilingBpm.round();
  if (obs == null || obs <= base) {
    return MaxHrResolution(maxHr: base, source: baseSource, base: base);
  }
  // Run's ObservedMaxHrGuard thresholds. Deliberate difference from Run,
  // like zone 0 below the floor: Run keeps an accepted value in guard state;
  // Health keeps none. Accepting ("Use N as my max" on the zones screen)
  // saves N as the typed max, and the guard then measures against that.
  final held = obs > 220 ||
      (typedMaxHr != null
          ? obs > base + 15
          : obs > 200 || obs > base + 10);
  if (held) {
    return MaxHrResolution(
      maxHr: base,
      source: baseSource,
      base: base,
      observedHeldBack: obs,
    );
  }
  return MaxHrResolution(maxHr: obs, source: MaxHrSource.observed, base: base);
}

/// The analytics zone set every consumer already reads, carrying Run's zones
/// and how they were built. Z1..Z5 lower edges are Run's bottoms (percent of
/// max stays fractional, so `hr >= max · 0.6` exactly); each upper edge is the
/// next bottom and Z5's is the resolved max.
class TrainingZoneSet extends ana.HeartRateZoneSet {
  TrainingZoneSet._(this.run, this.max, {required this.chosen, this.restingHr})
      : super(
          zones: _zonesOf(run, max.maxHr),
          maxHr: max.maxHr.toDouble(),
          source: _sourceOf(run.method, max.source),
        );

  factory TrainingZoneSet._custom(List<int> bottoms, MaxHrResolution max) {
    // Saved bottoms are used as saved: older saves were checked against a
    // 30 bpm floor, not Run's 60-230, and must keep working.
    final run = HrZones.validate(bottoms.sublist(1), z1Floor: bottoms[0]) == null
        ? HrZones.custom(bottoms.sublist(1), z1Floor: bottoms[0])
        : HrZones.savedCustom(bottoms);
    return TrainingZoneSet._(run, max, chosen: HrZoneMethod.custom);
  }

  /// Run's zones (bottoms, tops, method).
  final HrZones run;

  /// The max HR and where it came from.
  final MaxHrResolution max;

  /// The method on the profile; [run]'s method is the one applied.
  final HrZoneMethod chosen;

  /// The typed resting HR the reserve zones used.
  final int? restingHr;

  HrZoneMethod get method => run.method;

  /// Reserve was chosen but there is no usable resting HR, so percent of max
  /// is in use (Run says so under the method too).
  bool get reserveFallback =>
      chosen == HrZoneMethod.reserve && method != HrZoneMethod.reserve;

  static List<ana.HeartRateZone> _zonesOf(HrZones z, int maxHr) {
    final pct = z.method == HrZoneMethod.percentMax
        ? const [0.5, 0.6, 0.7, 0.8, 0.9, 1.0]
        : z.method == HrZoneMethod.reserve
            ? const [0.4, 0.6, 0.7, 0.8, 0.9, 1.0]
            : const [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    final b5 = z.bottom(5).toDouble();
    return [
      for (var k = 1; k <= 5; k++)
        ana.HeartRateZone(
          number: k,
          lower: z.bottom(k).toDouble(),
          upper: k < 5
              ? z.bottom(k + 1).toDouble()
              : (maxHr > b5 ? maxHr.toDouble() : b5 + 1),
          lowerPct: pct[k - 1],
          upperPct: pct[k],
        ),
    ];
  }

  static String _sourceOf(HrZoneMethod m, MaxHrSource s) => switch (m) {
        HrZoneMethod.reserve => 'reserve',
        HrZoneMethod.custom => 'custom',
        HrZoneMethod.percentMax => s.name,
      };
}

/// Whether five manual zone thresholds are strictly ascending AND above the
/// sensor-dropout floor ([kHrFloorBpm]) — the one check both the profile
/// reader below and the zones-screen editor route through, so a fat-fingered
/// negative/zero/single-digit override (still "ascending") can never be
/// accepted on either path.
bool validManualZoneBounds(List<int> vals) {
  if (vals.length != 5) return false;
  if (vals[0] < kHrFloorBpm) return false;
  for (var i = 1; i < vals.length; i++) {
    if (vals[i] <= vals[i - 1]) return false;
  }
  return true;
}

/// Reads the manual zone override off a profile map — five ascending BPM
/// thresholds under `hr_zone_bounds`, or null when unset/malformed (wrong
/// length, non-numeric, below the floor, or not strictly ascending). Every
/// [trainingZones] caller routes through this so the override and its
/// validation cannot drift between the day pipeline, the live tick and the
/// zones screen.
List<int>? manualZoneBoundsFromProfile(Map<String, dynamic>? profile) {
  final raw = profile?['hr_zone_bounds'];
  if (raw is! List || raw.length != 5) return null;
  final vals = <int>[];
  for (final v in raw) {
    if (v is! num) return null;
    vals.add(v.round());
  }
  return validManualZoneBounds(vals) ? vals : null;
}

/// Whether [source] means the zones' 100 % is a real number for this user,
/// not an estimate: typed, observed, custom, or reserve (whose max may still
/// be the age line; [zonesAreMeasuredSet] knows, a stored string does not).
///
/// The gate TS-05 hangs on: a three-bar "your training is polarised" read off
/// bands built on 220−age is manufactured, and a caption cannot repair it, so
/// the distribution is not drawn at all unless this is true. Older stored
/// sources: only `karvonen` qualified.
bool zonesAreMeasured(String? source) => switch (source) {
      'typed' || 'observed' || 'custom' || 'reserve' || 'karvonen' => true,
      _ => false,
    };

/// [zonesAreMeasured] for a live set: reserve counts only when its max is
/// typed or observed.
bool zonesAreMeasuredSet(ana.HeartRateZoneSet? set) => set is TrainingZoneSet
    ? set.method == HrZoneMethod.custom ||
        set.max.source == MaxHrSource.typed ||
        set.max.source == MaxHrSource.observed
    : zonesAreMeasured(set?.source);

/// Below this a sample is sensor dropout/garbage, not a heartbeat.
const int kHrFloorBpm = 30;

/// No human sustains a heart rate above this; anything higher is an artefact.
const int kHrHardCeilBpm = 220;

/// Rolling-median window (samples ≈ seconds at 1 Hz). Five is the smallest odd
/// window that fully rejects a 1–2 s transient (a two-sample spike can never be
/// the median of five) while preserving a genuine ≥3 s effort peak.
const int kHrSmoothWindow = 5;

/// Upper plausibility bound for a single HR sample, given [age]. Uses the
/// 220 − age estimate plus headroom (genuine maxes run above the estimate),
/// floored so a low estimate never clips real effort and capped at the hard
/// human ceiling. Unknown age → the hard ceiling.
int hrCeilingForAge(int? age) {
  if (age == null) return kHrHardCeilBpm;
  final withHeadroom = (220 - age) + 25;
  return math.min(kHrHardCeilBpm, math.max(200, withHeadroom));
}

/// Spike-suppressed extreme HR over a raw 1 Hz [hr] series. [wantMax] selects
/// the peak (largest smoothed value) vs the trough (smallest). The min side is
/// symmetric to the max: a 1–2 s LOW dropout can no more be the median of the
/// window than a high spike, and the same physiological reject drops garbage
/// (a stray <30 bpm reading) before it can define the trough.
(int, int)? _smoothedExtremeHrAt(
  List<int> hr, {
  required bool wantMax,
  int? age,
  int window = kHrSmoothWindow,
}) {
  if (hr.isEmpty) return null;
  final ceil = hrCeilingForAge(age);

  // Physiological reject, keeping the ORIGINAL index of each kept sample so the
  // returned index maps back onto the caller's raw series (time-to-peak).
  final vals = <int>[];
  final srcIdx = <int>[];
  for (var i = 0; i < hr.length; i++) {
    if (hr[i] >= kHrFloorBpm && hr[i] <= ceil) {
      vals.add(hr[i]);
      srcIdx.add(i);
    }
  }
  if (vals.isEmpty) return null;

  final w = window.isOdd ? window : window + 1;
  // Too short to form a full window — fall back to the plausible extreme
  // (already artefact-bounded by the reject above).
  if (vals.length < w) {
    var best = vals[0], bi = 0;
    for (var i = 1; i < vals.length; i++) {
      if (wantMax ? vals[i] > best : vals[i] < best) {
        best = vals[i];
        bi = i;
      }
    }
    return (best, srcIdx[bi]);
  }

  final half = w ~/ 2;
  final scratch = List<int>.filled(w, 0);
  int? bestMed;
  var bestIdx = srcIdx[half];
  for (var c = half; c < vals.length - half; c++) {
    for (var k = 0; k < w; k++) {
      scratch[k] = vals[c - half + k];
    }
    scratch.sort();
    final med = scratch[half];
    if (bestMed == null || (wantMax ? med > bestMed : med < bestMed)) {
      bestMed = med;
      bestIdx = srcIdx[c];
    }
  }
  return (bestMed!, bestIdx);
}

/// Spike-suppressed peak HR over a raw 1 Hz [hr] series, as `(value, index)`:
/// the peak bpm and the index in [hr] at which it occurs (the centre of the
/// winning window — for time-to-peak). Null when no plausible sample survives
/// the physiological reject.
(int, int)? smoothedMaxHrAt(List<int> hr,
        {int? age, int window = kHrSmoothWindow}) =>
    _smoothedExtremeHrAt(hr, wantMax: true, age: age, window: window);

/// Spike-suppressed trough HR — the min counterpart of [smoothedMaxHrAt], so a
/// single low PPG dropout can't define the workout min.
(int, int)? smoothedMinHrAt(List<int> hr,
        {int? age, int window = kHrSmoothWindow}) =>
    _smoothedExtremeHrAt(hr, wantMax: false, age: age, window: window);

/// [smoothedMaxHrAt] with each sample smoothed at its OWN source's cadence:
/// [capsSec] (parallel to [hr]) is the seconds each sample stands for. A
/// window of [kHrSmoothWindow] samples is 5 s of a 1 Hz strap but 5 minutes
/// of a wearable's minute HR (already one averaged value a minute), so the
/// sparse samples take no further smoothing and the dense ones keep theirs,
/// even when one session holds both. Null [capsSec]: [smoothedMaxHrAt].
(int, int)? cadenceAwareMaxHrAt(List<int> hr, List<int>? capsSec,
        {int? age}) =>
    _cadenceAwareExtremeAt(hr, capsSec, wantMax: true, age: age);

/// The trough counterpart of [cadenceAwareMaxHrAt].
(int, int)? cadenceAwareMinHrAt(List<int> hr, List<int>? capsSec,
        {int? age}) =>
    _cadenceAwareExtremeAt(hr, capsSec, wantMax: false, age: age);

(int, int)? _cadenceAwareExtremeAt(List<int> hr, List<int>? capsSec,
    {required bool wantMax, int? age}) {
  if (capsSec == null || capsSec.length != hr.length) {
    return _smoothedExtremeHrAt(hr, wantMax: wantMax, age: age);
  }
  (int, int)? best;
  for (final sparse in const [false, true]) {
    final idx = [
      for (var i = 0; i < hr.length; i++)
        if ((capsSec[i] >= kHrSmoothWindow) == sparse) i,
    ];
    if (idx.isEmpty) continue;
    final at = _smoothedExtremeHrAt([for (final i in idx) hr[i]],
        wantMax: wantMax, age: age, window: sparse ? 1 : kHrSmoothWindow);
    if (at != null &&
        (best == null || (wantMax ? at.$1 > best.$1 : at.$1 < best.$1))) {
      best = (at.$1, idx[at.$2]);
    }
  }
  return best;
}

/// Spike-suppressed peak HR (value only) — see [smoothedMaxHrAt].
int? smoothedMaxHr(List<int> hr, {int? age, int window = kHrSmoothWindow}) =>
    smoothedMaxHrAt(hr, age: age, window: window)?.$1;

/// Spike-suppressed trough HR (value only) — see [smoothedMinHrAt].
int? smoothedMinHr(List<int> hr, {int? age, int window = kHrSmoothWindow}) =>
    smoothedMinHrAt(hr, age: age, window: window)?.$1;

/// Streaming counterpart of [smoothedMaxHr] for the live workout tick: feed each
/// 1 Hz sample with [add] and read [max], the spike-suppressed running peak.
/// Uses the identical window + physiological reject so the live "new max!" value
/// and the persisted session max agree with the on-read recompute.
class RollingMaxHr {
  RollingMaxHr({this.age, int window = kHrSmoothWindow})
      : _window = window.isOdd ? window : window + 1;

  final int? age;
  final int _window;
  final List<int> _buf = <int>[];

  /// Spike-suppressed peak seen so far (bpm); 0 until a full window has passed.
  int max = 0;

  void add(int hr) {
    if (hr < kHrFloorBpm || hr > hrCeilingForAge(age)) return; // reject
    _buf.add(hr);
    if (_buf.length > _window) _buf.removeAt(0);
    if (_buf.length < _window) return; // wait for a full window before trusting
    final sorted = List<int>.of(_buf)..sort();
    final med = sorted[_window ~/ 2];
    if (med > max) max = med;
  }
}
