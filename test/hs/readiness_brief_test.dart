// The readiness brief HS caches for Run and Gym (readiness_brief_v1). Synthetic
// values only. The fixture is the contract's own file, copied byte for byte.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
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

  group('the score and max heart rate', () {
    Map<String, Object> build({HsBriefScore? score, double? maxHr}) =>
        hsBuildReadinessBrief(nowSec: 1766096400, deriveVersion: 142, score: score, maxHrUsed: maxHr)!;

    test('what is built is the contract case, and passes the receiver', () {
      final want = ((fixture['cases'] as List).firstWhere((c) => c['name'] == 'score_full')['reply'] as Map)
          .cast<String, Object?>();
      final b = build(score: const HsBriefScore(day: '2025-12-18', score: 71, delta: -4, parts: 3, of: 3));
      expect({'ok': true, ...b}, want);
      expect(hsReadinessBriefValid({'ok': true, ...b}), isTrue);
    });
    test('a day with no score says so: the day, no number, no change', () {
      final b = build(score: const HsBriefScore(day: '2025-12-18', delta: 5, parts: 1, of: 3));
      expect(b['score_day'], '2025-12-18');
      expect(b.containsKey('score') || b.containsKey('score_delta'), isFalse);
      expect(hsReadinessBriefValid({'ok': true, ...b}), isTrue);
    });
    test('a day that is not a real date carries nothing', () {
      for (final day in ['2025-02-30', '2025-13-01', '20251218', '', '2025-12-18\n']) {
        expect(build(score: HsBriefScore(day: day, score: 71, parts: 3, of: 3)).keys.toSet(), {'v', 'as_of', 'derive_version'},
            reason: day);
      }
    });

    test("the morning's figures carry their own day: yesterday until the night settles", () async {
      for (final anchor in ['2025-12-18', '2025-12-17']) {
        HsReadinessBrief.resetForTest();
        final sent = <Map<String, Object>>[];
        await HsReadinessBrief.refresh(
          nowSec: 1766096400,
          read: (_) async => hsBriefInputsFromSeries({'readiness': {anchor: 31.0}}, today: '2025-12-18', anchor: anchor),
          send: (m) async => sent.add(m),
        );
        expect([sent.single['recovery_pct'], sent.single['readiness_day']], [31, anchor]);
        expect(hsReadinessBriefValid({'ok': true, ...sent.single}), isTrue);
      }
    });

    // 40 days of steady strain, sleep and recovery.
    HsProgressSeries series({double recovery = 80, Set<String> failed = const {}}) => HsProgressSeries(
          recovery: [for (var i = 0; i < 40; i++) i == 39 ? recovery : 60.0],
          strain: List<double?>.filled(40, 10),
          sleepMin: List<double?>.filled(40, 470),
          failed: failed,
        );
    test("today's score and its change are Progress's own", () {
      final s = series();
      final got = hsBriefScoreOf(s, day: '2025-12-18', dayAfterRead: '2025-12-18')!;
      expect(got.score, isNotNull);
      expect(got.score, hsProgressAt(s, 0).score);
      expect(got.delta, hsProgressAt(s, 0).score! - hsProgressAt(s, 7).score!);
      expect([got.parts, got.of], [hsProgressAt(s, 0).parts, 3]);
    });
    test('a failed read, or midnight passing during it, gives no score at all', () {
      expect(hsBriefScoreOf(series(failed: {'strain'}), day: '2025-12-18', dayAfterRead: '2025-12-18'), isNull);
      expect(hsBriefScoreOf(series(), day: '2025-12-18', dayAfterRead: '2025-12-19'), isNull);
      expect(hsBriefScoreOf(null, day: '2025-12-18', dayAfterRead: '2025-12-18'), isNull);
    });

    test("max heart rate is the one Health's zones use", () {
      expect(hsBriefMaxHr({'max_hr': 188, 'age': 40}), 188);
      expect(hsBriefMaxHr({'age': 40}), 180);
      expect(hsBriefMaxHr({'age': 40}, observedCeilingBpm: 186), 186);
    });
    test('the 190 default is not passed off as known', () {
      expect(hsBriefMaxHr(const {}), isNull);
      expect(hsBriefMaxHr(null), isNull);
    });
    test("a failed read keeps today's score, never yesterday's", () async {
      HsReadinessBrief.resetForTest();
      final noon = DateTime(2025, 12, 18, 12).millisecondsSinceEpoch ~/ 1000;
      final sent = <Map<String, Object>>[];
      Future<void> at(int now, HsBriefScore? score) => HsReadinessBrief.refresh(
          nowSec: now, force: true, read: (_) async => HsBriefInputs(score: score), send: (m) async => sent.add(m));
      await at(noon, const HsBriefScore(day: '2025-12-18', score: 71, parts: 3, of: 3));
      await at(noon + 3600, null);
      expect([sent.last['score_day'], sent.last['score']], ['2025-12-18', 71]);
      await at(noon + 86400, null);
      expect(sent.last.containsKey('score_day') || sent.last.containsKey('score'), isFalse);
    });
    test('both reach the cached brief', () async {
      HsReadinessBrief.resetForTest();
      final sent = <Map<String, Object>>[];
      await HsReadinessBrief.refresh(
        nowSec: 1766096400,
        read: (_) async => const HsBriefInputs(maxHr: 188, score: HsBriefScore(day: '2025-12-18', score: 71, parts: 3, of: 3)),
        send: (m) async => sent.add(m),
      );
      expect([sent.single['max_hr_used'], sent.single['score'], sent.single['score_day']], [188, 71, '2025-12-18']);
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
    test('a value just outside its range is dropped, not rounded into it', () {
      expect(build(recovery: 100.4)!.containsKey('recovery_pct'), isFalse);
      expect(build(recovery: -0.4)!.containsKey('recovery_pct'), isFalse);
      expect(build(recovery: 99.6)!['recovery_pct'], 100);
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

  group('one anchor day', () {
    const today = '2025-12-19', yesterday = '2025-12-18';

    test('the anchor is today once settled, yesterday until then', () {
      expect(hsBriefAnchor(today: today, yesterday: yesterday, settled: true), today);
      expect(hsBriefAnchor(today: today, yesterday: yesterday, settled: false), yesterday);
    });

    // settled x which days have a row: every day-scoped figure comes from the
    // anchor day or is absent, never borrowed from the other day.
    for (final c in <({bool settled, bool todayRow, bool yesterdayRow, double? recovery, double? hrv, double? rhr})>[
      (settled: true, todayRow: true, yesterdayRow: true, recovery: 70, hrv: 55, rhr: 50),
      (settled: true, todayRow: true, yesterdayRow: false, recovery: 70, hrv: 55, rhr: 50),
      (settled: true, todayRow: false, yesterdayRow: true, recovery: null, hrv: null, rhr: null),
      (settled: true, todayRow: false, yesterdayRow: false, recovery: null, hrv: null, rhr: null),
      (settled: false, todayRow: true, yesterdayRow: true, recovery: 60, hrv: 45, rhr: 52),
      (settled: false, todayRow: true, yesterdayRow: false, recovery: null, hrv: null, rhr: null),
      (settled: false, todayRow: false, yesterdayRow: true, recovery: 60, hrv: 45, rhr: 52),
      (settled: false, todayRow: false, yesterdayRow: false, recovery: null, hrv: null, rhr: null),
    ]) {
      test('settled=${c.settled} today=${c.todayRow} yesterday=${c.yesterdayRow}', () {
        final series = <String, Map<String, double>>{
          'readiness': {if (c.todayRow) today: 70, if (c.yesterdayRow) yesterday: 60},
          'rmssd': {if (c.todayRow) today: 55, if (c.yesterdayRow) yesterday: 45},
          'rhr': {if (c.todayRow) today: 50, if (c.yesterdayRow) yesterday: 52},
        };
        final i = hsBriefInputsFromSeries(
          series,
          today: today,
          anchor: hsBriefAnchor(today: today, yesterday: yesterday, settled: c.settled),
        );
        expect([i.recovery, i.hrvMs, i.restingHr], [c.recovery, c.hrv, c.rhr]);
      });
    }

    test('one figure missing on the anchor day is absent, not taken from the other day', () {
      final i = hsBriefInputsFromSeries(
        {
          'readiness': {today: 70, yesterday: 60},
          'rmssd': {yesterday: 45},
          'rhr': {today: 50, yesterday: 52},
        },
        today: today,
        anchor: today,
      );
      expect([i.recovery, i.restingHr], [70, 50]);
      expect(i.hrvMs, isNull);
      expect(i.hrvDeltaPct, isNull);
    });

    test('strain so far is today\'s live figure whichever day anchors the rest', () {
      final series = {
        'strain': {today: 6.5, yesterday: 12.0},
      };
      expect(hsBriefInputsFromSeries(series, today: today, anchor: yesterday).strainToday, 6.5);
      expect(hsBriefInputsFromSeries({'strain': {yesterday: 12.0}}, today: today, anchor: yesterday).strainToday, isNull);
    });

    test('illness, target and debt belong to the anchor day only', () {
      bool? ill(Object? e, String anchor) => hsBriefIllness(e, anchor: anchor);
      final red = {'date': yesterday, 'state': 'red', 'cusum': 4.2};
      expect(ill(red, yesterday), isTrue);
      expect(ill(red, today), isNull, reason: 'a settled today does not borrow yesterday\'s verdict');
      expect(ill({'date': today, 'state': 'green', 'cusum': 0.3}, today), isFalse);
      expect(ill({'date': today, 'state': 'green', 'cusum': 0.3}, yesterday), isNull);
      expect(hsBriefCrossDayFresh(today, anchor: today), isTrue);
      expect(hsBriefCrossDayFresh(yesterday, anchor: today), isFalse, reason: 'today\'s recovery with yesterday\'s target');
      expect(hsBriefCrossDayFresh(today, anchor: yesterday), isFalse);
      expect(hsBriefCrossDayFresh(yesterday, anchor: yesterday), isTrue);
      expect(hsBriefCrossDayFresh(null, anchor: today), isFalse);
    });

    test('red on a scored night is true, a scored non-red night is false', () {
      expect(hsBriefIllness({'date': today, 'state': 'yellow', 'cusum': 2.0}, anchor: today), isFalse);
    });
    test('a detector that abstained is unknown, never "well"', () {
      bool? ill(Object? e) => hsBriefIllness(e, anchor: today);
      expect(ill({'date': today, 'state': 'green', 'note': 'need_baseline:have=3,need=7'}), isNull);
      expect(ill({'date': today, 'state': 'green', 'note': 'degenerate_baseline:scale=0'}), isNull);
      expect(ill({'date': today, 'state': 'green', 'note': 'baseline_dispersion_below_quantum'}), isNull);
      expect(ill({'date': today, 'state': 'green'}), isNull, reason: 'no cusum');
      expect(ill({'date': today, 'state': 'green', 'cusum': double.nan}), isNull);
      expect(ill({'date': today, 'state': 'green', 'cusum': 0.1, 'note': 'x'}), isNull);
      expect(ill({'date': today, 'state': 'orange', 'cusum': 1.0}), isNull);
      expect(ill(null), isNull);
      expect(ill('red'), isNull);
      expect(ill({'date': today}), isNull);
    });
  });

  group('what the rollup may say', () {
    test('today is the app\'s own day when it names one, else the phone\'s', () {
      final late = DateTime(2025, 12, 19, 23, 59);
      expect(hsBriefToday({'today_day': '2025-12-20'}, late), '2025-12-20');
      expect(hsBriefToday({'today_day': 'garbage'}, late), '2025-12-19');
      expect(hsBriefToday({'today_day': 5}, late), '2025-12-19');
      expect(hsBriefToday(null, late), '2025-12-19');
      expect(hsBriefToday(const {}, late), '2025-12-19');
    });
    test('sleep debt, in the real stored shape (a descriptive note on every valid one)', () {
      // What ana.sleepDebt serialises: value without debt_hours when it declined.
      const note = 'p75 of your unconstrained nights vs your habitual night - a percentile of ad-lib sleep';
      expect(
        hsBriefSleepDebtMin({
          'value': {'osd_hours': 8.5, 'habitual_hours': 7.0, 'debt_hours': 1.5, 'has_free_night': true},
          'confidence': 0.6,
          'tier': 'high',
          'note': note,
        }),
        90.0,
      );
      // Declined (fewer than three free nights): no debt_hours, so unknown.
      expect(
        hsBriefSleepDebtMin({
          'value': {'habitual_hours': 7.0, 'has_free_night': true},
          'note': 'need_baseline:have=2,need=3',
        }),
        isNull,
      );
      expect(hsBriefSleepDebtMin({'value': {'habitual_hours': 7.0, 'has_free_night': false}, 'note': 'no free night yet'}), isNull);
      // Longer free nights shorter than the usual one: no debt, which is 0.
      expect(hsBriefSleepDebtMin({'value': {'debt_hours': -0.4}, 'note': note}), 0.0);
      expect(hsBriefSleepDebtMin({'value': {'debt_hours': double.nan}}), isNull);
      expect(hsBriefSleepDebtMin({'value': '—'}), isNull);
      expect(hsBriefSleepDebtMin(null), isNull);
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
      const today = '2025-12-19';
      expect(hsBriefInputsFromSeries({'tst_min': {today: 0.0}}, today: today, anchor: today).sleepMin, isNull);
      expect(hsBriefInputsFromSeries({'tst_min': {today: 430.0}}, today: today, anchor: today).sleepMin, 430.0);
    });
    test('HRV against usual needs a week of earlier nights before the anchor', () {
      const today = '2025-12-19';
      Map<String, double> nights(int n) => {
            for (var d = 1; d <= n; d++) '2025-12-${(18 - d).toString().padLeft(2, '0')}': 50.0,
            today: 55.0,
          };
      final few = hsBriefInputsFromSeries({'rmssd': nights(6)}, today: today, anchor: today);
      expect(few.hrvMs, 55.0);
      expect(few.hrvDeltaPct, isNull);
      final enough = hsBriefInputsFromSeries({'rmssd': nights(7)}, today: today, anchor: today);
      expect(enough.hrvDeltaPct, closeTo(10.0, 1e-9));
    });
    test('nothing stored gives nothing, not zeros', () {
      final i = hsBriefInputsFromSeries(const {}, today: '2025-12-19', anchor: '2025-12-19');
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
    test('a request that arrives mid-refresh sets how the next run goes', () async {
      final hold = Completer<void>();
      final nows = <int>[];
      var first = true;
      Future<HsBriefInputs?> read(int now) async {
        nows.add(now);
        if (first) {
          first = false;
          await hold.future;
        }
        return inputs();
      }

      final a = HsReadinessBrief.refresh(nowSec: 1766096400, read: read, send: (m) async {});
      final b = HsReadinessBrief.refresh(force: true, nowSec: 1766096999, read: read, send: (m) async {});
      hold.complete();
      await Future.wait([a, b]);
      expect(nows, [1766096400, 1766096999]);
    });
    test('nothing to judge (no repository yet) leaves the cached brief alone', () async {
      var sends = 0;
      await HsReadinessBrief.refresh(nowSec: 1766096400, read: (_) async => null, send: (m) async => sends++);
      expect(sends, 0);
    });
  });
}
