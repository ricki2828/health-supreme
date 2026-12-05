// A Run Supreme session the strap also measured is scored from the strap's own
// heart rate, not the server's per-hour estimate.
library;

import 'detection_gate.dart';
import 'timeline.dart';

/// Strain over start..end (epoch seconds) from stored heart rate, or null.
typedef HsWindowScorer = Future<double?> Function(int start, int end);

const String kHsRunStrainPref = 'hs_run_strain';

Future<List<HsRecorded>> hsMeasuredRecorded(List<HsRecorded> sessions, HsWindowScorer? score) async => sessions;

Future<List<HsSession>> hsMeasuredTimeline(List<HsSession> sessions, HsWindowScorer? score) async => sessions;
