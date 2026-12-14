// Pure rules for overnight live heart rate. Nothing here talks to a radio or a
// database; nothing is wired up yet.

enum OvernightMode { auto, always, off }

const int _day = 24 * 60;

/// A stretch of local clock time, in minutes after midnight. It may wrap.
class OvernightWindow {
  final int startMin;
  final int endMin;
  const OvernightWindow(this.startMin, this.endMin);

  /// Used when there is no sleep schedule: 21:00 to 10:00.
  static const fallback = OvernightWindow(21 * 60, 10 * 60);

  /// An hour either side of the schedule; [fallback] if either end is unknown.
  factory OvernightWindow.around({int? bedtimeMin, int? wakeMin}) =>
      bedtimeMin == null || wakeMin == null
      ? fallback
      : OvernightWindow((bedtimeMin - 60) % _day, (wakeMin + 60) % _day);

  int get lengthMin => (endMin - startMin) % _day;

  /// The start is inside, the end is not.
  bool contains(int minuteOfDay) => (minuteOfDay - startMin) % _day < lengthMin;
}

/// Whether history offload looks dead: nothing banked for 12 hours on locked
/// 50.43 firmware (which otherwise banks on every connect), 36 on anything
/// else. False before anything was ever banked.
bool offloadLooksDead({
  required int? lastBankedSec,
  required int nowSec,
  required bool lockedFirmware,
}) =>
    lastBankedSec != null &&
    nowSec - lastBankedSec > (lockedFirmware ? 12 : 36) * 3600;

/// Whether the phone should hold live heart rate right now.
bool wantsOvernightHr({
  required OvernightMode mode,
  required OvernightWindow window,
  required int minuteOfDay,
  bool offloadFailing = false,
  bool debugForce = false,
}) {
  if (debugForce) return true;
  if (mode == OvernightMode.off || !window.contains(minuteOfDay)) return false;
  return mode == OvernightMode.always || offloadFailing;
}

/// The window for a wake date: from 21:00 to an hour after the user's wake
/// alarm for that day, when it is a morning one. [OvernightWindow.fallback]
/// otherwise. The app has no bedtime setting to read.
OvernightWindow overnightWindowForAlarm(int? wakeMin) =>
    wakeMin == null || wakeMin < 3 * 60 || wakeMin > 13 * 60
    ? OvernightWindow.fallback
    : OvernightWindow(OvernightWindow.fallback.startMin, wakeMin + 60);

/// Epoch seconds the window covers for the wake date [day] ('yyyy-mm-dd').
(int, int) overnightSpan(String day, OvernightWindow window) {
  final d = DateTime.parse(day);
  final end =
      DateTime(
        d.year,
        d.month,
        d.day,
        0,
        window.endMin,
      ).millisecondsSinceEpoch ~/
      1000;
  return (end - window.lengthMin * 60, end);
}

/// How long to sleep before looking again.
Duration overnightRecheck({
  required OvernightWindow window,
  required int minuteOfDay,
  required OvernightMode mode,
  required bool wanted,
}) {
  if (wanted) return const Duration(minutes: 1);
  if (mode != OvernightMode.off && window.contains(minuteOfDay)) {
    return const Duration(minutes: 30);
  }
  final toStart = (window.startMin - minuteOfDay) % _day;
  return Duration(minutes: toStart == 0 ? _day : toStart);
}

/// Share (0-100) of the seconds in [fromSec, toSec) that have a heart rate.
/// [hrSecs] are the epoch seconds of samples with HR above zero.
double hrCoveragePct(Iterable<int> hrSecs, int fromSec, int toSec) {
  if (toSec <= fromSec) return 0;
  final seen = <int>{
    for (final s in hrSecs)
      if (s >= fromSec && s < toSec) s,
  };
  return 100 * seen.length / (toSec - fromSec);
}

/// Whether a night must be read from heart rate alone. Only the night's own
/// seconds count: motion from earlier in a longer look-back must not decide.
bool nightNeedsHrOnly(Iterable<int> motionSecs, int fromSec, int toSec) {
  if (toSec <= fromSec) return false;
  final seen = <int>{
    for (final s in motionSecs)
      if (s >= fromSec && s < toSec) s,
  };
  return seen.length < (toSec - fromSec) / 2;
}
