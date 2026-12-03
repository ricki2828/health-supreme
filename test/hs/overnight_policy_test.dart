import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overnight_policy.dart';

void main() {
  int at(int h, [int m = 0]) => h * 60 + m;
  const night = OvernightWindow.fallback;

  bool wants(OvernightMode mode, int minute, {bool failing = false}) =>
      wantsOvernightHr(
        mode: mode,
        window: night,
        minuteOfDay: minute,
        offloadFailing: failing,
      );

  test('the window wraps midnight, start in, end out', () {
    expect(night.contains(at(20, 59)), isFalse);
    expect(night.contains(at(21)), isTrue);
    expect(night.contains(at(0)), isTrue);
    expect(night.contains(at(9, 59)), isTrue);
    expect(night.contains(at(10)), isFalse);
  });

  test('a schedule gets an hour either side, a half schedule the default', () {
    final w = OvernightWindow.around(bedtimeMin: at(0, 30), wakeMin: at(7));
    expect([w.startMin, w.endMin], [at(23, 30), at(8)]);
    final half = OvernightWindow.around(bedtimeMin: at(22));
    expect([half.startMin, half.endMin], [at(21), at(10)]);
  });

  test('off, always and auto', () {
    expect(wants(OvernightMode.off, at(2), failing: true), isFalse);
    expect(wants(OvernightMode.always, at(2)), isTrue);
    expect(wants(OvernightMode.always, at(12)), isFalse);
    expect(wants(OvernightMode.auto, at(2)), isFalse);
    expect(wants(OvernightMode.auto, at(2), failing: true), isTrue);
    expect(wants(OvernightMode.auto, at(12), failing: true), isFalse);
  });

  test('offload is dead after 12 h on locked firmware, 36 h otherwise', () {
    const now = 1000000;
    bool dead(int? hoursAgo, {required bool locked}) => offloadLooksDead(
      lastBankedSec: hoursAgo == null ? null : now - hoursAgo * 3600,
      nowSec: now,
      lockedFirmware: locked,
    );
    expect(dead(11, locked: true), isFalse);
    expect(dead(13, locked: true), isTrue);
    expect(dead(13, locked: false), isFalse);
    expect(dead(37, locked: false), isTrue);
    expect(dead(null, locked: true), isFalse);
  });

  test('a morning wake alarm ends the window an hour later', () {
    expect(overnightWindowForAlarm(at(6, 30)).endMin, at(7, 30));
    expect(overnightWindowForAlarm(null).endMin, at(10));
    expect(overnightWindowForAlarm(at(15)).endMin, at(10));
    final (from, to) = overnightSpan('2026-12-04', night);
    expect(to - from, 13 * 3600);
  });

  test('sleeps to the next window start when there is nothing to do', () {
    Duration next(OvernightMode mode, int minute, {bool wanted = false}) =>
        overnightRecheck(
          window: night,
          minuteOfDay: minute,
          mode: mode,
          wanted: wanted,
        );
    expect(next(OvernightMode.auto, at(12)), const Duration(hours: 9));
    expect(next(OvernightMode.auto, at(23)), const Duration(minutes: 30));
    expect(next(OvernightMode.off, at(23)), const Duration(hours: 22));
    expect(
      next(OvernightMode.always, at(23), wanted: true),
      const Duration(minutes: 1),
    );
  });

  test('the debug switch forces it on at any hour', () {
    expect(
      wantsOvernightHr(
        mode: OvernightMode.off,
        window: night,
        minuteOfDay: at(12),
        debugForce: true,
      ),
      isTrue,
    );
  });

  test('coverage counts each second once, inside the span only', () {
    expect(hrCoveragePct([0, 1, 1, 2, 10, -1], 0, 10), 30);
    expect(hrCoveragePct(const [], 0, 600), 0);
    expect(hrCoveragePct([1], 10, 10), 0);
  });

  test('stale motion before a full-HR night does not hide it', () {
    const from = 100000, to = from + 8 * 3600;
    final stale = [for (var s = from - 40 * 3600; s < from - 3600; s++) s];
    expect(nightNeedsHrOnly(stale, from, to), isTrue);
    final worn = [for (var s = from; s < to; s++) s];
    expect(nightNeedsHrOnly(worn, from, to), isFalse);
  });
}
