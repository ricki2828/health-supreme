// The days the clocks change (23 h and 25 h): Today's calendar must still step
// exactly one date, and name the right weekday. Synthetic dates only.
//
// This only bites in a zone that has a clock change. The CI "Zone-dependent
// tests" step runs it under TZ=America/New_York and TZ=Pacific/Auckland; in the
// suite shards (UTC) it passes without proving anything.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/today_usual_view.dart';

const _initials = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

/// Calendar days from [from] to [to], by date only (no clock in it).
Iterable<DateTime> _dates(DateTime from, DateTime to) sync* {
  for (var d = from; !d.isAfter(to); d = DateTime(d.year, d.month, d.day + 1)) {
    yield d;
  }
}

/// Every date around the spring and autumn changes of the northern and southern
/// zones the suite is run under.
final _around = [
  ..._dates(DateTime(2026, 3, 1), DateTime(2026, 4, 12)),
  ..._dates(DateTime(2026, 9, 20), DateTime(2026, 11, 12)),
];

void main() {
  test('the date after a date is exactly one calendar day on, every day', () {
    for (final d in _around) {
      final next = DateTime(d.year, d.month, d.day + 1);
      expect(calendarDaysBetween(d, next), 1, reason: '$d');
      expect(
        calendarDaysBetween(
          DateTime(d.year, d.month, d.day, 23, 30),
          DateTime(next.year, next.month, next.day, 0, 30),
        ),
        1,
        reason: '$d late evening to just after midnight',
      );
      final label = dayLabelOf(d);
      final labelNext = dayLabelOf(next);
      expect(label == labelNext, isFalse, reason: '$d');
      expect(
        dayLabelBefore(labelNext, 1),
        label,
        reason: 'one day before $labelNext',
      );
    }
  });

  test('the strain week names the weekdays of the seven days before today', () {
    final series = HsProgressSeries(strain: List<double?>.filled(40, 9));
    for (final d in _around) {
      // Midnight and half past it are where subtracting 24 h goes wrong.
      for (final at in [
        DateTime(d.year, d.month, d.day),
        DateTime(d.year, d.month, d.day, 0, 30),
        DateTime(d.year, d.month, d.day, 9),
        DateTime(d.year, d.month, d.day, 23, 30),
      ]) {
        final want = [
          for (var i = 7; i >= 1; i--)
            _initials[DateTime.utc(d.year, d.month, d.day - i).weekday - 1],
        ];
        expect(
          hsUsualViewOf(series, at).week.labels,
          want,
          reason: 'the seven days before $at',
        );
      }
    }
  });
}
