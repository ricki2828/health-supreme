// Which activity types Health hands to Run Supreme (card b_1d1ebb8ecc80).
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
