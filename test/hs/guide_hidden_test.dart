// The three guides that lead through the Activity sub-tabs, and the heart-rate
// zones one (it starts at the old Strain ring), are left out of Help in the
// Health Supreme build, and listed in full upstream. Runs in the
// suite only (a _test file, cloud flag on); the `hsBuild` parameter makes both
// builds testable there. The flag-off page is covered by the Help test in
// activity_one_fix_golden.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/guides/guide_catalogue.dart';

void main() {
  test('Health Supreme build: the guides it cannot follow are absent', () {
    final ids = [
      for (final e in hsGuideEntries(kGuideCatalogue, hsBuild: true))
        e.guide.id,
    ];
    expect(ids, isNot(contains('delete-workout')));
    expect(ids, isNot(contains('start-workout')));
    expect(ids, isNot(contains('log-past-workout')));
    expect(ids, isNot(contains('heart-rate-zones')));
    expect(ids.length, kGuideCatalogue.length - 4);
    // Nothing else is hidden, and no group is left empty.
    for (final g in helpGroups(
      hsGuideEntries(kGuideCatalogue, hsBuild: true),
      null,
    )) {
      expect(g.entries, isNotEmpty);
    }
  });

  test('upstream build: all eight guides, unchanged', () {
    final all = hsGuideEntries(kGuideCatalogue, hsBuild: false);
    expect(all.length, 8);
    expect(
      [for (final e in all) e.guide.id],
      [for (final e in kGuideCatalogue) e.guide.id],
    );
  });
}
