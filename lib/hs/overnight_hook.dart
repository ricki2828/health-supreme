// An HR-only night in the shape the uploader takes.
library;

import 'collector.dart';
import 'overnight_nights.dart';
import 'overnight_policy.dart';
import 'overnight_service.dart';
import 'upload_queue.dart';

/// The upload body for [night] on its wake date [day], or null when it should
/// not be sent: capture switched off, too thin or short, or today's before noon,
/// which leaves a delayed offload time to score the night properly.
///
/// No sleep length: heart rate alone cannot take the time awake out of it.
HsMeasured? hsApproxMeasured(
  String day,
  HrOnlyNight night,
  DateTime now,
  OvernightMode mode,
) {
  if (mode == OvernightMode.off || !night.sendable) return null;
  final date = DateTime.tryParse(day);
  if (date == null ||
      now.isBefore(DateTime(date.year, date.month, date.day, 12))) {
    return null;
  }
  final mid = DateTime.fromMillisecondsSinceEpoch(
    (night.onsetSec + night.offsetSec) ~/ 2 * 1000,
  );
  return HsMeasured(
    day: day,
    source: 'strap',
    // The wake time: stable for a night, and older than any later Edge score.
    computedAt: DateTime.fromMillisecondsSinceEpoch(
      night.offsetSec * 1000,
      isUtc: true,
    ),
    coveragePct: night.coveragePct,
    rhr: night.rhr,
    sleepMidMin: mid.hour * 60 + mid.minute,
  );
}

/// The [HsApproxNight] hook. Null fast for a day with no overnight file.
Future<HsMeasured?> hsHrOnlyNight(String day) async {
  final mode = await overnightMode();
  if (mode == OvernightMode.off) return null;
  final night = await OvernightStore(
    await overnightDir(),
  ).night(day, await overnightWindow(day));
  return night == null
      ? null
      : hsApproxMeasured(day, night, DateTime.now(), mode);
}
