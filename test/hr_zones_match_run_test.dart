// Health's heart-rate zones must be Run Supreme's. Owner, 11-Dec-2026: "Heart
// rate zones are inaccurate in health supreme. They're accurate in run
// supreme." The vectors here are Run's own (run-solo
// packages/run_engine/test/hr_zones_test.dart and max_hr_test.dart); the
// people behind them are synthetic.

import 'package:flutter_test/flutter_test.dart';

import 'package:openstrap_edge/compute/hr_max.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart'
    show LocalRepositoryImpl;
import 'package:openstrap_edge/hs_zone_colors.dart' show kHsZoneNames;
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/l10n/display_text.dart' show localizedText;
import 'package:openstrap_edge/ui2/charts.dart' show ZoneRows;

List<double> _lowers(dynamic set) => [
  for (final z in set.zones) (z.lower as num).toDouble(),
];

void main() {
  // Run's own words, zone 1 first (run-solo lib/theme/zones.dart). "Easy" used
  // to be zone 1 in Run and zone 2 here.
  test('the zones have Run\'s names, in every language', () {
    expect(kHsZoneNames, ['Easy', 'Steady', 'Tempo', 'Hard', 'Max']);
    expect(LocalRepositoryImpl.zoneNames, kHsZoneNames);
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      final words = [for (final n in kHsZoneNames) localizedText(l, n)];
      expect(words, [
        l.activityZonesNameEasy,
        l.activityZonesNameSteady,
        l.activityZonesNameTempo,
        l.activityZonesNameHard,
        l.activityZonesNameMax,
      ], reason: '$locale');
      expect(words.toSet(), hasLength(5), reason: '$locale: five words');
    }
  });

  group('the three methods give Run\'s bounds', () {
    test('reserve, rest 54 / max 188: 108, 134, 148, 161, 175', () {
      final z = trainingZones(
        age: 40,
        profile: {'max_hr': 188, 'resting_hr': 54, 'hr_zone_method': 'reserve'},
      )!;
      expect(_lowers(z), [108, 134, 148, 161, 175]);
      expect(z.maxHr, 188);
      expect(z.source, 'reserve');
    });

    test('percent of max is the default: typed 188', () {
      final z = trainingZones(age: 40, profile: {'max_hr': 188})!;
      final want = [94.0, 112.8, 131.6, 150.4, 169.2];
      for (var i = 0; i < 5; i++) {
        expect(_lowers(z)[i], closeTo(want[i], 1e-9), reason: 'Z${i + 1}');
      }
      expect(z.maxHr, 188);
      expect(z.source, 'typed');
    });

    test('custom: the Whoop zones for rest 54 / max 188 exactly', () {
      final z = trainingZones(
        age: 40,
        profile: {
          'max_hr': 188,
          'hr_zone_method': 'custom',
          'hr_zone_bounds': [108, 136, 149, 162, 176],
        },
      )!;
      expect(_lowers(z), [108, 136, 149, 162, 176]);
      expect(z.source, 'custom');
      // Z5's top is the resolved max, as Run shows it, not a 220 placeholder.
      expect(z.maxHr, 188);
    });

    test('reserve with no resting HR uses percent of max, as Run does', () {
      final z = trainingZones(
        age: 40,
        profile: {'max_hr': 188, 'hr_zone_method': 'reserve'},
      )!;
      expect(z.source, 'typed');
      expect(_lowers(z)[1], closeTo(112.8, 1e-9));
    });

    test('every bpm lands in Run\'s zone (from the Z1 floor up)', () {
      final cases = <(Map<String, dynamic>, HrZones)>[
        ({'max_hr': 188}, HrZones.percentMax(188)),
        ({'max_hr': 171}, HrZones.percentMax(171)),
        (
          {'max_hr': 188, 'resting_hr': 54, 'hr_zone_method': 'reserve'},
          HrZones.reserve(54, 188),
        ),
        (
          {
            'max_hr': 188,
            'hr_zone_method': 'custom',
            'hr_zone_bounds': [108, 136, 149, 162, 176],
          },
          HrZones.custom([136, 149, 162, 176], z1Floor: 108),
        ),
      ];
      for (final (profile, run) in cases) {
        final z = trainingZones(age: 40, profile: profile)!;
        for (var hr = run.z1Floor.ceil(); hr <= 230; hr++) {
          expect(
            z.zoneNumber(hr.toDouble()),
            run.zoneOf(hr),
            reason: '$profile hr $hr',
          );
        }
      }
    });

    test('below the Z1 floor is outside every zone (Health keeps zone 0)', () {
      // Run's in-run tracker calls this Z1; Health bins the whole waking day,
      // where it would make every seated minute "Z1".
      final z = trainingZones(age: 40, profile: {'max_hr': 188})!;
      expect(z.zoneNumber(93), 0);
      expect(z.zoneNumber(94), 1);
    });
  });

  group(
    'max HR resolves as Run does: max(typed ?? 220 − age ?? 190, observed)',
    () {
      test('no typed max: 220 − age (not Tanaka 208 − 0.7·age)', () {
        final z = trainingZones(age: 30)!;
        expect(z.maxHr, 190);
        expect(z.source, 'age');
        expect(_lowers(z)[1], closeTo(114, 1e-9)); // Run: max 190 → 114
        expect(resolveMaxHr(age: 30).maxHr, 190);
      });

      test('no age and nothing typed: 190', () {
        final r = resolveMaxHr();
        expect(r.maxHr, 190);
        expect(r.source, MaxHrSource.fallback);
        expect(trainingZones()?.maxHr, 190);
      });

      test('typed wins over age', () {
        final r = resolveMaxHr(age: 30, typedMaxHr: 170);
        expect((r.maxHr, r.source), (170, MaxHrSource.typed));
      });

      test('an observed ceiling above the base wins, inside Run\'s guard', () {
        // Typed 185: up to +15 is applied.
        expect(
          resolveMaxHr(typedMaxHr: 185, observedCeilingBpm: 192).maxHr,
          192,
        );
        expect(
          resolveMaxHr(typedMaxHr: 185, observedCeilingBpm: 180).maxHr,
          185,
        );
        // Age 40 → 180: up to +10, and never above 200, without a typed max.
        final ok = resolveMaxHr(age: 40, observedCeilingBpm: 186);
        expect((ok.maxHr, ok.source), (186, MaxHrSource.observed));
      });

      test('an observed ceiling past the guard is shown, not used', () {
        final typed = resolveMaxHr(typedMaxHr: 185, observedCeilingBpm: 201);
        expect(typed.maxHr, 185);
        expect(typed.observedHeldBack, 201);
        final untyped = resolveMaxHr(age: 40, observedCeilingBpm: 195);
        expect(untyped.maxHr, 180);
        expect(untyped.observedHeldBack, 195);
      });
    },
  );

  group('saved settings', () {
    test('bounds saved before there was a method still apply, as custom', () {
      final z = trainingZones(
        age: 30,
        profile: {
          'hr_zone_bounds': [100, 120, 140, 160, 180],
        },
      )!;
      expect(_lowers(z), [100, 120, 140, 160, 180]);
      expect(z.source, 'custom');
    });

    test('choosing a method stops old bounds winning', () {
      final z = trainingZones(
        age: 30,
        profile: {
          'hr_zone_method': 'percent_max',
          'hr_zone_bounds': [100, 120, 140, 160, 180],
        },
      )!;
      expect(z.source, 'age');
    });

    test('the day derive sees the typed max and the method', () {
      final m = Profile.fromMap({
        'age': 40,
        'max_hr': 188,
        'resting_hr': 54,
        'hr_zone_method': 'reserve',
      }).toMap();
      expect(m['max_hr'], 188);
      expect(m['hr_zone_method'], 'reserve');
      expect(_lowers(trainingZones(age: 40, profile: m)!), [
        108,
        134,
        148,
        161,
        175,
      ]);
    });
  });

  group('the zones\' resting HR', () {
    test('its own key wins and reaches the day derive', () {
      final m = Profile.fromMap({
        'age': 40,
        'max_hr': 188,
        'resting_hr': 60,
        'zone_resting_hr': 54,
        'hr_zone_method': 'reserve',
      }).toMap();
      expect(m['zone_resting_hr'], 54);
      // Strain's resting HR is left alone.
      expect(m['resting_hr'], 60);
      expect(_lowers(trainingZones(age: 40, profile: m)!), [
        108,
        134,
        148,
        161,
        175,
      ]);
    });
  });

  group('ranges print as Run prints them', () {
    // Max 188: bottoms 94, 112.8, 131.6, 150.4, 169.2. Run shows
    // 94–112, 113–131, 132–150, 151–169: each bottom rounded UP, because
    // 150 bpm is below 150.4 and so is still zone 3.
    const lowers = [94.0, 112.8, 131.6, 150.4, 169.2];
    test('a bpm is never printed in a zone it is not in', () {
      expect(ZoneRows.range(lowers, 0), '94–112 bpm');
      expect(ZoneRows.range(lowers, 1), '113–131 bpm');
      expect(ZoneRows.range(lowers, 2), '132–150 bpm');
      expect(ZoneRows.range(lowers, 3), '151–169 bpm');
      expect(ZoneRows.range(lowers, 4), '170+ bpm');
    });
  });
}
