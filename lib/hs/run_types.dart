// Which activity types Health hands to Run Supreme (card b_1d1ebb8ecc80) and
// to Gym Supreme (card b_554fd6f2b408).
// No Flutter imports: the coach engine reads it too.
library;

/// The sibling app's name. A brand, so not translated.
const String kHsRunAppName = 'Run Supreme';

/// Stored `sessions.type` keys that open Run Supreme instead of a live screen:
/// the catalogue's on-foot runs: the GPS runs, plus Treadmill (Run Supreme's
/// belt run) and Track intervals (its interval sessions). Sprinting stays on
/// the in-app recorder: Run Supreme has no sprint session or type to open.
const Set<String> kHsRunHandoffTypes = {
  'running',
  'trail_running',
  'cross_country',
  'treadmill',
  'track_intervals',
};

/// Words a person (or the coach's model) uses for a run that are not catalogue
/// keys, mapped to the key they mean.
const Map<String, String> kHsRunTypeAliases = {
  'run': 'running',
  'runs': 'running',
  'a_run': 'running',
  'jog': 'running',
  'jogging': 'running',
  'go_for_a_run': 'running',
  'outdoor_run': 'running',
  'outdoor_running': 'running',
  'running_outside': 'running',
  'run_outside': 'running',
  'road_run': 'running',
  'road_running': 'running',
  'trail_run': 'trail_running',
  'cross_country_run': 'cross_country',
  'cross_country_running': 'cross_country',
  'treadmill_run': 'treadmill',
  'treadmill_running': 'treadmill',
  'running_on_a_treadmill': 'treadmill',
  'indoor_run': 'treadmill',
  'indoor_running': 'treadmill',
  'track_interval': 'track_intervals',
  'interval_run': 'track_intervals',
  'run_intervals': 'track_intervals',
  'treadmill_intervals': 'track_intervals',
  'track_intervals_session': 'track_intervals',
};

/// [type] is free text (the coach's tool argument): normalised the way
/// `activityByName` keys it, plus trimming and hyphens, so "Running",
/// "trail running" and " Cross-country " are caught; then [kHsRunTypeAliases]
/// ("jog", "run", "running outside").
String hsRunTypeKey(String type) {
  final k = type.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
  return kHsRunTypeAliases[k] ?? k;
}

/// Why a live session of [type] is not started in Health, or null when it
/// can be. For callers with no screen to hand off from (the coach).
String? hsRunStartRefusal(String type) =>
    kHsRunHandoffTypes.contains(hsRunTypeKey(type))
    ? 'Nothing was started: runs are recorded in $kHsRunAppName now. Open '
          '$kHsRunAppName to start one; Health imports it when it is saved. '
          'A run that already happened can be logged in Activity, '
          '"Log a past run".'
    : null;

/// The strength sibling's name. A brand, so not translated.
const String kHsGymAppName = 'Gym Supreme';

/// Stored `sessions.type` keys that open Gym Supreme instead of a live screen:
/// every catalogue activity tracked in sets (`Track.sets`), plus Kettlebell
/// (weights, though the catalogue times it as an interval). A test pins this
/// to the catalogue. CrossFit, HIIT and Circuit training are interval timers
/// and stay in Health.
const Set<String> kHsGymHandoffTypes = {
  'weight_training',
  'powerlifting',
  'bodyweight',
  'calisthenics',
  'functional',
  'kettlebell',
};

/// Words a person (or the coach's model) uses for a lifting session that are
/// not catalogue keys, mapped to the key they mean.
const Map<String, String> kHsGymTypeAliases = {
  'weights': 'weight_training',
  'weight': 'weight_training',
  'lifting': 'weight_training',
  'lift': 'weight_training',
  'lifts': 'weight_training',
  'weight_lifting': 'weight_training',
  'weightlifting': 'weight_training',
  'lift_weights': 'weight_training',
  'weights_session': 'weight_training',
  'gym': 'weight_training',
  'gym_workout': 'weight_training',
  'gym_session': 'weight_training',
  'strength': 'weight_training',
  'strength_training': 'weight_training',
  'strength_workout': 'weight_training',
  'strength_session': 'weight_training',
  'resistance': 'weight_training',
  'resistance_training': 'weight_training',
  'bodybuilding': 'weight_training',
  'weight_training_session': 'weight_training',
  'weight_session': 'weight_training',
  'weights_workout': 'weight_training',
  'dumbbells': 'weight_training',
  'dumbbell_workout': 'weight_training',
  'barbell_workout': 'weight_training',
  'leg_day': 'weight_training',
  'arm_day': 'weight_training',
  'chest_day': 'weight_training',
  'back_day': 'weight_training',
  'push_day': 'weight_training',
  'pull_day': 'weight_training',
  'upper_body': 'weight_training',
  'lower_body': 'weight_training',
  'power_lifting': 'powerlifting',
  'body_weight': 'bodyweight',
  'bodyweight_training': 'bodyweight',
  'calisthenic': 'calisthenics',
  'functional_training': 'functional',
  'functional_fitness': 'functional',
  'kettlebells': 'kettlebell',
  'kettle_bell': 'kettlebell',
  'kettle_bells': 'kettlebell',
};

/// [hsRunTypeKey] for the lifting words.
String hsGymTypeKey(String type) {
  final k = type.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
  return kHsGymTypeAliases[k] ?? k;
}

/// Why a live session of [type] is not started in Health, or null when it
/// can be. Weights are recorded in Gym Supreme now.
String? hsGymStartRefusal(String type) =>
    kHsGymHandoffTypes.contains(hsGymTypeKey(type))
    ? 'Nothing was started: weights are recorded in $kHsGymAppName now. Open '
          '$kHsGymAppName to start a workout. Health shows it once '
          '$kHsGymAppName sends it to Health Connect. A session that already '
          'happened can be logged in Activity.'
    : null;

/// The refusal for either sibling, or null: what the coach's `start_workout`
/// checks.
String? hsStartRefusal(String type) =>
    hsRunStartRefusal(type) ?? hsGymStartRefusal(type);
