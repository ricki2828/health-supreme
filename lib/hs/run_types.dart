// Which activity types Health hands to Run Supreme (card b_1d1ebb8ecc80).
// No Flutter imports: the coach engine reads it too.
library;

/// The sibling app's name. A brand, so not translated.
const String kHsRunAppName = 'Run Supreme';

/// Stored `sessions.type` keys that open Run Supreme instead of a live screen:
/// the catalogue's on-foot GPS runs. Treadmill, sprinting and track intervals
/// are timed, not routed, and keep the in-app recorder.
const Set<String> kHsRunHandoffTypes = {
  'running',
  'trail_running',
  'cross_country',
};

/// [type] is free text (the coach's tool argument): normalised the way
/// `activityByName` keys it, plus trimming and hyphens, so "Running",
/// "trail running" and " Cross-country " are caught.
String hsRunTypeKey(String type) =>
    type.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');

/// Why a live session of [type] is not started in Health, or null when it
/// can be. For callers with no screen to hand off from (the coach).
String? hsRunStartRefusal(String type) =>
    kHsRunHandoffTypes.contains(hsRunTypeKey(type))
    ? 'Nothing was started: runs are recorded in $kHsRunAppName now. Open '
          '$kHsRunAppName to start one; Health imports it when it is saved. '
          'A run that already happened can be logged in Activity, '
          '"Log a past run".'
    : null;
