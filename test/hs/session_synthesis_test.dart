// Run's post-run picture: the contract fixture through the encoder, and the
// numbers worked out from stored 1 Hz rows. Synthetic rows only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/hs/session_synthesis.dart';

void main() {
  final fx = jsonDecode(File('test/fixtures/session_synthesis_v1.json').readAsStringSync()) as Map<String, dynamic>;
  final cases = (fx['cases'] as List).cast<Map<String, dynamic>>();

  Map<String, Object?> extras(Map<String, dynamic> c) => {for (final e in (c['extras'] as Map).entries) '${e.key}': e.value};

  Map<String, Object>? buildFrom(Map<String, Object?> x) => hsBuildSynthesisPayload(
        id: x['id'] as String,
        start: x['start_ts'] as int,
        end: x['end_ts'] as int,
        strain: (x['strain'] as num).toDouble(),
        covered: (x['covered'] as num).toDouble(),
        isFinal: (x['final'] as bool?) ?? false,
        scoredAt: x['scored_at'] as int,
        now: x['sent_at'] as int,
        avgHr: x['avg_hr'] as int?,
        maxHr: x['max_hr'] as int?,
        zoneS: (x['zone_s'] as List?)?.cast<int>(),
        hrr60Bpm: x['hrr60_bpm'] as int?,
        recoveryEtaH: x['recovery_eta_h'] as int?,
      );

  group('fixture parity', () {
    test('the validator accepts and rejects exactly what the contract says', () {
      for (final c in cases) {
        final x = extras(c);
        expect(hsSynthesisPayloadValid(x, now: (x['sent_at'] as num).toInt()), c['valid'], reason: c['name'] as String);
      }
    });

    test('every valid case is encoded key for key, with the contract types', () {
      final valid = cases.where((c) => c['valid'] == true).toList();
      expect(valid, isNotEmpty);
      for (final c in valid) {
        final x = extras(c);
        final built = buildFrom(x);
        expect(built, isNotNull, reason: c['name'] as String);
        expect(built, x, reason: c['name'] as String);
        for (final k in x.keys.where((k) => k != 'zone_s')) {
          expect(built![k].runtimeType, x[k].runtimeType, reason: '${c['name']} $k');
        }
      }
    });

    test('an invalid case is never produced as such: the required ones give null, an optional one is left out', () {
      for (final c in cases.where((c) => c['valid'] == false)) {
        final x = extras(c);
        if (x['app'] != 'run' || x['v'] != 1 || x['final'] is! bool) continue; // not expressible: the builder is Run-only, v1
        Map<String, Object>? built;
        try {
          built = buildFrom(x);
        } catch (_) {
          continue;
        }
        if (built != null) {
          expect(hsSynthesisPayloadValid(built, now: x['sent_at'] as int), isTrue, reason: c['name'] as String);
          // What was wrong in it did not travel.
          for (final k in ['avg_hr', 'max_hr', 'zone_s', 'hrr60_bpm', 'recovery_eta_h']) {
            if (x[k] != null && built[k] != null) expect(built[k], x[k], reason: '${c['name']} $k');
          }
        }
      }
      // The ones the contract calls out, one by one.
      Map<String, Object>? b({
        double c = 0.99,
        int? avg,
        int? max,
        List<int>? zones,
        int? hrr,
        int? eta,
        int s = 1766040000,
        int e = 1766043600,
        String id = 'run-0001-abcd',
      }) =>
          hsBuildSynthesisPayload(
            id: id,
            start: s,
            end: e,
            strain: 11.4,
            covered: c,
            isFinal: true,
            scoredAt: 1766044200,
            now: 1766044201,
            avgHr: avg,
            maxHr: max,
            zoneS: zones,
            hrr60Bpm: hrr,
            recoveryEtaH: eta,
          );
      expect(b(c: 0.79), isNull);
      expect(b(e: 1766039000), isNull);
      expect(b(e: 1766040000 + 86401), isNull);
      expect(b(id: 'a/b'), isNull);
      expect(b(avg: 150, max: 140)!.containsKey('max_hr'), isFalse);
      expect(b(avg: 150, max: 140)!['avg_hr'], 150);
      expect(b(zones: [1, 2, 3, 4])!.containsKey('zone_s'), isFalse);
      expect(b(zones: [1, -1, 3, 4, 5])!.containsKey('zone_s'), isFalse);
      expect(b(zones: [1000, 1000, 1000, 1000, 1000])!.containsKey('zone_s'), isFalse);
      expect(b(hrr: 121)!.containsKey('hrr60_bpm'), isFalse);
      expect(b(hrr: -1)!.containsKey('hrr60_bpm'), isFalse);
      expect(b(hrr: 120)!['hrr60_bpm'], 120);
      expect(b(eta: 97)!.containsKey('recovery_eta_h'), isFalse);
      expect(b(avg: 29)!.containsKey('avg_hr'), isFalse);
      expect(b(avg: 251)!.containsKey('avg_hr'), isFalse);
      // The zone sum may exceed the duration by 60 s, not 61.
      expect(b(zones: [3660, 0, 0, 0, 0])!.containsKey('zone_s'), isTrue);
      expect(b(zones: [3661, 0, 0, 0, 0])!.containsKey('zone_s'), isFalse);
    });

    test('no strain, a non-finite figure or cover under 80% is never sent', () {
      Map<String, Object>? b(double? s, double c) => hsBuildSynthesisPayload(
            id: 'run-0001-abcd',
            start: 1766040000,
            end: 1766043600,
            strain: s,
            covered: c,
            isFinal: false,
            scoredAt: 1766044200,
            now: 1766044201,
          );
      expect(b(null, 0.9), isNull);
      expect(b(double.nan, 0.9), isNull);
      expect(b(5, double.nan), isNull);
      expect(b(5, 0.79), isNull);
      expect(b(5, 0.8), isNotNull);
      expect(b(-0.0, 0.9)!['strain'].toString(), '0.0');
      expect(b(22, 0.9)!['strain'], 21.0);
    });

    test('scored_at in the future is held back to now', () {
      final p = hsBuildSynthesisPayload(
        id: 'run-0001-abcd',
        start: 1766040000,
        end: 1766043600,
        strain: 5,
        covered: 1,
        isFinal: true,
        scoredAt: 4102444800,
        now: 1766044201,
      )!;
      expect(p['scored_at'], 1766044201);
      // A start in the future is refused by the receiver's skew rule, so here too.
      expect(
        hsBuildSynthesisPayload(
          id: 'run-0001-abcd',
          start: 1766050000,
          end: 1766053600,
          strain: 5,
          covered: 1,
          isFinal: true,
          scoredAt: 1766044201,
          now: 1766044201,
        ),
        isNull,
      );
    });
  });

  group('the tail is settled', () {
    test('only once the stored heart rate reaches 100 s past the end', () {
      expect(hsSynthesisTailSettled(lastRecTs: null, end: 5000), isFalse);
      expect(hsSynthesisTailSettled(lastRecTs: 5000, end: 5000), isFalse);
      expect(hsSynthesisTailSettled(lastRecTs: 5099, end: 5000), isFalse);
      expect(hsSynthesisTailSettled(lastRecTs: 5100, end: 5000), isTrue);
    });
  });

  group('what the rows say', () {
    // Zones for a max of 200: 100 / 120 / 140 / 160 / 180.
    final zones = ana.HeartRateZones.zonesFromMaxHr(200);
    const start = 1766040000;
    const end = start + 600;

    List<Map<String, dynamic>> rows(int Function(int t) hr, {int from = start, int to = end, int step = 1}) => [
          for (var t = from; t <= to; t += step) {'rec_ts': t, 'hr': hr(t)},
        ];

    HsSynthesisFields run(List<Map<String, dynamic>> r, {ana.HeartRateZoneSet? z, int? s, int? e}) =>
        hsSynthesisFields(rows: r, start: s ?? start, end: e ?? end, zones: z ?? zones);

    test('zone seconds follow the zone set, edges belong to the zone they open', () {
      // 100 s in each zone, the lower edge of each (100,120,140,160,180).
      final r = rows((t) => 100 + 20 * ((t - start) ~/ 100).clamp(0, 4).toInt(), to: start + 499);
      final f = hsSynthesisFields(rows: r, start: start, end: start + 499, zones: zones);
      expect(f.zoneS, [100, 100, 100, 100, 100]);
      // One bpm under an edge is the zone below.
      final r2 = rows((t) => t < start + 50 ? 119 : 120, to: start + 99);
      expect(hsSynthesisFields(rows: r2, start: start, end: start + 99, zones: zones).zoneS, [50, 50, 0, 0, 0]);
    });

    test('time under zone 1 is in no zone: the split can be short of the window, never over it', () {
      final r = rows((t) => t < start + 100 ? 90 : 130, to: start + 199);
      final f = hsSynthesisFields(rows: r, start: start, end: start + 199, zones: zones);
      expect(f.zoneS, [0, 100, 0, 0, 0]);
    });

    test('the sum is the window in seconds, both ends read; the receiver allows 60 over', () {
      final f = run(rows((t) => 150));
      final sum = f.zoneS!.reduce((a, b) => a + b);
      expect(sum, 601);
      expect(sum, lessThanOrEqualTo(600 + 60));
      final p = hsBuildSynthesisPayload(
        id: 'run-0001-abcd',
        start: start,
        end: end,
        strain: 8,
        covered: 0.95,
        isFinal: true,
        scoredAt: end + 100,
        now: end + 101,
        avgHr: f.avgHr,
        maxHr: f.maxHr,
        zoneS: f.zoneS,
      );
      expect(p, isNotNull);
      expect(p!['zone_s'], f.zoneS);
    });

    test('rows outside the window never count', () {
      final f = run(rows((t) => t < start || t > end ? 190 : 150, from: start - 300, to: end + 300));
      expect(f.zoneS, [0, 0, 601, 0, 0]);
      expect(f.avgHr, 150);
      expect(f.maxHr, 150);
    });

    test('a gap is not billed to a zone: a sample stands for one second, not for the hole after it', () {
      final f = run(rows((t) => 150, step: 10));
      // 61 samples, each a second.
      expect(f.zoneS!.reduce((a, b) => a + b), 61);
    });

    test('no zone set, no zone split; the rest still stands', () {
      final f = hsSynthesisFields(rows: rows((t) => 150), start: start, end: end, zones: null);
      expect(f.zoneS, isNull);
      expect(f.avgHr, 150);
    });

    test('avg and peak: the peak is smoothed, never under the mean, and the mean is by seconds', () {
      final half = rows((t) => t < start + 300 ? 120 : 180);
      final a = run(half);
      expect(a.avgHr, inInclusiveRange(149, 151));
      expect(a.maxHr, 180);
      expect(a.maxHr!, greaterThanOrEqualTo(a.avgHr!));
      // One spike second is not the peak.
      final spike = run(rows((t) => t == start + 200 ? 240 : 150));
      expect(spike.maxHr, 150);
      expect(spike.avgHr, 150);
      expect(spike.maxHr!, greaterThanOrEqualTo(spike.avgHr!));
    });

    test('no rows in the window: everything absent, nothing is made up', () {
      final f = run(rows((t) => 150, from: end + 5, to: end + 50));
      expect(f.avgHr, isNull);
      expect(f.maxHr, isNull);
      expect(f.zoneS, isNull);
      expect(f.hrr60Bpm, isNull);
      expect(run(const []).avgHr, isNull);
      // Off-skin seconds (hr 0) are not heart rate.
      expect(run(rows((t) => 0)).avgHr, isNull);
    });

    test('the last-peak anchor ignores the same artefacts the smoother does', () {
      // 100 x 150, five 170 (the real peak), then 150, 150, 170, 240, 240: the
      // two 240s are not heart rate, so the last window is 170,170,150,150,170.
      final hr = [...List.filled(100, 150), ...List.filled(5, 170), 150, 150, 170, 240, 240];
      expect(hsLastPeakAt(hr, 170, 0, age: 30), 105);
      // Clean data: the last window that reaches the peak.
      final clean = [...List.filled(10, 150), ...List.filled(10, 170)];
      expect(hsLastPeakAt(clean, 170, 0, age: 30), 17);
    });

    group('heart-rate recovery', () {
      // Steady 170 to the end, then 1 bpm a second down: 60 s after the last peak
      // (end-2 for a 5-sample median) is 58 s past the end, at 112.
      int fall(int t) => t <= end ? 170 : 170 - (t - end);

      test('present: the last peak minus the HR 60 s later', () {
        final f = run(rows(fall, to: end + 120));
        expect(f.hrr60Bpm, 58);
      });

      test('absent with no rows after the end', () {
        expect(run(rows(fall, to: end)).hrr60Bpm, isNull);
        // And not enough of them: stops 20 s after the end, +60 s is not there.
        expect(run(rows(fall, to: end + 20)).hrr60Bpm, isNull);
      });

      test('absent when the tail has a hole over 30 s across the recovery point', () {
        final r = [
          for (final x in rows(fall, to: end + 120))
            if ((x['rec_ts'] as int) <= end + 10 || (x['rec_ts'] as int) >= end + 80) x,
        ];
        expect(run(r).hrr60Bpm, isNull);
      });

      test('a hole of 30 s or under is tolerated, the sample next to the point is read', () {
        final r = [
          for (final x in rows(fall, to: end + 120))
            if ((x['rec_ts'] as int) <= end + 40 || (x['rec_ts'] as int) >= end + 65) x,
        ];
        // The 25 s hole is inside hrRecovery's own tolerance; +58 is missing and
        // the nearest sample (+65) is not within 3 s, so it refuses.
        expect(run(r).hrr60Bpm, isNull);
        final r2 = [
          for (final x in rows(fall, to: end + 120))
            if ((x['rec_ts'] as int) <= end + 30 || (x['rec_ts'] as int) >= end + 55) x,
        ];
        expect(run(r2).hrr60Bpm, 58);
      });

      test('flat after the end: it did not recover, so no number', () {
        expect(run(rows((t) => 170, to: end + 120)).hrr60Bpm, isNull);
        expect(run(rows((t) => t <= end ? 170 : 175, to: end + 120)).hrr60Bpm, isNull);
      });

      test('under half of the last two minutes covered: no peak to speak of', () {
        final few = [
          for (final x in rows(fall, to: end + 120))
            if ((x['rec_ts'] as int) < end - 119 || (x['rec_ts'] as int) > end || (x['rec_ts'] as int) % 4 == 0) x,
        ];
        expect(run(few).hrr60Bpm, isNull);
      });

      test('a drop over 120 is not clamped, it is dropped', () {
        final f = run(rows((t) => t <= end ? 195 : (195 - (t - end) * 3).clamp(40, 195).toInt(), to: end + 120));
        expect(f.hrr60Bpm, isNull);
      });

      test('only the last two minutes name the peak', () {
        // A hard burst early, then a steady finish: recovery is read from the finish.
        final f = run(rows((t) => t < start + 100 ? 195 : (t <= end ? 150 : 150 - (t - end)), to: end + 120));
        expect(f.hrr60Bpm, 58);
        expect(f.maxHr, 195);
      });

      test('the peak is the LAST one of a plateau, not the first', () {
        // Constant for the last 2 min: the first-peak reading would sit 60 s into
        // the plateau and find no drop.
        final f = run(rows(fall, to: end + 120));
        expect(f.hrr60Bpm, isNotNull);
        expect(f.hrr60Bpm!, greaterThan(50));
      });

      test('an out-of-order or repeated row cannot move the numbers', () {
        final r = rows(fall, to: end + 120);
        final messy = [...r.take(100), r[50], ...r.skip(100)];
        expect(run(messy).hrr60Bpm, 58);
      });
    });

    test('agreement: strain is never recomputed here, so the push cannot drift from the strain push', () {
      // The builder takes the figure it is given, to the bit.
      final p = hsBuildSynthesisPayload(
        id: 'run-0001-abcd',
        start: start,
        end: end,
        strain: 11.37,
        covered: 0.93,
        isFinal: false,
        scoredAt: end + 10,
        now: end + 11,
      )!;
      expect(p['strain'], 11.37);
      expect(p['covered'], 0.93);
    });
  });
}
