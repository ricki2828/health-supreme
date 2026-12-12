// Runs are recorded in Run Supreme (card b_1d1ebb8ecc80, 12-Dec-2026).
//
// Health no longer opens its own live recorder for a run: every place that
// used to start one opens Run Supreme instead (its store page when it is not
// installed). Everything else stays: other sports keep the in-app recorder and
// its GPS route, runs imported from Run Supreme still list and score, a run
// can still be logged after the fact, and a run recorded in-app before this
// change still opens its summary. A run that was live when the app updated
// can still be resumed and finished from the shell's live-session bar.
library;

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../ui2/activity/catalogue.dart';
import '../ui2/activity/live.dart' show ActivityHost;
import '../ui2/activity/setup.dart';
import 'launch.dart';
import 'run_types.dart';

export 'run_types.dart';

bool hsIsRunHandoff(Activity a) => kHsRunHandoffTypes.contains(a.typeKey);

/// The launcher the start points use. Replaced in tests.
HsLauncher hsRunLauncher = const HsAndroidLauncher();

/// Open Run Supreme, else its store page. Says so when neither opened.
Future<void> hsStartRun(BuildContext c) async {
  final messenger = ScaffoldMessenger.maybeOf(c);
  final l = AppLocalizations.of(c);
  if (!await hsOpenSibling(kHsRunPackages, hsRunLauncher)) {
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          l?.hsCouldNotOpenRunSupreme ?? 'Could not open $kHsRunAppName.',
        ),
      ),
    );
  }
}

/// The one way a start tile or row opens an activity: Run Supreme for a run,
/// the setup screen for everything else.
Future<void> hsStartActivity(
  BuildContext c,
  Activity a, {
  double? weightKg,
  ActivityHost host = ActivityHost.none,
}) async {
  if (hsIsRunHandoff(a)) return hsStartRun(c);
  await Navigator.of(c).push(
    MaterialPageRoute<void>(
      builder: (_) => ActivitySetup(a, weightKg: weightKg, host: host),
    ),
  );
}

/// "Cycling, opens Run Supreme": the spoken label of a start point that leaves.
String hsOpensRunSupremeLabel(BuildContext c, String name) =>
    AppLocalizations.of(c)?.hsOpensRunSupreme(name) ??
    '$name, opens $kHsRunAppName';
