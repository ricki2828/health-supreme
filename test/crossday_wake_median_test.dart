import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/crossday_pipeline.dart';

/// Thirty nights whose wake clock-minutes are [wakes], repeated in order.
/// Built from local DateTimes, so the clock read back is the same in any zone.
List<Map<String, dynamic>> _nights(List<int> wakes) => [
      for (var i = 0; i < 30; i++)
        () {
          final date = DateTime(2026, 5, 1 + i);
          final m = wakes[i % wakes.length];
          final wake =
              DateTime(2026, 5, 1 + i, m ~/ 60, m % 60).millisecondsSinceEpoch ~/
                  1000;
          return <String, dynamic>{
            'date': '${date.year}-${date.month.toString().padLeft(2, '0')}-'
                '${date.day.toString().padLeft(2, '0')}',
            'onset_sec': wake - 8 * 3600,
            'wake_sec': wake,
            'tst_min': 440,
            'efficiency': 92.0,
          };
        }(),
    ];

/// The typical wake the coach worked back from: bedtime plus time in bed is
/// what `wake` reports.
double _targetWake(List<int> wakes) {
  final coach =
      buildCrossDayBundle(_nights(wakes), const {})['sleep_coach'] as Map;
  return ((coach['wake'] as Map)['value'] as Map)['wake_min_of_day'] as double;
}

void main() {
  test('wakes either side of midnight average to midnight, not noon', () {
    // 23:30 and 00:30.
    final wake = _targetWake([23 * 60 + 30, 30]);
    expect((wake + 720) % 1440, closeTo(720, 1));
  });

  test('a mostly-before-midnight set stays before midnight', () {
    // 23:00, 23:40, 00:20.
    expect(_targetWake([23 * 60, 23 * 60 + 40, 20]), closeTo(23 * 60 + 40, 1));
  });

  test('ordinary morning wakes are the plain median', () {
    expect(_targetWake([6 * 60 + 30, 7 * 60, 7 * 60 + 45]), closeTo(420, 1));
  });
}
