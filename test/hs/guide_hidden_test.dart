// The three guides that lead through the Activity sub-tabs are left out of
// Help in the Health Supreme build, and listed in full upstream. Runs in the
// suite only (a _test file, cloud flag on); the `hsBuild` parameter makes both
// builds testable there. The flag-off page is covered by the Help test in
// activity_one_fix_golden.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/guides/guide_catalogue.dart';

void main() {
  test('Health Supreme build: the three Activity guides are absent', () {
    final ids = [
      for (final e in hsGuideEntries(kGuideCatalogue, hsBuild: true))
        e.guide.id,
    ];
    expect(ids, isNot(contains('delete-workout')));
    expect(ids, isNot(contains('start-workout')));
    expect(ids, isNot(contains('log-past-workout')));
    expect(ids.length, kGuideCatalogue.length - 3);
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
