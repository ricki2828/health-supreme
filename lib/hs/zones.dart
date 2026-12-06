// Heart-rate zone minutes sent to the server for Health Age: other workouts,
// and Run / Gym windows the strap measured. Only to a server that says it takes
// them. The values are health data: nothing here is logged.
library;

import 'detection_gate.dart';
import 'upload_queue.dart';

/// Minutes in zones 1-5 over a window; [estimated] when the app's own scale was
/// used, [covered] the share with heart rate, [after] whether any lands later.
typedef HsWindowZones = ({Map<String, double> zoneMin, bool estimated, double covered, bool after});

/// Null under 80% cover, or with no scale to bin with.
typedef HsWindowZoner = Future<HsWindowZones?> Function(int start, int end, List<int>? bounds);

/// Set once the repository exists.
HsWindowZoner? hsZoner;

const String kHsZonesSentPref = 'hs_zones_sent';

List<int> hsFallbackBounds(num age) => const [];

Map<String, double> hsZoneMinutes(List<int> bpm, List<int> seconds, List<int> bounds) => const {};

class HsZones {
  HsZones({this.zoner, this.now = DateTime.now});
  final HsWindowZoner? zoner;
  final DateTime Function() now;

  bool allowed = false;

  void see(Object? reply) {}

  void forget() {}

  Future<Map<String, Object?>> fields(int start, int end) async => const {};

  Future<void> collectWindows(HsUploadQueue queue, List<HsRecorded> sessions) async {}
}
