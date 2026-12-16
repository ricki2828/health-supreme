// Where a trend's days change source (WHOOP import PR 2). Made-up day labels.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/source_seam.dart';

void main() {
  const own = ['2026-02-01', '2026-02-02', '2026-02-03'];
  const imp = ['2026-01-29', '2026-01-30', '2026-01-31'];

  test('a series that never imported has no break and no imported day', () {
    expect(sourceBreakDays(own, const {}), isEmpty);
    expect(importedDaysOf(own, const {}), isEmpty);
  });

  test('imported then own: the break is the first own day', () {
    final all = [...imp, ...own];
    expect(sourceBreakDays(all, imp.toSet()), ['2026-02-01']);
    expect(importedDaysOf(all, imp.toSet()), imp);
  });

  test('dates out of order give the same answer', () {
    final all = [...own, ...imp];
    expect(sourceBreakDays(all, imp.toSet()), ['2026-02-01']);
  });

  test('a gap between the runs is still one break, at the next night', () {
    expect(
      sourceBreakDays(
        ['2026-01-10', '2026-01-11', '2026-02-20'],
        {'2026-01-10', '2026-01-11'},
      ),
      ['2026-02-20'],
    );
  });

  test('every change of source is a break', () {
    expect(
      sourceBreakDays(
        ['2026-03-01', '2026-03-02', '2026-03-03', '2026-03-04'],
        {'2026-03-02', '2026-03-03'},
      ),
      ['2026-03-02', '2026-03-04'],
    );
  });

  test('imported days outside the series are not reported', () {
    expect(importedDaysOf(own, {'2020-01-01'}), isEmpty);
  });
}
