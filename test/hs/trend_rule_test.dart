// The trend rule against the shared vectors (synthetic, made up) and the
// boundaries that decide it. Pure Dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/today_usual_view.dart' show hsQuartileBand;
import 'package:openstrap_edge/hs/trend_rule.dart';
import 'package:openstrap_edge/l10n/decimal_text.dart' show displayFixed;

const _keyOf = {
  'hrv': 'hrv',
  'rhr': 'resting_hr',
  'sleep': 'sleep',
  'rec': 'readiness',
  'br': 'resp_rate',
};

List<double?> _flat(int n, double week, {double Function(int)? usual}) => [
  for (var i = 0; i < n; i++)
    i >= n - 7 ? week : (usual?.call(i) ?? 50.0 + i % 5),
];

TrendReading _now(List<double?> s) => trendReadingAt(s, s.length - 1);

void main() {
  // displayFixed reads the app's language, which needs a binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the shared vectors', () {
    final raw = jsonDecode(
      File('test/hs/trend_vectors.json').readAsStringSync(),
    ) as List;
    for (final v in raw.cast<Map<String, dynamic>>()) {
      test(v['name'] as String, () {
        final nights = [
          for (final x in v['nights'] as List) (x as num?)?.toDouble(),
        ];
        final r = _now(nights);
        final head = (v['headline'] as num?)?.toDouble();
        final band = (v['band'] as List?)?.cast<num>();
        final prev = (v['previous'] as num?)?.toDouble();
        if (head == null) {
          expect(r.headline, isNull);
        } else {
          expect(r.headline, closeTo(head, 1e-6));
        }
        if (band == null) {
          expect(r.usual, isNull);
        } else {
          expect(r.usual, isNotNull);
          expect(r.usual!.lo, closeTo(band[0].toDouble(), 1e-6));
          expect(r.usual!.hi, closeTo(band[1].toDouble(), 1e-6));
        }
        if (prev == null) {
          expect(r.previous, isNull);
        } else {
          expect(r.previous, closeTo(prev, 1e-6));
        }
        final verdict = switch (r.side) {
          null => 'Building',
          TrendSide.below => 'Below your usual',
          TrendSide.inside => 'In your usual',
          TrendSide.above => 'Above your usual',
        };
        expect(verdict, v['verdict']);
        // The same verdict once the displayed step counts too.
        expect(
          trendReadingAt(
            nights,
            nights.length - 1,
            step: trendStepFor(_keyOf[v['metric']]!),
          ).side,
          r.side,
        );
        expect(trendGood(r.side, _keyOf[v['metric']]!), v['good']);
      });
    }
  });

  group('the headline needs 4 of the last 7 nights', () {
    test('3 nights: no headline', () {
      final r = _now([null, null, null, null, 50, 51, 52]);
      expect(r.headline, isNull);
      expect(r.side, isNull);
    });
    test('4 nights: a headline, the average of the four', () {
      final r = _now([null, null, null, 49, 50, 51, 52]);
      expect(r.headline, closeTo(50.5, 1e-9));
      expect(r.usual, isNull);
      expect(r.side, isNull);
    });
  });

  group('the usual needs 14 nights before the 7, so it starts at 21', () {
    test('20 nights: still building', () {
      final r = _now(_flat(20, 51));
      expect(r.headline, closeTo(51, 1e-9));
      expect(r.usual, isNull);
    });
    test('21 nights: the usual appears', () {
      final r = _now(_flat(21, 51));
      expect(r.usual, isNotNull);
      expect(r.usual!.lo, closeTo(51, 1e-9));
      expect(r.usual!.hi, closeTo(53, 1e-9));
    });
    test('the usual never includes the headline\'s own 7 nights', () {
      final a = _flat(35, 52);
      final b = [...a.sublist(0, 28), ...List<double?>.filled(7, 90)];
      expect(_now(a).usual!.lo, _now(b).usual!.lo);
      expect(_now(a).usual!.hi, _now(b).usual!.hi);
    });
  });

  group('moved means outside by MORE than a quarter of the width', () {
    // The band does not depend on the week, so one flat 35 nights gives it.
    final base = _now(_flat(35, 52)).usual ?? const TrendBand(51, 53);
    final quarter = base.width / 4;
    test('just inside the margin above', () {
      expect(_now(_flat(35, base.hi + quarter - .01)).side, TrendSide.inside);
    });
    test('just outside the margin above', () {
      expect(_now(_flat(35, base.hi + quarter + .01)).side, TrendSide.above);
    });
    test('just inside the margin below', () {
      expect(_now(_flat(35, base.lo - quarter + .01)).side, TrendSide.inside);
    });
    test('just outside the margin below', () {
      expect(_now(_flat(35, base.lo - quarter - .01)).side, TrendSide.below);
    });
  });

  group('a gap is a gap', () {
    test(
      'gaps in the week and in the usual: the average uses what is there',
      () {
        final s = _flat(40, 60);
        s[38] = null;
        s[37] = null;
        s[10] = null;
        s[11] = null;
        final r = _now(s);
        expect(r.headline, closeTo(60, 1e-9));
        expect(r.usual, isNotNull);
        expect(r.side, TrendSide.above);
      },
    );
    test('only 3 nights this week: no headline, the usual stays', () {
      final s = _flat(40, 60);
      for (final i in [33, 34, 35, 36]) {
        s[i] = null;
      }
      final r = _now(s);
      expect(r.headline, isNull);
      expect(r.usual, isNotNull);
      expect(r.side, isNull);
    });
    test('a missing night is never read as zero', () {
      final s = _flat(40, 60);
      s[39] = null;
      expect(_now(s).headline, closeTo(60, 1e-9));
    });
  });

  group('the same rule at every past night', () {
    test('trendReadings agrees with trendReadingAt', () {
      final s = [
        for (var i = 0; i < 50; i++) i % 11 == 0 ? null : 50.0 + (i * 7) % 9,
      ];
      final all = trendReadings(s);
      expect(all.length, s.length);
      for (var i = 0; i < s.length; i++) {
        final one = trendReadingAt(s, i);
        expect(all[i].headline, one.headline, reason: 'night $i');
        expect(all[i].usual?.lo, one.usual?.lo, reason: 'night $i');
        expect(all[i].side, one.side, reason: 'night $i');
      }
    });
    test('an early night does not read before the first slot', () {
      final s = List<double?>.filled(30, 55);
      expect(trendReadingAt(s, 2).headline, isNull);
      expect(trendReadingAt(s, 3).headline, closeTo(55, 1e-9));
      expect(trendReadingAt(s, 3).previous, isNull);
    });
  });

  test('the quartiles are the ones Today\'s usual uses', () {
    final v = [for (var i = 0; i < 25; i++) 40.0 + (i * 13) % 17 + i / 7];
    final mine = trendUsualOf(v)!;
    final theirs = hsQuartileBand(v).band!;
    expect(mine.lo, closeTo(theirs.lo, 1e-9));
    expect(mine.hi, closeTo(theirs.hi, 1e-9));
    expect(trendUsualOf(v.take(kTrendUsualMin - 1)), isNull);
  });

  test('which way is good', () {
    expect(trendGood(TrendSide.above, 'hrv'), isTrue);
    expect(trendGood(TrendSide.below, 'hrv'), isFalse);
    expect(trendGood(TrendSide.above, 'resting_hr'), isFalse);
    expect(trendGood(TrendSide.below, 'resting_hr'), isTrue);
    expect(trendGood(TrendSide.above, 'resp_rate'), isNull);
    expect(trendGood(TrendSide.inside, 'hrv'), isNull);
    expect(trendGood(null, 'hrv'), isNull);
  });

  group('moved needs one displayed unit outside the usual, once rounded', () {
    // 28 flat nights, then a week at [week].
    List<double?> flat(double usual, double week) => [
      for (var i = 0; i < 35; i++) i >= 28 ? week : usual,
    ];
    TrendSide? side(String key, double usual, double week) =>
        trendReadingAt(flat(usual, week), 34, step: trendStepFor(key)).side;

    test('the named minimums', () {
      expect(trendStepFor('hrv'), 1);
      expect(trendStepFor('resting_hr'), 1);
      expect(trendStepFor('sleep'), 1);
      expect(trendStepFor('readiness'), 1);
      expect(trendStepFor('resp_rate'), 0.1);
    });

    test('a zero-width band: under half a bpm out is not "0 bpm over"', () {
      expect(side('resting_hr', 50, 50.4), TrendSide.inside);
      expect(side('resting_hr', 50, 49.6), TrendSide.inside);
    });

    test('a bpm out is moved, either way', () {
      expect(side('resting_hr', 50, 51), TrendSide.above);
      expect(side('resting_hr', 50, 49), TrendSide.below);
    });

    test('just under half a unit stays inside', () {
      expect(side('hrv', 50, 50.49), TrendSide.inside);
      expect(side('hrv', 50, 50.51), TrendSide.above);
      expect(side('sleep', 420, 420.4), TrendSide.inside);
      expect(side('sleep', 420, 420.6), TrendSide.above);
    });

    test('breathing counts in tenths', () {
      expect(side('resp_rate', 14.6, 14.64), TrendSide.inside);
      expect(side('resp_rate', 14.6, 14.66), TrendSide.above);
      expect(side('resp_rate', 14.6, 14.54), TrendSide.below);
    });

    test('with no minimum the old rule still holds', () {
      expect(trendReadingAt(flat(50, 50.4), 34).side, TrendSide.above);
    });
  });

  group('the minimum move is worked out on what is displayed', () {
    test('a tie rounds the way the page prints it', () {
      const step = 0.1;
      for (final v in [14.45, 14.55, 14.4, 14.5, 14.96, 9.95]) {
        expect(
          trendSteps(v, step) / 10,
          double.parse(displayFixed(v, 1)),
          reason: '$v',
        );
      }
      expect(trendSteps((14.4 + 14.4 + 14.5 + 14.5) / 4, step), 144);
    });

    // Not 14.55: seven of those average a hair under the tie, which the page
    // prints as 14.5, and then one step below 14.6 is the true reading.
    test('breathing: usual 14.6, a week of 14.56 reads in your usual', () {
      final s = [for (var i = 0; i < 35; i++) i >= 28 ? 14.56 : 14.6];
      final r = trendReadingAt(s, 34, step: trendStepFor('resp_rate'));
      expect(r.side, TrendSide.inside);
      expect(r.steps, 0);
    });

    test('resting HR: usual 51.2 to 52.6, a week of 53.2 reads inside', () {
      final s = <double?>[
        for (var i = 0; i < 28; i++) i < 14 ? 51.2 : 52.6,
        for (var i = 0; i < 7; i++) 53.2,
      ];
      final r = trendReadingAt(s, 34, step: trendStepFor('resting_hr'));
      expect(r.usual!.lo, closeTo(51.2, 1e-9));
      expect(r.usual!.hi, closeTo(52.6, 1e-9));
      expect(r.side, TrendSide.inside, reason: '53 against 53 as shown');
      // 53.6 shows as 54, a whole bpm past 53, and is moved.
      final r2 = trendReadingAt(
        [...s.take(28), for (var i = 0; i < 7; i++) 53.6],
        34,
        step: trendStepFor('resting_hr'),
      );
      expect(r2.side, TrendSide.above);
      expect(r2.steps, 1);
    });

    test('the step count is the number the page writes', () {
      final s = [for (var i = 0; i < 35; i++) i >= 28 ? 54.0 : 50.0];
      final r = trendReadingAt(s, 34, step: trendStepFor('hrv'));
      expect(r.side, TrendSide.above);
      expect(r.steps, 4);
      final b = [for (var i = 0; i < 35; i++) i >= 28 ? 14.2 : 14.6];
      final rb = trendReadingAt(b, 34, step: trendStepFor('resp_rate'));
      expect(rb.side, TrendSide.below);
      expect(rb.steps, 4);
    });

    test('no step given: only the quarter-width margin decides', () {
      final s = [for (var i = 0; i < 35; i++) i >= 28 ? 50.4 : 50.0];
      final r = trendReadingAt(s, 34);
      expect(r.side, TrendSide.above);
      expect(r.steps, isNull);
    });
  });
}
