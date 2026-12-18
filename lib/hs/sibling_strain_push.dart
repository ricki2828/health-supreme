// Tells Run and Gym the strain the band measured for their sessions.
library;

import 'package:sqflite/sqflite.dart';

import 'run_strain.dart';

enum HsStrainResult { sent, notInstalled, rejectedCaller, rejectedPayload, error }

typedef HsStrainTransport = Future<HsStrainResult> Function(String pkg, Map<String, Object> extras);

/// Which allowlisted sibling packages are installed.
typedef HsStrainInstalled = Future<Set<String>> Function();

const Map<String, List<String>> kHsStrainTargets = {
  'run': ['app.runsupreme', 'app.runsolo.dogfood'],
  'gym': ['app.gymsupreme', 'app.gymsupreme.dogfood'],
};

const String kHsStrainPushPref = 'hs_strain_push';

Map<String, Object>? hsBuildStrainPayload({
  required String app,
  required String id,
  required int start,
  required int end,
  required double? strain,
  required double covered,
  required bool isFinal,
  required int scoredAt,
  required int now,
}) =>
    null;

bool hsStrainPayloadValid(Map<String, Object?> p, {required int now}) => false;

class HsStrainPush {
  HsStrainPush._();

  static void resetForTest() {}

  static Future<void> run({
    required DatabaseExecutor db,
    required HsWindowScorer? score,
    int? nowSec,
    HsStrainTransport? transport,
    HsStrainInstalled? installed,
  }) async {}
}
