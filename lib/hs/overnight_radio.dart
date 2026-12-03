// The real radio: the standard Heart Rate service on the link the sync engine
// already holds. Nothing here connects, discovers or sends a command.
library;

import 'package:openstrap_protocol/openstrap_protocol.dart';

import '../ble/ble_engine.dart';
import 'overnight_capture.dart';
import 'overnight_nights.dart';

/// The app's sync engine, set when it is built.
BleEngine? hsEngine;

Future<HrFeed?> openBandHeartRate(void Function(HrSample) onSample) async {
  final sub = await hsEngine?.subscribeStandardHr((value) {
    final s = parseHeartRateMeasurement(value);
    if (s == null || s.contact == false) return;
    onSample(
      HrSample(DateTime.now().millisecondsSinceEpoch ~/ 1000, s.hr, s.rrMs),
    );
  });
  return sub == null ? null : HrFeed(done: sub.done, close: sub.close);
}
