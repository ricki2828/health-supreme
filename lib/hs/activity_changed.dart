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

/// A manual import is running, whichever page started it.
final ValueNotifier<bool> hsImportRunning = ValueNotifier<bool>(false);
