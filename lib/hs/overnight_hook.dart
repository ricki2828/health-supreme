// An HR-only night in the shape the uploader takes.
library;

import 'collector.dart';
import 'overnight_nights.dart';
import 'overnight_service.dart';
import 'upload_queue.dart';

/// The upload body for [night] on its wake date [day], or null when it should
/// not be sent: too thin, or today's before the capture window has closed.
HsMeasured? hsApproxMeasured(String day, HrOnlyNight night, DateTime now) {
  if (!night.sendable) return null;
  final date = DateTime.tryParse(day);
  if (date == null ||
      now.isBefore(DateTime(date.year, date.month, date.day, 10))) {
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
    sleepMin: night.sleepMin,
    sleepMidMin: mid.hour * 60 + mid.minute,
  );
}

/// The [HsApproxNight] hook. Null fast for a day with no overnight file.
Future<HsMeasured?> hsHrOnlyNight(String day) async {
  final night = await OvernightStore(await overnightDir()).night(day);
  return night == null ? null : hsApproxMeasured(day, night, DateTime.now());
}
