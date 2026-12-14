// The hero's time: spans that overlap are counted once, per day.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/activity_one.dart';

typedef _Span = ({DateTime start, Duration duration});

final DateTime _end = DateTime(2026, 11, 24);

_Span _s(int daysAgo, int hour, int minute, int minutes) => (
  start: DateTime(2026, 11, 24 - daysAgo, hour, minute),
  duration: Duration(minutes: minutes),
);

void main() {
  test('own 60 minutes and an import of the same 60 are one hour', () {
    final days = hsDayTimes([_s(1, 18, 0, 60), _s(1, 18, 0, 60)], _end);
    expect(days[5], const Duration(minutes: 60));
    expect(HsLoadHero.total(days), const Duration(minutes: 60));
  });

  test('after Keep both the copy is still not added again', () {
    // The kept copy is a second row over the same time.
    final days = hsDayTimes([
      _s(2, 7, 0, 30),
      _s(2, 7, 0, 30),
      _s(2, 7, 0, 30),
    ], _end);
    expect(days[4], const Duration(minutes: 30));
  });

  test('a partial overlap adds only the part not already counted', () {
    final days = hsDayTimes([_s(1, 18, 0, 60), _s(1, 18, 30, 60)], _end);
    expect(days[5], const Duration(minutes: 90));
  });

  test('separate sessions, on one day and on two, still add up', () {
    final days = hsDayTimes([
      _s(1, 7, 0, 30),
      _s(1, 18, 0, 60),
      _s(3, 9, 0, 40),
    ], _end);
    expect(days[5], const Duration(minutes: 90));
    expect(days[3], const Duration(minutes: 40));
    expect(HsLoadHero.total(days), const Duration(minutes: 130));
  });

  test('a day outside the seven is left out; today is the last slot', () {
    final days = hsDayTimes([_s(0, 6, 0, 20), _s(7, 6, 0, 99)], _end);
    expect(days[6], const Duration(minutes: 20));
    expect(HsLoadHero.total(days), const Duration(minutes: 20));
  });
}
