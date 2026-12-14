// What the Activity pages listen to besides the insights revision: things that
// land after the page has read, with no derive to announce them.
library;

import 'package:flutter/foundation.dart';

/// Moves when the server's list of Run and Gym sessions really changed, or an
/// automatic import read workouts. Only then: a page re-reads on it, and a
/// re-read asks the server again.
final ValueNotifier<int> hsActivityChanged = ValueNotifier<int>(0);

/// A workout import that failed or needs a permission, kept here (not in a
/// screen's state) so the Activity page can say so after the page that ran the
/// import is closed. Null when there is nothing to answer.
final ValueNotifier<String?> hsImportProblem = ValueNotifier<String?>(null);

/// The manual import that is running, whichever page started it, or null.
/// [hsImportBusy] is the question to ask: a store that never answers must not
/// keep the button off for good.
final ValueNotifier<({int run, DateTime since})?> hsImportRunning =
    ValueNotifier<({int run, DateTime since})?>(null);

/// Counts every manual import, so a run another tap took over can never be
/// mistaken for the one running now.
int hsImportRuns = 0;

/// How long a store may stay silent before another tap may take over.
const Duration kHsImportHang = Duration(minutes: 5);

bool hsImportBusy(DateTime now) {
  final r = hsImportRunning.value;
  return r != null && now.difference(r.since).abs() < kHsImportHang;
}

/// Suggestions answered "Not a workout" on any page: hidden on every page from
/// the tap on, through the undo window and the read after it.
final Set<String> hsPendingGone = {};
