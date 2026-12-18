// The readiness brief HS caches for Run and Gym (readiness_brief_v1). Synthetic
// values only. The fixture is the contract's own file, copied byte for byte.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/readiness_brief.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';

void main() {
  final fixture = jsonDecode(File('test/fixtures/readiness_brief_v1.json').readAsStringSync()) as Map;
  final now = fixture['now'] as int;

  group('the contract, receiver side (accepts and rejects every case)', () {
    for (final c in fixture['cases'] as List) {
      test('${c['name']}', () {
        final reply = (c['reply'] as Map).cast<String, Object?>();
        expect(hsReadinessBriefValid(reply), c['valid']);
        if (c['valid'] == true) {
          expect(hsReadinessBriefStale(reply, now), c['stale']);
        }
      });
    }
    test('a reply that is not a map, or has a string number, is refused', () {
      expect(hsReadinessBriefValid(null), isFalse);
      expect(hsReadinessBriefValid('x'), isFalse);
      expect(hsReadinessBriefValid({'ok': true, 'v': 1, 'as_of': '1766096400', 'derive_version': 1}), isFalse);
      expect(hsReadinessBriefValid({'ok': true, 'v': 1, 'as_of': 5, 'derive_version': 1}), isFalse);
      expect(hsReadinessBriefValid({'ok': true, 'v': 1, 'as_of': 1766096400, 'derive_version': -1}), isFalse);
      expect(hsReadinessBriefValid({'ok': true, 'v': 1, 'as_of': 1766096400, 'derive_version': 1, 'hrv_ms': double.infinity}), isFalse);
      expect(hsReadinessBriefValid({'ok': true, 'v': 1, 'as_of': 1766096400, 'derive_version': 1, 'illness_watch': 'no'}), isFalse);
    });
  });

  group('the contract, writer side (what HS builds passes it)', () {
    Map<String, Object?> reply(String name) =>
        ((fixture['cases'] as List).firstWhere((c) => c['name'] == name)['reply'] as Map).cast<String, Object?>();
    Map<String, Object?> body(String name) => {...reply(name)}..remove('ok');

    test('full', () {
      final b = hsBuildReadinessBrief(
        nowSec: 1766096400,
        deriveVersion: 142,
        recoveryPct: 84,
        hrvMs: 68.0,
        hrvDeltaPct: 9.0,
        sleepMin: 462,
        sleepDebtMin: 20,
        strainToday: 4.2,
        strainLo: 13.0,
        strainHi: 15.5,
        illnessWatch: false,
        maxHrUsed: 188,
        restingHr: 52,
      );
      expect(b, body('full'));
      expect(hsReadinessBriefValid({'ok': true, ...b!}), isTrue);
    });
    test('minimal, recovery only and illness true', () {
      expect(hsBuildReadinessBrief(nowSec: 1766096400, deriveVersion: 142), body('minimal'));
      expect(hsBuildReadinessBrief(nowSec: 1766096400, deriveVersion: 142, recoveryPct: 34), body('recovery_only'));
      expect(
        hsBuildReadinessBrief(nowSec: 1766096400, deriveVersion: 142, recoveryPct: 40, illnessWatch: true),
        body('illness_true'),
      );
    });
  });

  group('absent and hostile inputs', () {
    Map<String, Object>? build({
      double? recovery,
      double? hrv,
      double? delta,
      double? sleep,
      double? debt,
      double? strain,
      double? lo,
      double? hi,
      bool? illness,
      double? maxHr,
      double? rhr,
      int version = 142,
      int at = 1766096400,
    }) =>
        hsBuildReadinessBrief(
          nowSec: at,
          deriveVersion: version,
          recoveryPct: recovery,
          hrvMs: hrv,
          hrvDeltaPct: delta,
          sleepMin: sleep,
          sleepDebtMin: debt,
          strainToday: strain,
          strainLo: lo,
          strainHi: hi,
          illnessWatch: illness,
          maxHrUsed: maxHr,
          restingHr: rhr,
        );

    test('unknown stays absent: nothing becomes 0 or false', () {
      final b = build()!;
      expect(b.keys.toSet(), {'v', 'as_of', 'derive_version'});
      expect(b.containsKey('illness_watch'), isFalse);
    });
    test('NaN, infinity and out-of-range values are left out, not clamped into a claim', () {
      final b = build(
        recovery: 140,
        hrv: double.nan,
        delta: 999,
        sleep: -5,
        debt: 2000,
        strain: 30,
        maxHr: 400,
        rhr: 5,
      )!;
      expect(b.keys.toSet(), {'v', 'as_of', 'derive_version'});
    });
    test('recovery is rounded to a whole percent', () {
      expect(build(recovery: 83.6)!['recovery_pct'], 84);
    });
    test('strain range needs both ends and lo <= hi, else neither', () {
      expect(build(lo: 13)!.containsKey('strain_lo'), isFalse);
      expect(build(hi: 13)!.containsKey('strain_hi'), isFalse);
      final bad = build(lo: 15.5, hi: 13)!;
      expect(bad.containsKey('strain_lo') || bad.containsKey('strain_hi'), isFalse);
      final ok = build(lo: 13, hi: 15.5)!;
      expect([ok['strain_lo'], ok['strain_hi']], [13.0, 15.5]);
    });
    test('resting rate is dropped when it is not below max rate', () {
      final b = build(maxHr: 105, rhr: 110)!;
      expect(b.containsKey('max_hr_used') || b.containsKey('resting_hr'), isFalse);
    });
    test('a bad version or clock gives no brief at all', () {
      expect(build(version: -1), isNull);
      expect(build(at: 5), isNull);
      expect(build(at: 5000000000), isNull);
    });
    test('whatever is built passes the receiver check', () {
      final b = build(recovery: 50, hrv: 40.5, sleep: 400.4, strain: 0, illness: false, rhr: 51.6)!;
      expect(hsReadinessBriefValid({'ok': true, ...b}), isTrue);
      expect(b['resting_hr'], 52);
      expect(b['sleep_min'], 400);
    });
  });

  group('what the rollup may say', () {
    const today = '2025-12-19', yesterday = '2025-12-18';
    bool? ill(Object? e, {bool settled = true}) =>
        hsBriefIllness(e, today: today, yesterday: yesterday, settled: settled);

    test('red on a scored night is true, a scored non-red night is false', () {
      expect(ill({'date': today, 'state': 'red', 'cusum': 4.2}), isTrue);
      expect(ill({'date': yesterday, 'state': 'red', 'cusum': 4.2}), isTrue);
      expect(ill({'date': today, 'state': 'green', 'cusum': 0.3}), isFalse);
      expect(ill({'date': today, 'state': 'yellow', 'cusum': 2.0}), isFalse);
    });
    test('a detector that abstained is unknown, never "well"', () {
      // illnessCusum: state green, no cusum, a note, when the baseline is short,
      // constant or too tight.
      expect(ill({'date': today, 'state': 'green', 'note': 'need_baseline:have=3,need=7'}), isNull);
      expect(ill({'date': today, 'state': 'green', 'note': 'degenerate_baseline:scale=0'}), isNull);
      expect(ill({'date': yesterday, 'state': 'green', 'note': 'baseline_dispersion_below_quantum'}), isNull);
      expect(ill({'date': today, 'state': 'green'}), isNull, reason: 'no cusum');
      expect(ill({'date': today, 'state': 'green', 'cusum': double.nan}), isNull);
      expect(ill({'date': today, 'state': 'green', 'cusum': 0.1, 'note': 'x'}), isNull);
      expect(ill({'date': today, 'state': 'orange', 'cusum': 1.0}), isNull);
    });
    test('unknown stays absent: no entry, unsettled today, an old night, a bad shape', () {
      expect(ill(null), isNull);
      expect(ill('red'), isNull);
      expect(ill({'date': today}), isNull);
      expect(ill({'date': today, 'state': 'green', 'cusum': 0.3}, settled: false), isNull);
      expect(ill({'date': '2025-12-10', 'state': 'red', 'cusum': 4.0}), isNull);
      // Yesterday's alert is not wiped by an unsettled today.
      expect(ill({'date': yesterday, 'state': 'red', 'cusum': 4.0}, settled: false), isTrue);
    });
    test('a target or debt is only served from a rollup built for today or yesterday', () {
      bool f(Object? d, {bool settled = true}) =>
          hsBriefCrossDayFresh(d, today: today, yesterday: yesterday, settled: settled);
      expect(f(today), isTrue);
      expect(f(yesterday), isTrue);
      expect(f('2025-12-14'), isFalse);
      expect(f(null), isFalse);
      // Today's rollup waits for the night to settle; yesterday's does not.
      expect(f(today, settled: false), isFalse);
      expect(f(yesterday, settled: false), isTrue);
    });
    test('today is the app\'s own day when it names one, else the phone\'s', () {
      final late = DateTime(2025, 12, 19, 23, 59);
      expect(hsBriefToday({'today_day': '2025-12-20'}, late), '2025-12-20');
      expect(hsBriefToday({'today_day': 'garbage'}, late), '2025-12-19');
      expect(hsBriefToday({'today_day': 5}, late), '2025-12-19');
      expect(hsBriefToday(null, late), '2025-12-19');
      expect(hsBriefToday(const {}, late), '2025-12-19');
    });
    test('sleep debt hours become minutes; junk is absent', () {
      expect(hsBriefSleepDebtMin({'value': {'debt_hours': 1.5}}), 90.0);
      expect(hsBriefSleepDebtMin({'value': {'debt_hours': -1}}), isNull);
      expect(hsBriefSleepDebtMin({'value': {'debt_hours': double.nan}}), isNull);
      expect(hsBriefSleepDebtMin({'value': '—'}), isNull);
      expect(hsBriefSleepDebtMin(null), isNull);
      expect(hsBriefSleepDebtMin({'note': 'need_baseline', 'value': {'debt_hours': 0}}), isNull);
    });
    test('the strain range is both ends of a real target, or nothing', () {
      expect(hsBriefStrainRange({'value': {'target_min': 13.0, 'target_max': 15.5}}), (lo: 13.0, hi: 15.5));
      expect(hsBriefStrainRange({'value': {'target_min': 13.0}}), isNull);
      expect(hsBriefStrainRange({'value': {'target_min': 15.5, 'target_max': 13.0}}), isNull);
      expect(hsBriefStrainRange({'value': {'target_min': 1, 'target_max': 40}}), isNull);
      expect(hsBriefStrainRange({'value': '—'}), isNull);
      expect(hsBriefStrainRange(null), isNull);
    });
    test('zero minutes asleep is not reported as a night', () {
      final i = hsBriefInputsFromSeries({'tst_min': {today: 0.0}}, today: today, yesterday: yesterday);
      expect(i.sleepMin, isNull);
      final j = hsBriefInputsFromSeries({'tst_min': {today: 430.0}}, today: today, yesterday: yesterday);
      expect(j.sleepMin, 430.0);
    });
  });

  group('inputs read from stored series', () {
    const today = '2025-12-19', yesterday = '2025-12-18';
    Map<String, Map<String, double>> series(Map<String, Map<String, double>> s) => s;

    test('only today and yesterday count; older rows are not "latest"', () {
      final i = hsBriefInputsFromSeries(
        series({
          'readiness': {'2025-12-10': 80},
          'rhr': {yesterday: 51.0},
        }),
        today: today,
        yesterday: yesterday,
      );
      expect(i.recovery, isNull);
      expect(i.restingHr, 51.0);
    });
    test('today beats yesterday', () {
      final i = hsBriefInputsFromSeries(
        series({
          'readiness': {yesterday: 60, today: 70},
        }),
        today: today,
        yesterday: yesterday,
      );
      expect(i.recovery, 70);
    });
    test('strain is today only', () {
      final i = hsBriefInputsFromSeries(
        series({
          'strain': {yesterday: 12},
        }),
        today: today,
        yesterday: yesterday,
      );
      expect(i.strainToday, isNull);
    });
    test('HRV against usual needs a week of earlier nights', () {
      Map<String, double> nights(int n) => {
            for (var d = 1; d <= n; d++) '2025-12-${(18 - d).toString().padLeft(2, '0')}': 50.0,
            today: 55.0,
          };
      final few = hsBriefInputsFromSeries(series({'rmssd': nights(6)}), today: today, yesterday: yesterday);
      expect(few.hrvMs, 55.0);
      expect(few.hrvDeltaPct, isNull);
      final enough = hsBriefInputsFromSeries(series({'rmssd': nights(7)}), today: today, yesterday: yesterday);
      expect(enough.hrvDeltaPct, closeTo(10.0, 1e-9));
    });
    test('nothing stored gives nothing, not zeros', () {
      final i = hsBriefInputsFromSeries(const {}, today: today, yesterday: yesterday);
      expect([i.recovery, i.hrvMs, i.restingHr, i.sleepMin, i.strainToday], everyElement(isNull));
    });
  });

  group('the writer', () {
    setUp(() {
      HsReadinessBrief.resetForTest();
      ResetGate.resetForTest();
    });
    tearDown(ResetGate.resetForTest);

    HsBriefInputs inputs() => const HsBriefInputs(recovery: 77);

    test('writes the brief it built and stamps the derive version', () async {
      final sent = <Map<String, Object>>[];
      await HsReadinessBrief.refresh(
        nowSec: 1766096400,
        read: (_) async => inputs(),
        send: (m) async => sent.add(m),
      );
      expect(sent, hasLength(1));
      expect(sent.single['recovery_pct'], 77);
      expect(sent.single['derive_version'], kHsBriefDeriveVersion);
      expect(sent.single['as_of'], 1766096400);
    });
    test('at most once a minute', () async {
      var n = 0;
      Future<void> go(int at) => HsReadinessBrief.refresh(
            nowSec: at,
            read: (_) async => inputs(),
            send: (m) async => n++,
          );
      await go(1766096400);
      await go(1766096459);
      expect(n, 1);
      await go(1766096461);
      expect(n, 2);
    });
    test('never throws into the caller, and a failure does not start the throttle', () async {
      var n = 0;
      await HsReadinessBrief.refresh(nowSec: 1766096400, read: (_) async => throw StateError('db'), send: (m) async => n++);
      await HsReadinessBrief.refresh(nowSec: 1766096401, read: (_) async => inputs(), send: (m) async => throw StateError('chan'));
      await HsReadinessBrief.refresh(nowSec: 1766096402, read: (_) async => inputs(), send: (m) async => n++);
      expect(n, 1);
    });
    test('nothing read at all still writes a minimal brief (replaces an older one)', () async {
      final sent = <Map<String, Object>>[];
      await HsReadinessBrief.refresh(nowSec: 1766096400, read: (_) async => const HsBriefInputs(), send: (m) async => sent.add(m));
      expect(sent.single.keys.toSet(), {'v', 'as_of', 'derive_version'});
    });

    test('"Delete everything" while a refresh is reading: nothing is written back', () async {
      final hold = Completer<HsBriefInputs?>();
      final sent = <Map<String, Object>>[];
      final refresh = HsReadinessBrief.refresh(
        nowSec: 1766096400,
        read: (_) => hold.future,
        send: (m) async => sent.add(m),
      );
      final cleared = HsReadinessBrief.clear();
      hold.complete(inputs());
      await Future.wait([refresh, cleared]);
      expect(sent, isEmpty);
    });
    test('a reset that started and ended during the read also blocks the write', () async {
      final hold = Completer<HsBriefInputs?>();
      final sent = <Map<String, Object>>[];
      final refresh = HsReadinessBrief.refresh(
        nowSec: 1766096400,
        read: (_) => hold.future,
        send: (m) async => sent.add(m),
      );
      ResetGate.enter();
      ResetGate.leave();
      hold.complete(inputs());
      await refresh;
      expect(sent, isEmpty);
    });
    test('nothing is read at all while a reset is running', () async {
      var reads = 0;
      ResetGate.enter();
      await HsReadinessBrief.refresh(nowSec: 1766096400, read: (_) async { reads++; return inputs(); }, send: (m) async {});
      expect(reads, 0);
    });
    test('a refresh after the wipe writes again', () async {
      await HsReadinessBrief.clear();
      final sent = <Map<String, Object>>[];
      await HsReadinessBrief.refresh(nowSec: 1766096400, read: (_) async => inputs(), send: (m) async => sent.add(m));
      expect(sent, hasLength(1));
    });

    test('a derive that finishes inside the minute still writes (force)', () async {
      var n = 0;
      Future<void> go(int at, {bool force = false}) => HsReadinessBrief.refresh(
            force: force,
            nowSec: at,
            read: (_) async => inputs(),
            send: (m) async => n++,
          );
      await go(1766096400);
      await go(1766096410);
      expect(n, 1);
      await go(1766096410, force: true);
      expect(n, 2);
    });
    test('a request that arrives mid-refresh is run again, not dropped', () async {
      final hold = Completer<void>();
      final sent = <int>[];
      var reads = 0;
      Future<HsBriefInputs?> read(int _) async {
        reads++;
        if (reads == 1) await hold.future;
        return HsBriefInputs(recovery: reads * 10.0);
      }

      final first = HsReadinessBrief.refresh(nowSec: 1766096400, read: read, send: (m) async => sent.add(m['recovery_pct']! as int));
      // The derive finishes while the first read is still going.
      final second = HsReadinessBrief.refresh(force: true, nowSec: 1766096405, read: read, send: (m) async => sent.add(m['recovery_pct']! as int));
      hold.complete();
      await Future.wait([first, second]);
      expect(sent, [10, 20]);
    });
    test('a forced refresh asked for the moment the last one ends still runs', () async {
      var n = 0;
      Future<void> go({bool force = false}) => HsReadinessBrief.refresh(
            force: force,
            nowSec: 1766096400,
            read: (_) async => inputs(),
            send: (m) async => n++,
          );
      await go().then((_) => go(force: true));
      await Future<void>.delayed(Duration.zero);
      expect(n, 2);
    });
    test('nothing to judge (no repository yet) leaves the cached brief alone', () async {
      var sends = 0;
      await HsReadinessBrief.refresh(nowSec: 1766096400, read: (_) async => null, send: (m) async => sends++);
      expect(sends, 0);
    });
  });
}
