// The weekly recap's claims, on synthetic data.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/recap_view.dart';
import 'package:openstrap_edge/hs/timeline.dart';
import 'package:openstrap_edge/ui2/trend.dart' show UsualRange;

// A Wednesday; the window is Thu 3 .. Wed 9 December 2026.
final _now = DateTime(2026, 12, 9, 18);

HsSession _s(
  int day,
  int minutes, {
  String kind = 'run',
  HsFrom from = HsFrom.run,
  int hour = 7,
}) {
  final start = DateTime(2026, 12, day, hour);
  return HsSession(
    start: start,
    end: start.add(Duration(minutes: minutes)),
    kind: kind,
    from: from,
  );
}

Map<String, dynamic> _row(HsSession s, double? metres, {String kind = 'run'}) =>
    {
      'start_ts': s.start.millisecondsSinceEpoch ~/ 1000,
      'end_ts': s.end.millisecondsSinceEpoch ~/ 1000,
      'kind': kind,
      'distance_m': metres,
    };

HsRecap _of({
  List<HsSession> sessions = const [],
  List<Map<String, dynamic>> imported = const [],
  HsProgressSeries series = const HsProgressSeries(),
}) => hsRecapOf(
  sessions: sessions,
  imported: imported,
  series: series,
  now: _now,
);

void main() {
  group('run', () {
    final a = _s(4, 36), b = _s(6, 31), c = _s(8, 74), old = _s(1, 60);

    test('kilometres only when every run has a stored distance', () {
      final r = _of(
        sessions: [c, b, a],
        imported: [_row(a, 6000), _row(b, 5200), _row(c, 13400)],
      ).run;
      expect(r.value, '24.6');
      expect(r.unit, 'km');
      expect(r.lead, '3 runs.');
      expect(r.rest, 'Your longest was 13.4 km.');
      expect(r.rows, [
        (day: 'Fri', value: '6.0 km'),
        (day: 'Sun', value: '5.2 km'),
        (day: 'Tue', value: '13.4 km'),
      ]);
    });

    test('one run without a distance: a count, never a partial total', () {
      final r = _of(
        sessions: [a, b],
        imported: [_row(a, 6000), _row(b, null)],
      ).run;
      expect(r.value, '2');
      expect(r.unit, 'runs');
      expect(r.lead, '1h 7m in total.');
      expect(r.rest, 'Distance is not recorded for every run.');
      expect(r.rows, [
        (day: 'Fri', value: '6.0 km'),
        (day: 'Sun', value: '31m'),
      ]);
    });

    test('further than the week before only when that week has distances', () {
      final r = _of(
        sessions: [c, old],
        imported: [_row(c, 13400), _row(old, 11000)],
      ).run;
      expect(
        r.rest,
        'Your longest, 13.4 km, was further than any in the 7 days before.',
      );
      expect(
        _of(sessions: [c, old], imported: [_row(c, 13400)]).run.rest,
        'Your longest was 13.4 km.',
      );
    });

    test('a short overlap does not lend its distance', () {
      final walk = _row(_s(4, 5), 400);
      expect(_of(sessions: [a], imported: [walk]).run.unit, 'run');
    });

    test('nothing recorded is a dash', () {
      final r = _of(sessions: [old]).run;
      expect(r.value, isNull);
      expect(r.lead, 'No runs recorded');
      expect(r.rows, isEmpty);
    });
  });

  group('gym', () {
    test('sessions and time, whoever recorded them', () {
      final g = _of(
        sessions: [
          _s(7, 65, kind: 'other', from: HsFrom.gym),
          _s(3, 47, kind: 'gym', from: HsFrom.strap),
          _s(2, 90, kind: 'gym', from: HsFrom.gym),
          _s(5, 90, kind: 'hockey', from: HsFrom.manual),
        ],
      ).gym;
      expect(g.value, '2');
      expect(g.unit, 'sessions');
      expect(g.lead, '1h 52m in total.');
      expect(g.rest, 'The longest was 1h 5m, on Monday.');
      expect(g.rows, [
        (day: 'Thu', value: '47m'),
        (day: 'Mon', value: '1h 5m'),
      ]);
    });

    test('nothing recorded is a dash', () {
      final g = _of().gym;
      expect(g.value, isNull);
      expect(g.lead, 'No gym sessions recorded');
    });
  });

  group('sleep', () {
    // Oldest first, today last.
    HsProgressSeries nights(List<double?> v) => HsProgressSeries(sleepMin: v);

    test('the mean of the recorded nights, gaps shown as dashes', () {
      final s = _of(series: nights([300, 456, 354, null, 480, 450, 438, 474]))
          .sleep;
      expect(s.value, '7.4');
      expect(s.lead, '6 of 7 nights recorded.');
      expect(s.rest, 'The shortest was Friday, 5.9 h.');
      expect(s.rows.length, 7);
      expect(s.rows.first, (day: 'Thu', value: '7.6 h'));
      expect(s.rows[2], (day: 'Sat', value: '–'));
    });

    test('under four nights there is no average', () {
      final s = _of(series: nights([450, null, null, 400])).sleep;
      expect(s.value, isNull);
      expect(s.lead, 'Only 2 of 7 nights recorded.');
      expect(s.rest, 'An average needs 4.');
      expect(_of().sleep.lead, 'No sleep recorded');
    });
  });

  group('together', () {
    HsProgressSeries series(double before) => HsProgressSeries(
      recovery: [for (var i = 0; i < 40; i++) i == 32 ? before : 80],
      strain: List.filled(40, 10),
      rhr: List.filled(40, 55),
      hrv: List.filled(40, 60),
      sleepMin: List.filled(40, 450),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(52, 70),
    );

    test('is the Progress score, with the move on seven days ago', () {
      final t = _of(series: series(70)).together;
      expect(t.value, '${hsProgressAt(series(70), 0).score}');
      expect(t.unit, '/100');
      expect(t.lead, 'Up 4');
      expect(t.rest, 'on seven days ago.');
      expect(_of(series: series(80)).together.rest, 'as seven days ago.');
      expect(_of(series: series(80)).together.lead, 'Same');
    });

    test('no score is a dash', () {
      final t = _of().together;
      expect(t.value, isNull);
      expect(t.lead, 'No number yet.');
      expect(t.rest, '0 of 3 parts scored.');
    });
  });
}
