// Reading in bed read as a nap. Three guards, each with its own regression:
//  1. the band's own SLEEP state must corroborate a still, HR-dipped bout;
//  2. the wind-down the onset refinement trims off the night is excluded from
//     nap detection (start-side mirror of napExcludeEndSec);
//  3. pending nap suggestions left inside a now-derived night are retired,
//     and nothing the user decided is ever touched.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/substrate.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';

const _t0 = 1800000000;

/// 1 Hz day, awake (HR 78, moving) except [still] spans which are motionless
/// at HR [stillHr]. [state] maps second-offset -> band_sleep_state (default -1
/// = not reported); null = the device never reports it (gen4).
Substrate _day({
  required int lengthSec,
  required List<(int, int)> still,
  int stillHr = 60,
  int Function(int)? state,
}) {
  final ts = <int>[], hr = <int>[], ax = <double>[], ay = <double>[];
  final az = <double>[], bs = <int>[];
  for (var i = 0; i < lengthSec; i++) {
    ts.add(_t0 + i);
    final inStill = still.any((s) => i >= s.$1 && i < s.$2);
    hr.add(inStill ? stillHr : 78);
    if (inStill) {
      ax.add(0.0);
      ay.add(0.0);
      az.add(1.0);
    } else {
      final rad = (i % 9) * 10.0 * math.pi / 180.0;
      ax.add(math.cos(rad));
      ay.add(0.0);
      az.add(math.sin(rad));
    }
    bs.add(state == null ? -1 : state(i));
  }
  return Substrate(
    tsSec: ts,
    hr: hr,
    rrTsMs: const [],
    rrMs: const [],
    ax: ax,
    ay: ay,
    az: az,
    spo2Red: List<int>.filled(lengthSec, 0),
    spo2Ir: List<int>.filled(lengthSec, 0),
    skinTemp: List<int>.filled(lengthSec, 0),
    skinContact: List<int>.filled(lengthSec, 0),
    bandSleepState: state == null ? const [] : bs,
  );
}

/// The DETECTED naps (what `_attachNaps` proposes for review), not the user's
/// logged ones it returns.
List<Map<String, dynamic>> _naps(
  Substrate s, {
  int onset = 0,
  int offset = 0,
  int? excludeStart,
}) {
  final candidates = <Map<String, dynamic>>[];
  DerivationEngine.debugAttachNaps(
    <String, dynamic>{},
    <String, dynamic>{},
    s,
    onset,
    offset,
    candidates: candidates,
    napExcludeStartSec: excludeStart,
  );
  return candidates;
}

