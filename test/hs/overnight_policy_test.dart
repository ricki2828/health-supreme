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

  test('auto on locked firmware needs the flags to have tripped', () {
    bool locked({required bool tripped}) => wantsOvernightHr(
      mode: OvernightMode.auto,
      window: night,
      minuteOfDay: at(2),
      lockedFirmware: true,
      lockFlagsTripped: tripped,
    );
    expect(locked(tripped: false), isFalse);
    expect(locked(tripped: true), isTrue);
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

  test('coverage counts minutes, not samples, inside the span only', () {
    expect(hrCoveragePct([0, 1, 2, 60, 599, 600, -1], 0, 600), 30);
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