void main() {
  const len = 6 * 3600;
  // 14:00-14:40 local-ish still bout inside a 6 h awake day.
  const bout = [(7200, 9600)];

  group('band-state corroboration', () {
    test('evening reading: still, HR dip, band says NOT asleep -> no nap', () {
      final s = _day(lengthSec: len, still: bout, state: (_) => 1);
      expect(_naps(s), isEmpty);
    });

    test('a real nap the band calls SLEEP is still detected', () {
      final s = _day(
        lengthSec: len,
        still: bout,
        state: (i) => i >= 7200 && i < 9600 ? 2 : 0,
      );
      expect(_naps(s), hasLength(1));
    });

    test('gen4 / no band state at all keeps the stillness+HR verdict', () {
      final s = _day(lengthSec: len, still: bout);
      expect(_naps(s), hasLength(1));
    });

    test('state reported on < 80% of the bout is not judged (kept)', () {
      // 60% of the bout reports "awake"; the rest is unreported (-1).
      final s = _day(
        lengthSec: len,
        still: bout,
        state: (i) => i >= 7200 && i < 7200 + 1440 ? 1 : -1,
      );
      expect(_naps(s), hasLength(1));
    });

    test('share boundary: 25% sleep rejected, 40% kept', () {
      Substrate withShare(double share) => _day(
            lengthSec: len,
            still: bout,
            state: (i) =>
                i >= 7200 && i < 7200 + (2400 * share).round() ? 2 : 1,
          );
      expect(_naps(withShare(0.25)), isEmpty);
      expect(_naps(withShare(0.40)), hasLength(1));
    });

    test('unrecorded seconds count as unreported, not as absent from the bout',
        () {
      // 2400 s bout, only 1440 s recorded (60%) and all of them "awake":
      // coverage is 60% of the bout, so corroboration abstains.
      final s = _day(lengthSec: 1440, still: const [], state: (_) => 1);
      expect(
        DerivationEngine.napBandStateCorroborates(s, _t0, _t0 + 2400),
        isTrue,
      );
      // Fully recorded, same states: rejected.
      final full = _day(lengthSec: 2400, still: const [], state: (_) => 1);
      expect(
        DerivationEngine.napBandStateCorroborates(full, _t0, _t0 + 2400),
        isFalse,
      );
    });

    test('napBandStateCorroborates: absent state never objects', () {
      final s = _day(lengthSec: 600, still: const []);
      expect(
        DerivationEngine.napBandStateCorroborates(s, _t0, _t0 + 600),
        isTrue,
      );
    });
  });

  group('trimmed wind-down is not an orphan nap', () {
    // Still wind-down 20000-22000, 400 s of movement (> napBridgeSec, so a
    // separate bout), then the night from 22400 to 29600 (still, HR 52).
    const windDown = (20000, 22000);
    const night = (22400, 29600);
    final day = _day(lengthSec: 36000, still: [windDown, night], stillHr: 56);
    final onset = _t0 + night.$1, offset = _t0 + night.$2;

    test('without the untrimmed onset the wind-down reads as a nap', () {
      expect(_naps(day, onset: onset, offset: offset), hasLength(1));
    });

    test('with the untrimmed onset excluded there is no nap', () {
      expect(
        _naps(day,
            onset: onset, offset: offset, excludeStart: _t0 + windDown.$1 - 60),
        isEmpty,
      );
    });

    test('an exclusion start AFTER onset is ignored (never shrinks the night)',
        () {
      expect(
        _naps(day,
            onset: onset, offset: offset, excludeStart: onset + 3600),
        hasLength(1),
      );
    });
  });

  group('previous evening: untrimmed tonight span', () {
    // Still reading bout 20000-22000; the refined night starts at 22400.
    final day = _day(
        lengthSec: 30000, still: const [(20000, 22000)], stillHr: 56);
    test('tonight pair alone (trimmed onset) leaves the reading a nap', () {
      final c = <Map<String, dynamic>>[];
      DerivationEngine.debugAttachNaps({}, {}, day, 0, 0,
          candidates: c,
          tonightSleepOnsetSec: _t0 + 22400,
          tonightSleepOffsetSec: _t0 + 29000);
      expect(c, hasLength(1));
    });
    test('untrimmed nap span excludes it, independent of the trimmed pair', () {
      final c = <Map<String, dynamic>>[];
      DerivationEngine.debugAttachNaps({}, {}, day, 0, 0,
          candidates: c,
          tonightSleepOnsetSec: 0, // trimmed night crossed midnight: none
          tonightSleepOffsetSec: 0,
          tonightNapOnsetSec: _t0 + 19900,
          tonightNapOffsetSec: _t0 + 29000);
      expect(c, isEmpty);
    });
  });

  group('stored onset trim', () {
    test('read from the window json, tolerant of junk', () {
      expect(
        DerivationEngine.storedOnsetTrimSec(
            '{"onset_ms":1,"offset_ms":2,"band_onset_trim_sec":900}'),
        900,
      );
      expect(
        DerivationEngine.storedOnsetTrimSec(
            '{"value":{"band_onset_trim_sec":300}}'),
        300,
      );
      expect(DerivationEngine.storedOnsetTrimSec('{}'), 0);
      expect(DerivationEngine.storedOnsetTrimSec('{"band_onset_trim_sec":"900"}'), 0);
      expect(DerivationEngine.storedOnsetTrimSec('not json'), 0);
      expect(DerivationEngine.storedOnsetTrimSec(null), 0);
    });
  });

  group('stale pending nap retirement', () {
    late Database db;
    late ActivityStore store;
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });
    setUp(() async {
      await LocalDb.close();
      LocalDb.dbName = 'nap_reading_guard.db';
      await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
      );
      db = await LocalDb.instance;
      await db.update('activity_review_meta', {'activated_at': 1});
      store = ActivityStore(db);
    });
    tearDown(() async {
      await LocalDb.close();
      await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
      );
    });

    Future<void> row(String id, int s, int e, String status,
        {String kind = 'nap'}) =>
        db.insert('activity_suggestions', {
          'id': id,
          'kind': kind,
          'day_id': '2026-12-16',
          'start_ts': s,
          'end_ts': e,
          'detection_start': s,
          'detection_end': e,
          'details_json': '{}',
          'status': status,
          'created_at': 1,
          'updated_at': 1,
        });
    Future<String> status(String id) async => (await db.query(
          'activity_suggestions',
          columns: ['status'],
          where: 'id = ?',
          whereArgs: [id],
        ))
            .single['status'] as String;

    test('pending inside the night is retired; decided rows are preserved',
        () async {
      const on = 10000, off = 40000;
      await row('stale', 12000, 14000, 'pending');
      await row('edge', on - 600, on + 600, 'pending'); // straddles onset
      await row('before', 2000, 3000, 'pending'); // a real daytime nap
      await row('after', off + 100, off + 900, 'pending');
      await row('confirmed', 15000, 16000, 'confirmed');
      await row('discarded', 17000, 18000, 'discarded');
      await row('workout', 12000, 14000, 'pending', kind: 'workout');

      final n = await store.retirePendingNapsOverlapping(on, off);

      expect(n, 2);
      expect(await status('stale'), 'superseded');
      expect(await status('edge'), 'superseded');
      expect(await status('before'), 'pending');
      expect(await status('after'), 'pending');
      expect(await status('confirmed'), 'confirmed');
      expect(await status('discarded'), 'discarded');
      expect(await status('workout'), 'pending');
    });

    test('a retired row does not block the same nap being proposed again',
        () async {
      // The id reconcile itself derives for this interval.
      await row('nap:12000', 12000, 14000, 'pending');
      await store.retirePendingNapsOverlapping(10000, 40000);
      final retired = await db.query('activity_suggestions');
      expect(retired.single['status'], 'superseded');
      expect(retired.single['id'], 'nap:12000');
      // The night later moves (user correction): the nap is detected again.
      final created = await store.reconcile(ActivityKind.nap, [
        {'start': 12000, 'end': 14000, 'duration_min': 30},
      ]);
      expect(created, hasLength(1));
      expect(created.single.status, ActivityReviewStatus.pending);
      expect(created.single.id, isNot('nap:12000'),
          reason: 'a fresh id, so an old review cannot act on the new row');
      expect(await db.query('activity_suggestions'), hasLength(2));
    });

    test('a late stale pass cannot re-propose the trimmed wind-down', () async {
      // Night stored 22:45 -> 06:00 with 45 min of onset trim: untrimmed 22:00.
      const onsetMs = 1800003600 * 1000 + 45 * 60 * 1000;
      final dayLabel = dayLabelOf(
          DateTime.fromMillisecondsSinceEpoch(1800003600 * 1000 + 8 * 3600 * 1000));
      await LocalDb.putDayResult(
        dayId: dayLabel,
        algoVersion: kAlgoVersion,
        windowJson: '{}',
        finalized: true,
        payloadJson: jsonEncode({
          'sleep': {
            'window': {
              'value': {'onset_ms': onsetMs, 'offset_ms': onsetMs + 7 * 3600 * 1000},
            },
            'band_onset_trim_sec': 45 * 60,
          },
        }),
      );
      // A reading bout 22:05-22:30, i.e. inside the trimmed-off 45 minutes.
      final created = await store.reconcile(ActivityKind.nap, [
        {'start': 1800003600 + 300, 'end': 1800003600 + 1800, 'duration_min': 25},
      ]);
      expect(created, isEmpty);
      expect(await db.query('activity_suggestions'), isEmpty);
    });

    test('an untrimmed-night rejection leaves a pending row outside it alone',
        () async {
      const base = 1800003600;
      final onsetMs = (base + 45 * 60) * 1000;
      final dayLabel =
          dayLabelOf(DateTime.fromMillisecondsSinceEpoch((base + 8 * 3600) * 1000));
      await LocalDb.putDayResult(
        dayId: dayLabel,
        algoVersion: kAlgoVersion,
        windowJson: '{}',
        finalized: true,
        payloadJson: jsonEncode({
          'sleep': {
            'window': {
              'value': {'onset_ms': onsetMs, 'offset_ms': onsetMs + 7 * 3600 * 1000},
            },
            'band_onset_trim_sec': 45 * 60,
          },
        }),
      );
      // Pending nap wholly before the untrimmed onset (base).
      await row('nap:early', base - 1800, base - 300, 'pending');
      // A stale pass proposes a longer bout reaching into the wind-down.
      await store.reconcile(ActivityKind.nap, [
        {'start': base - 1800, 'end': base + 900, 'duration_min': 45},
      ]);
      expect(await status('nap:early'), 'pending');
      final r = (await db.query('activity_suggestions')).single;
      expect(r['end_ts'], base - 300, reason: 'not widened');
    });

    test('an empty or inverted span retires nothing', () async {
      await row('a', 100, 200, 'pending');
      expect(await store.retirePendingNapsOverlapping(300, 300), 0);
      expect(await store.retirePendingNapsOverlapping(400, 300), 0);
      expect(await status('a'), 'pending');
    });
  });
}
