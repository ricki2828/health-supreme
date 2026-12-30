// Daily vitals upload (`POST /v1/overlay/vitals` and `DELETE /v1/overlay/vitals`)
// and its collector. Synthetic values only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion, kOwnInputsKey;
import 'package:openstrap_edge/data/db.dart' show LocalDb;
import 'package:openstrap_edge/data/local_repository.dart' show LocalRepository;
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/overlay_host.dart'
    show HsOverlayHost, HsVitalsSource;
import 'package:openstrap_edge/hs/server_settings.dart';
import 'package:openstrap_edge/hs/start.dart'
    show hsProfileWeightKg, hsRepository;
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:openstrap_edge/hs/vitals_collector.dart';
import 'package:openstrap_edge/hs/vitals_upload.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

const String _kOwnApp = 'xyz.taiaroa.healthsupreme';

class _Hub extends FakeServer {
  _Hub({super.overlayStatus});
  int postStatus = 200;
  String? postBody;
  int deleteStatus = 200;
  String deleteBody = '{"status":"ok","removed":2}';
  int rejected = 0;
  bool down = false;
  Future<OverlayReply> Function(OverlayRequest)? onPost;
  Future<OverlayReply> Function(OverlayRequest)? onDelete;
  final List<OverlayRequest> posts = [];
  final List<OverlayRequest> deletes = [];

  List<List<Map<String, Object?>>> get batches => [
    for (final r in posts)
      [
        for (final x in (jsonDecode(r.body!) as Map)['items'] as List)
          Map<String, Object?>.from(x as Map),
      ],
  ];

  List<Map<String, Object?>> get allItems => [for (final b in batches) ...b];

  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    final path = r.path.replaceFirst(RegExp('^/'), '');
    if (path == 'v1/overlay/measured') return const OverlayReply(500, '');
    if (path != 'v1/overlay/vitals') return super.send(r);
    if (down) throw const OverlayNetworkError();
    if (r.method == 'DELETE') {
      deletes.add(r);
      if (onDelete != null) return onDelete!(r);
      return OverlayReply(
        deleteStatus,
        deleteStatus == 200 ? deleteBody : '{}',
      );
    }
    posts.add(r);
    if (onPost != null) return onPost!(r);
    if (postStatus != 200) return OverlayReply(postStatus, '{}');
    if (postBody != null) return OverlayReply(200, postBody!);
    final n = ((jsonDecode(r.body!) as Map)['items'] as List).length;
    final applied = n - rejected;
    return OverlayReply(
      200,
      jsonEncode({
        'status': 'ok',
        'applied': applied < 0 ? 0 : applied,
        'stale': 0,
        'rejected': rejected,
      }),
    );
  }
}

/// Wraps a real file to count overlapping writes and optionally pause one.
class _GatedWriteFile implements File {
  _GatedWriteFile(this.real);
  final File real;
  int inFlight = 0;
  int maxInFlight = 0;
  bool Function(String contents)? holdWhen;
  Completer<void>? heldEntered;
  Completer<void>? releaseHold;

  @override
  String get path => real.path;
  @override
  Future<bool> exists() => real.exists();
  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      real.readAsString(encoding: encoding);
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      if (holdWhen != null && holdWhen!(contents)) {
        holdWhen = null;
        heldEntered?.complete();
        if (releaseHold != null) await releaseHold!.future;
      }
      await real.writeAsString(
        contents,
        mode: mode,
        encoding: encoding,
        flush: flush,
      );
      return this;
    } finally {
      inFlight--;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeProfileRepo extends LocalRepository {
  _FakeProfileRepo(this.profile);
  final Map<String, dynamic> profile;
  @override
  Future<Map<String, dynamic>> getProfile() async => profile;
}

class _CountingDays extends FakeDays {
  _CountingDays(super.rows);
  final List<String> dayCalls = [];
  @override
  Future<Map<String, dynamic>?> day(String dayId) async {
    dayCalls.add(dayId);
    return super.day(dayId);
  }
}

Map<String, dynamic> _vitalDayRow(
  String day, {
  double? readiness = 72,
  double? strain = 10.5,
  int? computedAt,
  int skipped = 0,
  int partial = 0,
  int imported = 0,
  bool payloadImported = false,
  bool settled = true,
  bool hasSleep = true,
}) {
  final wake = DateTime.parse('${day}T07:00:00');
  final onset = wake.subtract(const Duration(hours: 8));
  final wakeSec = wake.millisecondsSinceEpoch ~/ 1000;
  return {
    'day_id': day,
    'computed_at':
        computedAt ??
        wake.add(const Duration(hours: 12)).millisecondsSinceEpoch,
    'skipped': skipped,
    'partial': partial,
    'imported': imported,
    'readiness': ?readiness,
    'payload_json': jsonEncode({
      if (payloadImported) 'imported': true,
      if (hasSleep)
        'sleep': {
          'window': {
            'value': {
              'onset_ms': onset.millisecondsSinceEpoch,
              'offset_ms': wake.millisecondsSinceEpoch,
            },
          },
          'accounting': {
            'value': {
              'tst_sec': 25200,
              'in_bed_sec': 28800,
              'observed_in_bed_sec': 27000,
            },
          },
        },
      'scalars': {'readiness': ?readiness, 'strain': ?strain},
      // Settled: data edge is 1 hour past wake; unsettled: stops at wake.
      'data_edge_sec': settled ? wakeSec + 3600 : wakeSec,
    }),
  };
}

HealthDataPoint _hcPoint(
  HealthDataType type,
  num value,
  DateTime at, {
  String sourceId = '',
  String sourceName = 'com.scale.other',
}) => HealthDataPoint(
  uuid: '$type-$value-${at.millisecondsSinceEpoch}',
  value: NumericHealthValue(numericValue: value),
  type: type,
  unit: HealthDataUnit.NO_UNIT,
  dateFrom: at,
  dateTo: at,
  sourcePlatform: HealthPlatformType.appleHealth,
  sourceDeviceId: 'scale',
  sourceId: sourceId,
  sourceName: sourceName,
);

class _FakeHealth implements Health {
  _FakeHealth({
    this.granted = const {},
    this.points = const [],
    this.throwOnRead = false,
    this.grantBodyOnRequest = true,
    this.healthConnectAvailable = true,
    this.throwOnHealthConnectAvailable = false,
    this.historyAvailable = false,
    this.historyAuthorized = false,
    this.grantHistoryOnRequest = false,
    this.throwOnHistoryAvailable = false,
    this.throwOnHistoryAuthorized = false,
    this.throwOnHistoryRequest = false,
    this.onHistoryRequest,
  });

  final Map<HealthDataType, bool?> granted;
  final List<HealthDataPoint> points;
  final bool throwOnRead;
  final bool grantBodyOnRequest;
  bool healthConnectAvailable;
  final bool throwOnHealthConnectAvailable;
  bool historyAvailable;
  bool historyAuthorized;
  bool grantHistoryOnRequest;
  final bool throwOnHistoryAvailable;
  final bool throwOnHistoryAuthorized;
  final bool throwOnHistoryRequest;
  final Future<bool> Function()? onHistoryRequest;
  int readCalls = 0;
  int authCalls = 0;
  int healthConnectAvailableCalls = 0;
  int historyAvailableCalls = 0;
  int historyAuthorizedCalls = 0;
  int historyRequestCalls = 0;
  List<HealthDataType>? lastRequested;
  (DateTime, DateTime)? lastWindow;

  @override
  Future<void> configure() async {}

  @override
  Future<bool> isHealthConnectAvailable() async {
    healthConnectAvailableCalls++;
    if (throwOnHealthConnectAvailable) {
      throw PlatformException(
        code: 'UNAVAILABLE',
        message: 'Health Connect unavailable',
      );
    }
    return healthConnectAvailable;
  }

  @override
  Future<bool?> hasPermissions(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  }) async {
    if (types.length == 1) {
      // A null entry is iOS's real answer for READ: "cannot say".
      return granted.containsKey(types.single) ? granted[types.single] : false;
    }
    return types.every((t) => granted[t] == true);
  }

  @override
  Future<bool> requestAuthorization(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  }) async {
    authCalls++;
    lastRequested = types;
    return grantBodyOnRequest;
  }

  @override
  Future<bool> isHealthDataHistoryAvailable() async {
    historyAvailableCalls++;
    if (throwOnHistoryAvailable) {
      throw PlatformException(code: 'UNAVAILABLE', message: 'No history');
    }
    return historyAvailable;
  }

  @override
  Future<bool> isHealthDataHistoryAuthorized() async {
    historyAuthorizedCalls++;
    if (throwOnHistoryAuthorized) {
      throw PlatformException(code: 'LOCKED', message: 'Store locked');
    }
    return historyAuthorized;
  }

  @override
  Future<bool> requestHealthDataHistoryAuthorization() async {
    historyRequestCalls++;
    if (throwOnHistoryRequest) {
      throw PlatformException(code: 'FAILED', message: 'Prompt failed');
    }
    if (onHistoryRequest != null) {
      final ok = await onHistoryRequest!();
      if (ok) historyAuthorized = true;
      return ok;
    }
    if (grantHistoryOnRequest) historyAuthorized = true;
    return grantHistoryOnRequest;
  }

  @override
  Future<List<HealthDataPoint>> getHealthDataFromTypes({
    required List<HealthDataType> types,
    required DateTime startTime,
    required DateTime endTime,
    List<RecordingMethod> recordingMethodsToFilter = const [],
  }) async {
    readCalls++;
    lastWindow = (startTime, endTime);
    if (throwOnRead) {
      throw PlatformException(code: 'LOCKED', message: 'Store locked');
    }
    return [
      for (final p in points)
        if (types.contains(p.type)) p,
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _StaticHealthBody implements HsHealthBodySource {
  _StaticHealthBody(this.points);
  final List<HealthDataPoint> points;
  @override
  bool get isApple => false;

  @override
  Future<({List<HealthDataPoint> points, String ownApp, int windowDays})> read(
    DateTime now,
  ) async => (points: points, ownApp: _kOwnApp, windowDays: kHsVitalsHealthDays);
}

void main() {
  group('queue and host rules', () {
    test('default OFF reads nothing and sends nothing', () async {
      var reads = 0;
      final hub = _Hub();
      final host = hostFor(
        hub,
        MemoryTokens('tok'),
        vitalsSource: () async {
          reads++;
          return [
            HsVital(
              day: hsDay(kNow),
              metric: 'recovery',
              value: 64,
              computedAt: kNow,
            ),
          ];
        },
      );
      await host.load();
      await host.collect();
      expect(host.vitals.enabled, isFalse);
      expect(reads, 0);
      expect(hub.posts, isEmpty);
      expect(hub.deletes, isEmpty);
    });

    test('unlinked, gate off and read across midnight send nothing', () async {
      var reads = 0;
      final hub = _Hub();
      final unlinked = hostFor(
        hub,
        MemoryTokens(),
        vitalsSource: () async {
          reads++;
          return [
            HsVital(
              day: hsDay(kNow),
              metric: 'recovery',
              value: 64,
              computedAt: kNow,
            ),
          ];
        },
      );
      await unlinked.load();
      await unlinked.collect();
      expect(reads, 0);
      expect(hub.posts, isEmpty);

      final gateOffHub = _Hub(overlayStatus: 404);
      final gateOff = hostFor(
        gateOffHub,
        MemoryTokens('tok'),
        vitalsSource: () async => [
          HsVital(
            day: hsDay(kNow),
            metric: 'recovery',
            value: 64,
            computedAt: kNow,
          ),
        ],
      );
      await gateOff.load();
      await gateOff.setSendVitals(true);
      expect(gateOffHub.posts, isEmpty);
      expect(gateOff.vitals.length, 0);

      var clock = DateTime(2026, 11, 24, 23, 59);
      final straddleHub = _Hub();
      final straddle = hostFor(
        straddleHub,
        MemoryTokens('tok'),
        now: () => clock,
        vitalsSource: () async {
          clock = DateTime(2026, 11, 25, 0, 1);
          return [
            HsVital(
              day: hsDay(clock),
              metric: 'recovery',
              value: 64,
              computedAt: clock,
            ),
          ];
        },
      );
      await straddle.load();
      await straddle.setSendVitals(true);
      expect(straddleHub.posts, isEmpty);
    });

    test(
      'sends contract keys only, deduplicates unchanged, resends changed',
      () async {
        var rec = 64.0;
        final hub = _Hub();
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          vitalsSource: () async => [
            HsVital(
              day: hsDay(kNow),
              metric: 'recovery',
              value: rec,
              computedAt: kNow,
            ),
            HsVital(
              day: hsDay(kNow),
              metric: 'strain',
              value: 11.2,
              low: 8.5,
              high: 12.0,
              computedAt: kNow,
            ),
          ],
        );
        await host.load();
        await host.setSendVitals(true);
        expect(hub.posts, hasLength(1));
        expect(hub.posts.single.method, 'POST');
        expect(hub.posts.single.path, '/v1/overlay/vitals');
        expect(hub.posts.single.headers['Authorization'], 'Bearer tok');
        expect(hub.allItems, [
          {
            'day': hsDay(kNow),
            'metric': 'recovery',
            'value': 64.0,
            'computed_at': kNow.toUtc().toIso8601String(),
          },
          {
            'day': hsDay(kNow),
            'metric': 'strain',
            'value': 11.2,
            'low': 8.5,
            'high': 12.0,
            'computed_at': kNow.toUtc().toIso8601String(),
          },
        ]);

        // Unchanged: nothing sent again.
        await host.collect();
        expect(hub.posts, hasLength(1));

        // Changed recovery only: only recovery goes again.
        rec = 70.0;
        await host.collect();
        expect(hub.posts, hasLength(2));
        expect(hub.batches.last, [
          {
            'day': hsDay(kNow),
            'metric': 'recovery',
            'value': 70.0,
            'computed_at': kNow.toUtc().toIso8601String(),
          },
        ]);
      },
    );

    test(
      '404 and 405 keep pending items, stay quiet, and replay once available',
      () async {
        for (final status in [404, 405]) {
          final hub = _Hub()..postStatus = status;
          final tokens = MemoryTokens('tok');
          final host = hostFor(
            hub,
            tokens,
            vitalsSource: () async => [
              HsVital(
                day: hsDay(kNow),
                metric: 'recovery',
                value: 68,
                computedAt: kNow,
              ),
            ],
          );
          await host.load();
          await host.uploads.addMeasured(
            HsMeasured(
              day: hsDay(kNow, 1),
              source: 'strap',
              computedAt: kNow,
              steps: 100,
            ),
          );
          await host.setSendVitals(true);

          expect(tokens.value, 'tok', reason: 'status $status');
          expect(host.problem, isNull, reason: 'status $status');
          expect(host.controller.visible, isTrue, reason: 'status $status');
          expect(host.uploads.length, 1, reason: 'status $status');
          expect(host.vitals.length, 1, reason: 'status $status');

          hub.postStatus = 200;
          await host.collect();
          expect(host.vitals.length, 0, reason: 'status $status');
          expect(hub.allItems.last['value'], 68.0, reason: 'status $status');
        }
      },
    );

    test('401 on POST unlinks and clears the vitals queue', () async {
      final hub = _Hub()..postStatus = 401;
      final tokens = MemoryTokens('tok');
      final host = hostFor(
        hub,
        tokens,
        vitalsSource: () async => [
          HsVital(
            day: hsDay(kNow),
            metric: 'recovery',
            value: 68,
            computedAt: kNow,
          ),
        ],
      );
      await host.load();
      await host.setSendVitals(true);
      expect(tokens.value, isNull);
      expect(host.linked, isFalse);
      expect(host.vitals.length, 0);
      expect(host.vitals.enabled, isFalse);
    });

    test('401 on DELETE unlinks and clears pendingDelete', () async {
      final hub = _Hub()..deleteStatus = 401;
      final tokens = MemoryTokens('tok');
      final host = hostFor(hub, tokens);
      await host.load();
      await host.setSendVitals(true);
      await host.setSendVitals(false);
      expect(tokens.value, isNull);
      expect(host.linked, isFalse);
      expect(host.vitals.pendingDelete, isFalse);
    });

    test('switch-off waits until the figures taken back are deleted', () async {
      final hub = _Hub()..deleteStatus = 503;
      final tokens = MemoryTokens('tok');
      final host = hostFor(hub, tokens);
      await host.load();
      await host.setSendVitals(true);
      await host.setSendVitals(false);
      expect(host.vitals.pendingDelete, isTrue);
      await host.switchOff();
      expect(host.linked, isTrue);
      expect(host.problem, contains('desk deck figures'));
      hub.deleteStatus = 200;
      await host.switchOff();
      expect(host.vitals.pendingDelete, isFalse);
      expect((host.linked, host.serverKept), (false, true));
    });

    test('batches at most 200 items per POST', () async {
      final hub = _Hub();
      final items = <HsVital>[];
      // 150 days x 3 metrics = 450 items -> batches of 200, 200, 50.
      for (var back = 0; back < 150; back++) {
        final d = hsDay(kNow, back);
        items.add(
          HsVital(day: d, metric: 'recovery', value: 60, computedAt: kNow),
        );
        items.add(
          HsVital(day: d, metric: 'strain', value: 10, computedAt: kNow),
        );
        items.add(
          HsVital(day: d, metric: 'weight_kg', value: 74, computedAt: kNow),
        );
      }
      final host = hostFor(
        hub,
        MemoryTokens('tok'),
        vitalsSource: () async => items,
      );
      await host.load();
      await host.setSendVitals(true);

      expect(hub.posts, hasLength(3));
      expect(hub.batches.map((b) => b.length).toList(), [200, 200, 50]);
      expect(hub.allItems, hasLength(450));
      expect(host.vitals.length, 0);
    });

    test(
      'one entry per (day, metric), newest computed_at wins while offline',
      () async {
        final hub = _Hub()..down = true;
        final q = HsVitalsQueue(
          transport: hub,
          token: () => 'tok',
          onUnauthorized: () async {},
          now: () => kNow,
        );
        await q.setEnabled(true);
        final day = hsDay(kNow);
        final t1 = kNow.subtract(const Duration(hours: 2));
        final t2 = kNow.subtract(const Duration(hours: 1));
        await q.add(
          HsVital(day: day, metric: 'strain', value: 6.0, computedAt: t2),
          today: day,
        );
        // Older computed_at must not overwrite newer.
        await q.add(
          HsVital(day: day, metric: 'strain', value: 3.0, computedAt: t1),
          today: day,
        );
        expect(q.length, 1);

        hub.down = false;
        await q.flush();
        expect(hub.allItems.single['value'], 6.0);
      },
    );

    test('out-of-bounds, unknown metrics, half strain targets and >183d are dropped', () async {
      final hub = _Hub();
      final q = HsVitalsQueue(
        transport: hub,
        token: () => 'tok',
        onUnauthorized: () async {},
        now: () => kNow,
      );
      await q.setEnabled(true);
      final day = hsDay(kNow);
      await q.addAll([
        HsVital(day: day, metric: 'recovery', value: -1, computedAt: kNow),
        HsVital(day: day, metric: 'recovery', value: 101, computedAt: kNow),
        HsVital(day: day, metric: 'strain', value: 22, computedAt: kNow),
        HsVital(
          day: day,
          metric: 'strain',
          value: 10,
          low: 8,
          computedAt: kNow,
        ),
        HsVital(
          day: day,
          metric: 'strain',
          value: 10,
          low: 14,
          high: 9,
          computedAt: kNow,
        ),
        HsVital(day: day, metric: 'weight_kg', value: 15, computedAt: kNow),
        HsVital(day: day, metric: 'body_fat_pct', value: 1.5, computedAt: kNow),
        HsVital(day: day, metric: 'bench_1rm_kg', value: 100, computedAt: kNow),
        HsVital(
          day: hsDay(kNow, 184),
          metric: 'recovery',
          value: 70,
          computedAt: kNow,
        ),
        HsVital(
          day: hsDay(kNow, -1),
          metric: 'recovery',
          value: 70,
          computedAt: kNow,
        ),
        // Exactly 183 days back is allowed.
        HsVital(
          day: hsDay(kNow, 183),
          metric: 'recovery',
          value: 71,
          computedAt: kNow,
        ),
      ], today: day);
      await q.flush();
      expect(hub.allItems, hasLength(1));
      expect(hub.allItems.single['day'], hsDay(kNow, 183));
    });

    test(
      '422 drops the refused batch; rejected today is kept for next collect',
      () async {
        final hub = _Hub()..postStatus = 422;
        final q = HsVitalsQueue(
          transport: hub,
          token: () => 'tok',
          onUnauthorized: () async {},
          now: () => kNow,
        );
        await q.setEnabled(true);
        final day = hsDay(kNow);
        await q.add(
          HsVital(day: day, metric: 'recovery', value: 65, computedAt: kNow),
          today: day,
        );
        await q.flush();
        expect(q.length, 0);

        hub.postStatus = 200;
        hub.rejected = 1;
        await q.add(
          HsVital(day: day, metric: 'recovery', value: 66, computedAt: kNow),
          today: day,
        );
        await q.flush();
        expect(q.length, 1);

        hub.rejected = 0;
        await q.flush();
        expect(q.length, 0);
      },
    );

    test('turning OFF calls DELETE until confirmed, including after restart', () async {
      final dir = Directory.systemTemp.createTempSync('hs_vitals_del');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/vitals_queue.json');
      final hub = _Hub();

      HsVitalsQueue makeQueue() => HsVitalsQueue(
        transport: hub,
        token: () => 'tok',
        onUnauthorized: () async {},
        file: file,
        now: () => kNow,
      );

      final first = makeQueue();
      await first.setEnabled(true);
      await first.add(
        HsVital(
          day: hsDay(kNow),
          metric: 'recovery',
          value: 64,
          computedAt: kNow,
        ),
        today: hsDay(kNow),
      );
      await first.flush();
      expect(hub.posts, hasLength(1));

      // Offline when turning off: queued delete stays pending.
      hub.down = true;
      await first.setEnabled(false);
      await first.flush();
      expect(first.enabled, isFalse);
      expect(first.pendingDelete, isTrue);
      expect(hub.deletes, isEmpty);

      // Restart while server returns 500: still pending.
      hub.down = false;
      hub.deleteStatus = 500;
      final second = makeQueue();
      await second.load();
      expect(second.enabled, isFalse);
      expect(second.pendingDelete, isTrue);
      await second.flush();
      expect(hub.deletes, hasLength(1));
      expect(hub.deletes.single.path, '/v1/overlay/vitals');
      expect(second.pendingDelete, isTrue);

      // Restart again while server returns 404: still pending.
      hub.deleteStatus = 404;
      final third = makeQueue();
      await third.load();
      await third.flush();
      expect(hub.deletes, hasLength(2));
      expect(third.pendingDelete, isTrue);

      // Server finally confirms 200 {"status":"ok",...}: done, no more deletes.
      hub.deleteStatus = 200;
      final fourth = makeQueue();
      await fourth.load();
      await fourth.flush();
      expect(hub.deletes, hasLength(3));
      expect(fourth.pendingDelete, isFalse);

      // After confirmation, another restart sends nothing.
      final fifth = makeQueue();
      await fifth.load();
      await fifth.flush();
      expect(hub.deletes, hasLength(3));
      expect(hub.posts, hasLength(1));
    });

    test(
      'turning ON asks permission; refusal still sends recovery and strain',
      () async {
        var permAsked = 0;
        final hub = _Hub();
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          requestVitalsPermission: () async {
            permAsked++;
            return false;
          },
          vitalsSource: () async => [
            HsVital(
              day: hsDay(kNow),
              metric: 'recovery',
              value: 70,
              computedAt: kNow,
            ),
          ],
        );
        await host.load();
        await host.setSendVitals(true);
        expect(permAsked, 1);
        expect(host.vitals.enabled, isTrue);
        expect(hub.allItems.single['metric'], 'recovery');
      },
    );

    test(
      'switchOff (unlink) and forget (reset) clear the vitals queue',
      () async {
        final hub = _Hub()..down = true;
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          vitalsSource: () async => [
            HsVital(
              day: hsDay(kNow),
              metric: 'recovery',
              value: 70,
              computedAt: kNow,
            ),
          ],
        );
        await host.load();
        await host.setSendVitals(true);
        expect(host.vitals.length, 1);
        await host.switchOff();
        expect(host.linked, isFalse);
        expect(host.vitals.length, 0);
        expect(host.vitals.enabled, isFalse);

        // Reset via forget() also clears.
        final host2 = hostFor(
          hub,
          MemoryTokens('tok'),
          vitalsSource: () async => [
            HsVital(
              day: hsDay(kNow),
              metric: 'recovery',
              value: 70,
              computedAt: kNow,
            ),
          ],
        );
        await host2.load();
        await host2.setSendVitals(true);
        expect(host2.vitals.length, 1);
        await host2.forget();
        expect(host2.vitals.length, 0);
        expect(host2.vitals.enabled, isFalse);
      },
    );

    test(
      'a cleared queue stays cleared when its folder cannot delete files',
      () async {
        final dir = Directory.systemTemp.createTempSync('hs_vitals_ro');
        addTearDown(() {
          Process.runSync('chmod', ['700', dir.path]);
          dir.deleteSync(recursive: true);
        });
        final hub = _Hub()..down = true;
        HsVitalsQueue make() => HsVitalsQueue(
          transport: hub,
          token: () => 'tok',
          onUnauthorized: () async {},
          file: File('${dir.path}/vitals_queue.json'),
          now: () => kNow,
        );
        final first = make();
        await first.setEnabled(true);
        await first.add(
          HsVital(
            day: hsDay(kNow),
            metric: 'recovery',
            value: 68,
            computedAt: kNow,
          ),
          today: hsDay(kNow),
        );
        Process.runSync('chmod', ['500', dir.path]);
        await first.clear();
        final second = make();
        await second.load();
        expect(second.length, 0);
        expect(second.enabled, isFalse);
        expect(second.pendingDelete, isFalse);
      },
      testOn: 'linux',
    );

    test('24-hour full resend repopulates unchanged window and persists full_sent_at', () async {
      final dir = Directory.systemTemp.createTempSync('hs_vitals_24h');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/vitals_queue.json');
      var clock = kNow;
      final hub = _Hub();

      HsVitalsQueue makeQueue() => HsVitalsQueue(
        transport: hub,
        token: () => 'tok',
        onUnauthorized: () async {},
        file: file,
        now: () => clock,
      );

      final day = hsDay(kNow);
      List<HsVital> window(double rec) => [
        HsVital(day: day, metric: 'recovery', value: rec, computedAt: kNow),
        HsVital(day: day, metric: 'strain', value: 10.5, computedAt: kNow),
      ];

      final q1 = makeQueue();
      await q1.setEnabled(true);
      await q1.addAll(window(64), today: day);
      await q1.flush();
      expect(hub.posts, hasLength(1));
      expect(hub.batches.last, hasLength(2));
      expect(q1.fullSentAt, kNow.toUtc());
      final saved1 = jsonDecode(file.readAsStringSync()) as Map;
      expect(saved1['full_sent_at'], kNow.toUtc().toIso8601String());

      // Under 24h: unchanged values are not resent.
      clock = kNow.add(const Duration(hours: 12));
      await q1.addAll(window(64), today: hsDay(clock));
      await q1.flush();
      expect(hub.posts, hasLength(1));

      // Under 24h: a single changed metric sends alone and does NOT move full_sent_at.
      await q1.addAll(window(68), today: hsDay(clock));
      await q1.flush();
      expect(hub.posts, hasLength(2));
      expect(hub.batches.last, hasLength(1));
      expect(q1.fullSentAt, kNow.toUtc());

      // Across a restart, still under 24h: nothing resent.
      clock = kNow.add(const Duration(hours: 23, minutes: 59));
      final q2 = makeQueue();
      await q2.load();
      expect(q2.fullSentAt, kNow.toUtc());
      await q2.addAll(window(68), today: hsDay(clock));
      await q2.flush();
      expect(hub.posts, hasLength(2));

      // At 24h across a restart: whole unchanged window is resent and stamped.
      clock = kNow.add(const Duration(hours: 24));
      final q3 = makeQueue();
      await q3.load();
      await q3.addAll(window(68), today: hsDay(clock));
      await q3.flush();
      expect(hub.posts, hasLength(3));
      expect(hub.batches.last, hasLength(2));
      expect(q3.fullSentAt, clock.toUtc());
      final saved2 = jsonDecode(file.readAsStringSync()) as Map;
      expect(saved2['full_sent_at'], clock.toUtc().toIso8601String());

      // Immediately after the full resend: unchanged values are deduplicated again.
      clock = clock.add(const Duration(minutes: 5));
      await q3.addAll(window(68), today: hsDay(clock));
      await q3.flush();
      expect(hub.posts, hasLength(3));
    });

    test('partial-batch failure, 422, or deferred today does not stamp full_sent_at', () async {
      final dir = Directory.systemTemp.createTempSync('hs_vitals_partial');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/vitals_queue.json');
      final items = <HsVital>[];
      // 125 days x 2 metrics = 250 items -> batches of 200 and 50.
      for (var back = 0; back < 125; back++) {
        final d = hsDay(kNow, back);
        items.add(
          HsVital(day: d, metric: 'recovery', value: 62, computedAt: kNow),
        );
        items.add(
          HsVital(day: d, metric: 'strain', value: 9.5, computedAt: kNow),
        );
      }

      // Case 1: batch 1 returns 200, batch 2 returns 500 -> full_sent_at stays null.
      var call = 0;
      final hub = _Hub()
        ..onPost = (r) async {
          call++;
          if (call == 2) return const OverlayReply(500, '{}');
          final n = ((jsonDecode(r.body!) as Map)['items'] as List).length;
          return OverlayReply(
            200,
            jsonEncode({
              'status': 'ok',
              'applied': n,
              'stale': 0,
              'rejected': 0,
            }),
          );
        };
      final q = HsVitalsQueue(
        transport: hub,
        token: () => 'tok',
        onUnauthorized: () async {},
        file: file,
        now: () => kNow,
      );
      await q.setEnabled(true);
      await q.addAll(items, today: hsDay(kNow));
      await q.flush();
      expect(hub.posts, hasLength(2));
      expect(q.length, 50);
      expect(q.fullSentAt, isNull);
      final savedPartial = jsonDecode(file.readAsStringSync()) as Map;
      expect(savedPartial['full_sent_at'], isNull);
      expect(
        savedPartial['full_pass_started_at'],
        kNow.toUtc().toIso8601String(),
      );

      // Reload from disk and collect again (matching HsOverlayHost._sendVitals):
      // batch 1 must NOT be re-queued; only the 50 remaining items are sent and
      // full_sent_at is stamped once batch 2 succeeds.
      final qReloaded = HsVitalsQueue(
        transport: hub,
        token: () => 'tok',
        onUnauthorized: () async {},
        file: file,
        now: () => kNow,
      );
      await qReloaded.load();
      await qReloaded.addAll(items, today: hsDay(kNow));
      await qReloaded.flush();
      expect(hub.posts, hasLength(3));
      expect(hub.batches.last, hasLength(50));
      expect(qReloaded.length, 0);
      expect(qReloaded.fullSentAt, kNow.toUtc());
      final savedDone = jsonDecode(file.readAsStringSync()) as Map;
      expect(savedDone['full_sent_at'], kNow.toUtc().toIso8601String());
      expect(savedDone['full_pass_started_at'], isNull);

      // Case 2: batch 1 dropped on 422, batch 2 accepted -> full_sent_at NOT stamped.
      var call422 = 0;
      final hub422 = _Hub()
        ..onPost = (r) async {
          call422++;
          if (call422 == 1) return const OverlayReply(422, '{}');
          final n = ((jsonDecode(r.body!) as Map)['items'] as List).length;
          return OverlayReply(
            200,
            jsonEncode({
              'status': 'ok',
              'applied': n,
              'stale': 0,
              'rejected': 0,
            }),
          );
        };
      final q422 = HsVitalsQueue(
        transport: hub422,
        token: () => 'tok',
        onUnauthorized: () async {},
        now: () => kNow,
      );
      await q422.setEnabled(true);
      await q422.addAll(items, today: hsDay(kNow));
      await q422.flush();
      expect(q422.length, 0);
      expect(q422.fullSentAt, isNull);

      // Case 3: today deferred via rejected > 0 -> earlier items are NOT
      // re-POSTed on subsequent addAll + flush, and full_sent_at is stamped
      // only once today is accepted.
      final hubDef = _Hub()..rejected = 1;
      final qDef = HsVitalsQueue(
        transport: hubDef,
        token: () => 'tok',
        onUnauthorized: () async {},
        now: () => kNow,
      );
      final defItems = [
        HsVital(
          day: hsDay(kNow, 1),
          metric: 'recovery',
          value: 64,
          computedAt: kNow,
        ),
        HsVital(
          day: hsDay(kNow),
          metric: 'recovery',
          value: 66,
          computedAt: kNow,
        ),
      ];
      await qDef.setEnabled(true);
      await qDef.addAll(defItems, today: hsDay(kNow));
      await qDef.flush();
      expect(hubDef.posts, hasLength(1));
      expect(hubDef.batches.last, hasLength(2));
      expect(qDef.length, 1);
      expect(qDef.fullSentAt, isNull);

      // Next collect while today is still deferred: only today is retried.
      await qDef.addAll(defItems, today: hsDay(kNow));
      await qDef.flush();
      expect(hubDef.posts, hasLength(2));
      expect(hubDef.batches.last, hasLength(1));
      expect(hubDef.batches.last.single['day'], hsDay(kNow));
      expect(qDef.length, 1);
      expect(qDef.fullSentAt, isNull);

      // Server catches up: today accepted, earlier item still not re-POSTed.
      hubDef.rejected = 0;
      await qDef.addAll(defItems, today: hsDay(kNow));
      await qDef.flush();
      expect(hubDef.posts, hasLength(3));
      expect(hubDef.batches.last, hasLength(1));
      expect(hubDef.batches.last.single['day'], hsDay(kNow));
      expect(qDef.length, 0);
      expect(qDef.fullSentAt, kNow.toUtc());
    });

    test('partial full pass survives restart without addAll, concurrent addAll, and expires after 24h', () async {
      final dir = Directory.systemTemp.createTempSync('hs_vitals_pass');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/vitals_queue.json');
      final items = <HsVital>[];
      // 125 days x 2 metrics = 250 items -> batches of 200 and 50.
      for (var back = 0; back < 125; back++) {
        final d = hsDay(kNow, back);
        items.add(
          HsVital(day: d, metric: 'recovery', value: 62, computedAt: kNow),
        );
        items.add(
          HsVital(day: d, metric: 'strain', value: 9.5, computedAt: kNow),
        );
      }

      // Sub-case A: restart between batch 1 and batch 2, then flush()
      // directly without addAll -> still stamps full_sent_at.
      var callA = 0;
      final hubA = _Hub()
        ..onPost = (r) async {
          callA++;
          if (callA == 2) return const OverlayReply(500, '{}');
          final n = ((jsonDecode(r.body!) as Map)['items'] as List).length;
          return OverlayReply(
            200,
            jsonEncode({
              'status': 'ok',
              'applied': n,
              'stale': 0,
              'rejected': 0,
            }),
          );
        };
      final qA1 = HsVitalsQueue(
        transport: hubA,
        token: () => 'tok',
        onUnauthorized: () async {},
        file: file,
        now: () => kNow,
      );
      await qA1.setEnabled(true);
      await qA1.addAll(items, today: hsDay(kNow));
      await qA1.flush();
      expect(hubA.posts, hasLength(2));
      expect(qA1.length, 50);

      final qA2 = HsVitalsQueue(
        transport: hubA,
        token: () => 'tok',
        onUnauthorized: () async {},
        file: file,
        now: () => kNow,
      );
      await qA2.load();
      await qA2.flush();
      expect(hubA.posts, hasLength(3));
      expect(hubA.batches.last, hasLength(50));
      expect(qA2.length, 0);
      expect(qA2.fullSentAt, kNow.toUtc());

      // Sub-case B: concurrent addAll while batch 2 is in flight must not
      // wipe _sent or re-POST batch 1 in the same flush loop.
      var callB = 0;
      final batch2Entered = Completer<void>();
      final batch2Release = Completer<void>();
      final hubB = _Hub()
        ..onPost = (r) async {
          callB++;
          if (callB == 2) {
            batch2Entered.complete();
            await batch2Release.future;
          }
          final n = ((jsonDecode(r.body!) as Map)['items'] as List).length;
          return OverlayReply(
            200,
            jsonEncode({
              'status': 'ok',
              'applied': n,
              'stale': 0,
              'rejected': 0,
            }),
          );
        };
      final qB = HsVitalsQueue(
        transport: hubB,
        token: () => 'tok',
        onUnauthorized: () async {},
        now: () => kNow,
      );
      await qB.setEnabled(true);
      await qB.addAll(items, today: hsDay(kNow));
      final flushB = qB.flush();
      await batch2Entered.future;
      await qB.addAll(items, today: hsDay(kNow));
      batch2Release.complete();
      await flushB;
      expect(hubB.posts, hasLength(2));
      expect(hubB.batches.map((b) => b.length).toList(), [200, 50]);
      expect(qB.length, 0);
      expect(qB.fullSentAt, kNow.toUtc());

      // Sub-case C: if a partial pass is not finished within 24h, the next
      // addAll starts a fresh pass and re-uploads the full window.
      var clock = kNow;
      var callC = 0;
      final hubC = _Hub()
        ..onPost = (r) async {
          callC++;
          if (callC == 2) return const OverlayReply(429, '{}');
          final n = ((jsonDecode(r.body!) as Map)['items'] as List).length;
          return OverlayReply(
            200,
            jsonEncode({
              'status': 'ok',
              'applied': n,
              'stale': 0,
              'rejected': 0,
            }),
          );
        };
      final qC = HsVitalsQueue(
        transport: hubC,
        token: () => 'tok',
        onUnauthorized: () async {},
        now: () => clock,
      );
      await qC.setEnabled(true);
      await qC.addAll(items, today: hsDay(clock));
      await qC.flush();
      expect(hubC.posts, hasLength(2));
      expect(qC.fullSentAt, isNull);

      clock = kNow.add(const Duration(hours: 24));
      await qC.addAll(items, today: hsDay(clock));
      await qC.flush();
      expect(hubC.posts, hasLength(4));
      expect(hubC.batches.sublist(2).map((b) => b.length).toList(), [200, 50]);
      expect(qC.length, 0);
      expect(qC.fullSentAt, clock.toUtc());
    });

    test('POST 200 without {"status":"ok"} keeps items and retries', () async {
      final hub = _Hub()..postBody = '<html>Captive portal</html>';
      final q = HsVitalsQueue(
        transport: hub,
        token: () => 'tok',
        onUnauthorized: () async {},
        now: () => kNow,
      );
      await q.setEnabled(true);
      await q.add(
        HsVital(
          day: hsDay(kNow),
          metric: 'recovery',
          value: 67,
          computedAt: kNow,
        ),
        today: hsDay(kNow),
      );
      await q.flush();
      expect(q.length, 1);
      expect(q.fullSentAt, isNull);

      hub.postBody = '{"status":"error"}';
      await q.flush();
      expect(q.length, 1);
      expect(q.fullSentAt, isNull);

      hub.postBody = null;
      await q.flush();
      expect(q.length, 0);
      expect(q.fullSentAt, kNow.toUtc());
    });

    test('toggle OFF then ON while DELETE is in flight sends new vitals after DELETE', () async {
      final deleteEntered = Completer<void>();
      final deleteReply = Completer<OverlayReply>();
      final events = <String>[];
      final hub = _Hub()
        ..onDelete = (r) async {
          events.add('delete_start');
          deleteEntered.complete();
          final reply = await deleteReply.future;
          events.add('delete_end');
          return reply;
        }
        ..onPost = (r) async {
          events.add('post');
          final n = ((jsonDecode(r.body!) as Map)['items'] as List).length;
          return OverlayReply(
            200,
            jsonEncode({
              'status': 'ok',
              'applied': n,
              'stale': 0,
              'rejected': 0,
            }),
          );
        };

      final host = hostFor(
        hub,
        MemoryTokens('tok'),
        vitalsSource: () async => [
          HsVital(
            day: hsDay(kNow),
            metric: 'recovery',
            value: 66,
            computedAt: kNow,
          ),
        ],
      );
      await host.load();
      await host.setSendVitals(true);
      expect(hub.posts, hasLength(1));

      final offFuture = host.setSendVitals(false);
      await deleteEntered.future;

      final onFuture = host.setSendVitals(true);
      await Future<void>.delayed(Duration.zero);
      // Must not POST while the DELETE is still in flight.
      expect(hub.posts, hasLength(1));

      deleteReply.complete(
        const OverlayReply(200, '{"status":"ok","removed":1}'),
      );
      await Future.wait([offFuture, onFuture]);

      expect(host.vitals.enabled, isTrue);
      expect(host.vitals.pendingDelete, isFalse);
      expect(hub.posts, hasLength(2));
      expect(host.vitals.length, 0);
      expect(events, ['post', 'delete_start', 'delete_end', 'post']);
    });

    test(
      'concurrent _persist calls serialize and never lose pendingDelete',
      () async {
        final dir = Directory.systemTemp.createTempSync('hs_vitals_persist');
        addTearDown(() => dir.deleteSync(recursive: true));
        final realFile = File('${dir.path}/vitals_queue.json');
        final gated = _GatedWriteFile(realFile);
        final hub = _Hub();
        final q = HsVitalsQueue(
          transport: hub,
          token: () => 'tok',
          onUnauthorized: () async {},
          file: gated,
          now: () => kNow,
        );
        await q.setEnabled(true);
        await q.add(
          HsVital(
            day: hsDay(kNow),
            metric: 'recovery',
            value: 64,
            computedAt: kNow,
          ),
          today: hsDay(kNow),
        );

        // Hold the 200-OK persist inside flush() while setEnabled(false) runs.
        final entered = Completer<void>();
        final release = Completer<void>();
        gated
          ..heldEntered = entered
          ..releaseHold = release
          ..holdWhen = (s) =>
              s.contains('"on":true') && s.contains('"pending":{}');

        final flushFuture = q.flush();
        await entered.future;
        final offFuture = q.setEnabled(false);
        await Future<void>.delayed(Duration.zero);
        release.complete();
        await Future.wait([flushFuture, offFuture]);

        expect(gated.maxInFlight, 1);
        final reloaded = HsVitalsQueue(
          transport: hub,
          token: () => 'tok',
          onUnauthorized: () async {},
          file: realFile,
          now: () => kNow,
        );
        await reloaded.load();
        expect(reloaded.enabled, isFalse);
        expect(reloaded.pendingDelete, isTrue);
        expect(reloaded.length, 0);
      },
    );
  });

  group('collector: recovery, strain, target, imports and settled nights', () {
    final today = hsDay(kNow);
    final yesterday = hsDay(kNow, 1);

    test('imported, partial and skipped days are never sent', () async {
      final collector = HsVitalsCollector(
        days: FakeDays([
          _vitalDayRow(hsDay(kNow, 1), imported: 1),
          _vitalDayRow(hsDay(kNow, 2), payloadImported: true),
          _vitalDayRow(hsDay(kNow, 3), partial: 1),
          _vitalDayRow(hsDay(kNow, 4), skipped: 1),
          _vitalDayRow(hsDay(kNow, 5), readiness: 75, strain: 11.4),
        ]),
        now: () => kNow,
      );
      final items = await collector.collect();
      expect({for (final i in items) i.day}, {hsDay(kNow, 5)});
      expect({for (final i in items) i.metric}, {'recovery', 'strain'});
    });

    test('today recovery waits for settled night; pinned headline wins once settled', () async {
      final unsettled = HsVitalsCollector(
        days: FakeDays([
          _vitalDayRow(today, readiness: 72, strain: 8.2, settled: false),
        ]),
        recoveryPin: (_) async => 68,
        now: () => kNow,
      );
      final uItems = await unsettled.collect();
      expect(uItems.where((i) => i.metric == 'recovery'), isEmpty);
      expect(uItems.where((i) => i.metric == 'strain').single.value, 8.2);

      final settled = HsVitalsCollector(
        days: FakeDays([
          _vitalDayRow(today, readiness: 72, strain: 8.2, settled: true),
        ]),
        recoveryPin: (_) async => 68,
        now: () => kNow,
      );
      final sItems = await settled.collect();
      expect(sItems.where((i) => i.metric == 'recovery').single.value, 68.0);
    });

    test(
      'strain target goes on today only; older days never carry low/high',
      () async {
        final collector = HsVitalsCollector(
          days: FakeDays([
            _vitalDayRow(today, readiness: 70, strain: 9.5, settled: true),
            _vitalDayRow(yesterday, readiness: 65, strain: 12.1),
          ]),
          strainTarget: (d) async =>
              (low: 8.0, high: 11.5, computedAt: kNow.toUtc()),
          now: () => kNow,
        );
        final items = await collector.collect();
        final todayStrain = items.singleWhere(
          (i) => i.day == today && i.metric == 'strain',
        );
        final prevStrain = items.singleWhere(
          (i) => i.day == yesterday && i.metric == 'strain',
        );
        expect(todayStrain.low, 8.0);
        expect(todayStrain.high, 11.5);
        expect(prevStrain.low, isNull);
        expect(prevStrain.high, isNull);
        expect(prevStrain.toJson().containsKey('low'), isFalse);
        expect(prevStrain.toJson().containsKey('high'), isFalse);
      },
    );

    test(
      'tombstones are never invented for absent figures or store errors',
      () async {
        final hub = _Hub();
        final health = _FakeHealth(
          granted: {
            HealthDataType.WEIGHT: true,
            HealthDataType.BODY_FAT_PERCENTAGE: true,
          },
          throwOnRead: true,
        );
        final collector = HsVitalsCollector(
          days: FakeDays([
            _vitalDayRow(today, readiness: null, strain: null, settled: true),
          ]),
          scaleWeighings: () async => throw StateError('db locked'),
          healthBody: HsPlatformHealthBodySource(
            health: health,
            isApple: false,
            packageName: () async => _kOwnApp,
          ),
          now: () => kNow,
        );
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          vitalsSource: collector.collect,
        );
        await host.load();
        await host.setSendVitals(true);

        expect(hub.posts, isEmpty);
        expect(hub.deletes, isEmpty);
        expect(host.vitals.length, 0);
      },
    );

    test('batch scalar path reads past days in one call and only fetches today row', () async {
      final d1 = hsDay(kNow, 1);
      final d2 = hsDay(kNow, 2);
      final d3 = hsDay(kNow, 3);
      final days = _CountingDays([
        _vitalDayRow(today, readiness: 70, strain: 9.1, settled: true),
        _vitalDayRow(d1, readiness: 68, strain: 11.2),
        _vitalDayRow(d2, readiness: 74, strain: 8.7),
        _vitalDayRow(d3, readiness: 60, strain: 12.0, partial: 1),
      ]);
      var scalarCalls = 0;
      List<String>? askedKeys;
      final collector = HsVitalsCollector(
        days: days,
        dayScalars: (limit, keys) async {
          scalarCalls++;
          askedKeys = keys;
          return [
            {'day_id': today, 'readiness': 70.0, 'strain': 9.1},
            {'day_id': d1, 'readiness': 68.0, 'strain': 11.2},
            {'day_id': d2, 'readiness': 74.0, 'strain': 8.7},
            {'day_id': d3, 'readiness': 60.0, 'strain': 12.0},
          ];
        },
        recoveryPin: (_) async => 71,
        strainTarget: (_) async =>
            (low: 8.0, high: 11.5, computedAt: kNow.toUtc()),
        now: () => kNow,
      );

      final items = await collector.collect();
      expect(scalarCalls, 1);
      expect(askedKeys, ['readiness', 'strain']);
      expect(days.dayCalls, [today]);
      final byKey = {for (final i in items) '${i.day}|${i.metric}': i};
      expect(byKey.keys, {
        '$today|recovery',
        '$today|strain',
        '$d1|recovery',
        '$d1|strain',
        '$d2|recovery',
        '$d2|strain',
      });
      expect(byKey['$today|recovery']!.value, 71.0);
      expect(byKey['$today|strain']!.low, 8.0);
      expect(byKey['$today|strain']!.high, 11.5);
      expect(byKey['$d1|recovery']!.value, 68.0);
      expect(byKey['$d1|strain']!.value, 11.2);
      expect(byKey['$d1|strain']!.low, isNull);
      expect(byKey['$d2|recovery']!.value, 74.0);
      expect(byKey['$d2|strain']!.value, 8.7);

      // Warm cache: second collect skips re-querying past scalars and only reads today.
      await collector.collect();
      expect(scalarCalls, 1);
      expect(days.dayCalls, [today, today]);
    });

    test('HsSendableDays collects past own days via recentDayScalars and skips imports', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      final prevDbName = LocalDb.dbName;
      LocalDb.dbName = 'hs_vitals_sendable_test.db';
      final dbPath = p.join(
        await databaseFactory.getDatabasesPath(),
        LocalDb.dbName,
      );
      await LocalDb.close();
      await databaseFactory.deleteDatabase(dbPath);
      addTearDown(() async {
        await LocalDb.close();
        if (File(dbPath).existsSync()) {
          await databaseFactory.deleteDatabase(dbPath);
        }
        LocalDb.dbName = prevDbName;
      });

      final pastOwn = hsDay(kNow, 2);
      final pastImported = hsDay(kNow, 3);
      final todayPayload = jsonDecode(
        _vitalDayRow(
              today,
              readiness: 67,
              strain: 8.5,
              settled: true,
            )['payload_json']
            as String,
      ) as Map<String, dynamic>;
      todayPayload[kOwnInputsKey] = true;
      todayPayload['series'] = {
        'hr_curve': {
          't0': 1000,
          'dt': 60,
          'v': [60, 62, 64],
        },
      };

      final ownPayload = jsonDecode(
        _vitalDayRow(pastOwn, readiness: 73, strain: 11.4)['payload_json']
            as String,
      ) as Map<String, dynamic>;
      ownPayload[kOwnInputsKey] = true;
      ownPayload['series'] = {
        'hr_curve': {
          't0': 1000,
          'dt': 60,
          'v': [58, 60, 61],
        },
      };

      final impPayload = jsonDecode(
        _vitalDayRow(
              pastImported,
              readiness: 88,
              strain: 14.0,
              payloadImported: true,
            )['payload_json']
            as String,
      ) as Map<String, dynamic>;
      impPayload['source'] = 'whoop_export';

      await LocalDb.putDayResult(
        dayId: today,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode(todayPayload),
        windowJson: '{}',
        finalized: true,
        readiness: 67.0,
        source: 'band',
        series: const {'readiness': 67.0, 'strain': 8.5},
      );
      await LocalDb.putDayResult(
        dayId: pastOwn,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode(ownPayload),
        windowJson: '{}',
        finalized: true,
        readiness: 73.0,
        source: 'band',
        series: const {'readiness': 73.0, 'strain': 11.4},
      );
      await LocalDb.putDayResult(
        dayId: pastImported,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode(impPayload),
        windowJson: '{}',
        finalized: true,
        readiness: 88.0,
        source: 'whoop_export',
        series: const {'readiness': 88.0, 'strain': 14.0},
      );

      final collector = HsVitalsCollector(
        days: const HsSendableDays(),
        recoveryPin: (_) async => 69,
        strainTarget: (_) async =>
            (low: 8.0, high: 12.0, computedAt: kNow.toUtc()),
        now: () => kNow,
      );
      final items = await collector.collect();
      final byKey = {for (final i in items) '${i.day}|${i.metric}': i};
      expect(byKey.keys, {
        '$today|recovery',
        '$today|strain',
        '$pastOwn|recovery',
        '$pastOwn|strain',
      });
      expect(byKey['$today|recovery']!.value, 69.0);
      expect(byKey['$today|strain']!.value, 8.5);
      expect(byKey['$today|strain']!.low, 8.0);
      expect(byKey['$today|strain']!.high, 12.0);
      expect(byKey['$pastOwn|recovery']!.value, 73.0);
      expect(byKey['$pastOwn|strain']!.value, 11.4);
      expect(byKey['$pastOwn|strain']!.low, isNull);
    });
  });

  group('collector: weight, body fat, own-source, household and platform units', () {
    final day1 = DateTime(2026, 11, 20, 8, 0);
    final day2 = DateTime(2026, 11, 22, 8, 0);
    final day2Eve = DateTime(2026, 11, 22, 19, 30);

    test('leaves out readings this app wrote itself (Android sourceName and iOS sourceId)', () {
      final items = hsVitalsFromBody(
        healthPoints: [
          _hcPoint(HealthDataType.WEIGHT, 74.0, day1, sourceName: _kOwnApp),
          _hcPoint(
            HealthDataType.WEIGHT,
            74.5,
            day2,
            sourceId: _kOwnApp,
            sourceName: 'Other',
          ),
          _hcPoint(
            HealthDataType.WEIGHT,
            75.2,
            day2Eve,
            sourceName: 'com.withings.app',
          ),
        ],
        ownApp: _kOwnApp,
        isApple: false,
        now: kNow,
        profileWeightKg: 75.0,
      );
      expect(items, hasLength(1));
      expect(items.single.day, hsDay(day2Eve));
      expect(items.single.value, 75.2);

      // Empty ownApp: cannot filter own writes, so Health Connect points are skipped.
      final noOwn = hsVitalsFromBody(
        healthPoints: [
          _hcPoint(
            HealthDataType.WEIGHT,
            75.2,
            day2Eve,
            sourceName: 'com.withings.app',
          ),
        ],
        ownApp: '',
        isApple: false,
        now: kNow,
      );
      expect(noOwn, isEmpty);
    });

    test('household rule leaves out other person weight and its paired body fat, '
        'keeps passed-weight body fat and standalone body fat', () {
      final guestAt = DateTime(2026, 11, 21, 7, 0);
      final userAt = DateTime(2026, 11, 21, 7, 1);
      final soloFatAt = DateTime(2026, 11, 23, 10, 0);
      final items = hsVitalsFromBody(
        healthPoints: [
          // Guest (54 kg, 28% fat) on shared scale -> both rejected.
          _hcPoint(
            HealthDataType.WEIGHT,
            54.0,
            guestAt,
            sourceName: 'com.scale.shared',
          ),
          _hcPoint(
            HealthDataType.BODY_FAT_PERCENTAGE,
            28.0,
            guestAt.add(const Duration(seconds: 5)),
            sourceName: 'com.scale.shared',
          ),
          // User (75 kg, 16.4% fat) 1 min later -> both kept.
          _hcPoint(
            HealthDataType.WEIGHT,
            75.0,
            userAt,
            sourceName: 'com.scale.shared',
          ),
          _hcPoint(
            HealthDataType.BODY_FAT_PERCENTAGE,
            16.4,
            userAt,
            sourceName: 'com.scale.shared',
          ),
          // Guest alone on another day -> rejected (both weight and body fat).
          _hcPoint(
            HealthDataType.WEIGHT,
            53.5,
            day1,
            sourceName: 'com.scale.shared',
          ),
          _hcPoint(
            HealthDataType.BODY_FAT_PERCENTAGE,
            27.5,
            day1,
            sourceName: 'com.scale.shared',
          ),
          // Standalone body fat with no weight beside it -> kept.
          _hcPoint(
            HealthDataType.BODY_FAT_PERCENTAGE,
            16.1,
            soloFatAt,
            sourceName: 'com.dexa.app',
          ),
        ],
        ownApp: _kOwnApp,
        isApple: false,
        now: kNow,
        profileWeightKg: 75.0,
      );
      final byKey = {for (final i in items) '${i.day}|${i.metric}': i.value};
      expect(byKey, {
        '${hsDay(userAt)}|weight_kg': 75.0,
        '${hsDay(userAt)}|body_fat_pct': 16.4,
        '${hsDay(soloFatAt)}|body_fat_pct': 16.1,
      });
    });

    test(
      'weighingChain rejects guest weight even when profile weight is unknown',
      () {
        final d1 = DateTime(2026, 11, 18, 8, 0);
        final d2 = DateTime(2026, 11, 19, 8, 0);
        final d3 = DateTime(2026, 11, 20, 8, 0);
        final items = hsVitalsFromBody(
          healthPoints: [
            _hcPoint(HealthDataType.WEIGHT, 76.0, d1),
            _hcPoint(HealthDataType.WEIGHT, 55.0, d2),
            _hcPoint(HealthDataType.BODY_FAT_PERCENTAGE, 29.0, d2),
            _hcPoint(HealthDataType.WEIGHT, 76.4, d3),
          ],
          ownApp: _kOwnApp,
          isApple: false,
          now: kNow,
        );
        final byKey = {for (final i in items) '${i.day}|${i.metric}': i.value};
        expect(byKey, {
          '${hsDay(d1)}|weight_kg': 76.0,
          '${hsDay(d3)}|weight_kg': 76.4,
        });
      },
    );

    test('body fat units match platform: Health Connect percentage vs Apple fraction', () {
      // Android / Health Connect: 18.4 is 18.4%, 0.184 is below floor (2%) -> dropped.
      final androidOk = hsVitalsFromBody(
        healthPoints: [
          _hcPoint(HealthDataType.BODY_FAT_PERCENTAGE, 18.4, day1),
        ],
        ownApp: _kOwnApp,
        isApple: false,
        now: kNow,
      );
      expect(androidOk.single.value, 18.4);

      final androidFraction = hsVitalsFromBody(
        healthPoints: [
          _hcPoint(HealthDataType.BODY_FAT_PERCENTAGE, 0.184, day1),
        ],
        ownApp: _kOwnApp,
        isApple: false,
        now: kNow,
      );
      expect(androidFraction, isEmpty);

      // Apple / HealthKit: 0.184 is 18.4%, 0.01 is 1.0% (under floor) -> dropped.
      final appleOk = hsVitalsFromBody(
        healthPoints: [
          _hcPoint(HealthDataType.BODY_FAT_PERCENTAGE, 0.184, day1),
        ],
        ownApp: _kOwnApp,
        isApple: true,
        now: kNow,
      );
      expect(appleOk.single.value, 18.4);

      final appleLow = hsVitalsFromBody(
        healthPoints: [
          _hcPoint(HealthDataType.BODY_FAT_PERCENTAGE, 0.01, day1),
        ],
        ownApp: _kOwnApp,
        isApple: true,
        now: kNow,
      );
      expect(appleLow, isEmpty);
    });

    test(
      'includes paired scale weighings and picks newest reading per day',
      () async {
        final oldScale = DateTime(2026, 8, 10, 7, 30); // >30d ago, <=183d ago
        final collector = HsVitalsCollector(
          scaleWeighings: () async => [
            (kg: 76.2, atMs: oldScale.millisecondsSinceEpoch),
            (kg: 75.0, atMs: day2.millisecondsSinceEpoch),
          ],
          healthBody: _StaticHealthBody([
            _hcPoint(HealthDataType.WEIGHT, 75.4, day2Eve),
          ]),
          profileWeightKg: () async => 75.5,
          now: () => kNow,
        );
        final items = await collector.collect();
        final byDay = {
          for (final i in items)
            if (i.metric == 'weight_kg') i.day: i.value,
        };
        expect(byDay, {hsDay(oldScale): 76.2, hsDay(day2): 75.4});
      },
    );

    test('hsProfileWeightKg falls back to SharedPreferences before repo or profile loads', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final prevRepo = hsRepository;
      addTearDown(() => hsRepository = prevRepo);
      SharedPreferences.setMockInitialValues({
        'local_profile_json': jsonEncode({'weight_kg': 75.0}),
      });

      // Before AppState sets hsRepository: must still read local_profile_json.
      hsRepository = null;
      expect(await hsProfileWeightKg(), 75.0);

      // A household member's sole reading in the 30-day window is rejected.
      final collector = HsVitalsCollector(
        profileWeightKg: hsProfileWeightKg,
        healthBody: _StaticHealthBody([
          _hcPoint(
            HealthDataType.WEIGHT,
            54.0,
            day1,
            sourceName: 'com.scale.shared',
          ),
          _hcPoint(
            HealthDataType.BODY_FAT_PERCENTAGE,
            28.0,
            day1,
            sourceName: 'com.scale.shared',
          ),
        ]),
        now: () => kNow,
      );
      expect(await collector.collect(), isEmpty);

      // After hsRepository is set, before AppState._loadProfile() populates user.
      hsRepository = _FakeProfileRepo({'step_goal': 8000});
      expect(await hsProfileWeightKg(), 75.0);

      // Once AppState loads user, in-memory profile weight wins.
      hsRepository = _FakeProfileRepo({'weight_kg': 78.5});
      expect(await hsProfileWeightKg(), 78.5);
    });

    test(
      'collector fails closed on body vitals when profileWeightKg throws',
      () async {
        final collector = HsVitalsCollector(
          days: FakeDays([
            _vitalDayRow(hsDay(kNow, 1), readiness: 71, strain: 9.2),
          ]),
          profileWeightKg: () async => throw StateError('prefs unavailable'),
          scaleWeighings: () async => [
            (kg: 54.0, atMs: day1.millisecondsSinceEpoch),
          ],
          healthBody: _StaticHealthBody([
            _hcPoint(
              HealthDataType.WEIGHT,
              54.0,
              day1,
              sourceName: 'com.scale.shared',
            ),
            _hcPoint(
              HealthDataType.BODY_FAT_PERCENTAGE,
              28.0,
              day1,
              sourceName: 'com.scale.shared',
            ),
          ]),
          now: () => kNow,
        );
        final items = await collector.collect();
        expect(
          items.where(
            (i) => i.metric == 'weight_kg' || i.metric == 'body_fat_pct',
          ),
          isEmpty,
        );
        expect({for (final i in items) i.metric}, {'recovery', 'strain'});
      },
    );

    test('weights for the weigh-in card: nothing is not said to be none', () async {
      Future<List<({double kg, int atMs})>?> read(_FakeHealth h) =>
          HsPlatformHealthBodySource(
            health: h,
            isApple: false,
            packageName: () async => _kOwnApp,
          ).readWeights(kNow);
      const yes = {HealthDataType.WEIGHT: true};
      final denied = _FakeHealth(granted: {HealthDataType.WEIGHT: false});
      expect(await read(denied), isNull);
      expect(denied.readCalls + denied.authCalls, 0);
      expect(await read(_FakeHealth(granted: yes, throwOnRead: true)), isNull);

      final points = [
        _hcPoint(HealthDataType.WEIGHT, 75.0, day1),
        _hcPoint(HealthDataType.WEIGHT, 80.0, day1, sourceName: _kOwnApp),
      ];
      final h = _FakeHealth(granted: yes, points: points);
      final got = (await read(h))!;
      expect(got, [(kg: 75.0, atMs: day1.millisecondsSinceEpoch)]);
      expect(kNow.difference(h.lastWindow!.$1).inDays, 30);
      expect(h.authCalls, 0);
      // The plugin gives an empty list for a failed read as well.
      expect(await read(_FakeHealth(granted: yes)), isNull);
      final own = _FakeHealth(granted: yes, points: [points.last]);
      expect(await read(own), isEmpty);

      final all = _FakeHealth(
        granted: yes,
        points: points,
        historyAvailable: true,
        historyAuthorized: true,
      );
      await read(all);
      expect(kNow.difference(all.lastWindow!.$1).inDays, 3650);
    });

    test('reads Health Connect only when permission is already granted, never prompts', () async {
      final denied = _FakeHealth(
        granted: {
          HealthDataType.WEIGHT: false,
          HealthDataType.BODY_FAT_PERCENTAGE: false,
        },
        points: [_hcPoint(HealthDataType.WEIGHT, 75.0, day1)],
      );
      final src = HsPlatformHealthBodySource(
        health: denied,
        isApple: false,
        packageName: () async => _kOwnApp,
      );
      final res = await src.read(kNow);
      expect(res.points, isEmpty);
      expect(denied.readCalls, 0);
      expect(denied.authCalls, 0);

      // Granted weight only: reads 30-day window without prompting.
      final weightOnly = _FakeHealth(
        granted: {
          HealthDataType.WEIGHT: true,
          HealthDataType.BODY_FAT_PERCENTAGE: false,
        },
        points: [
          _hcPoint(HealthDataType.WEIGHT, 75.0, day1),
          _hcPoint(HealthDataType.BODY_FAT_PERCENTAGE, 18.0, day1),
        ],
      );
      final src2 = HsPlatformHealthBodySource(
        health: weightOnly,
        isApple: false,
        packageName: () async => _kOwnApp,
      );
      final res2 = await src2.read(kNow);
      expect(weightOnly.readCalls, 1);
      expect(weightOnly.authCalls, 0);
      expect(
        weightOnly.lastWindow!.$2.difference(weightOnly.lastWindow!.$1).inDays,
        30,
      );
      expect(res2.points.map((p) => p.type).toList(), [HealthDataType.WEIGHT]);

      // Requesting permission asks only for weight and body fat.
      final grantedPerm = await src.requestPermission();
      expect(grantedPerm, isTrue);
      expect(denied.authCalls, 1);
      expect(denied.lastRequested, [
        HealthDataType.WEIGHT,
        HealthDataType.BODY_FAT_PERCENTAGE,
      ]);
    });
  });

  group('settings screen', () {
    testWidgets('shows Send to my desk deck default OFF, toggles ON and OFF', (
      t,
    ) async {
      var askedPerm = 0;
      final hub = _Hub();
      final host = hostFor(
        hub,
        MemoryTokens('tok'),
        requestVitalsPermission: () async {
          askedPerm++;
          return true;
        },
        vitalsSource: () async => [
          HsVital(
            day: hsDay(kNow),
            metric: 'recovery',
            value: 70,
            computedAt: kNow,
          ),
        ],
      );
      await t.runAsync(host.load);

      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: HsServerScreen(host: host, open: (_) async {}),
        ),
      );

      final tile = find.widgetWithText(SwitchListTile, 'Send to my desk deck');
      expect(tile, findsOneWidget);
      expect(t.widget<SwitchListTile>(tile).value, isFalse);
      expect(
        find.textContaining(
          'Up to 6 months back (Health Connect weight and body fat from the last 30 days).',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Turning this off removes them from your server.'),
        findsOneWidget,
      );

      await t.tap(tile);
      await t.pumpAndSettle();
      expect(askedPerm, 1);
      expect(host.vitals.enabled, isTrue);
      expect(hub.posts, hasLength(1));

      await t.tap(tile);
      await t.pumpAndSettle();
      expect(host.vitals.enabled, isFalse);
      expect(hub.deletes, hasLength(1));
    });
  });

  group('Health Connect history (>30 days)', () {
    final day10 = kNow.subtract(const Duration(days: 10));
    final day90 = kNow.subtract(const Duration(days: 90));
    final day90Eve = DateTime(day90.year, day90.month, day90.day, 19, 30);
    final day90Morn = DateTime(day90.year, day90.month, day90.day, 7, 30);
    final day95 = kNow.subtract(const Duration(days: 95));
    final day180 = kNow.subtract(const Duration(days: 180));
    final day184 = kNow.subtract(const Duration(days: 184));

    test('Android manifest declares READ_HEALTH_DATA_HISTORY', () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(
        manifest,
        contains('android.permission.health.READ_HEALTH_DATA_HISTORY'),
      );
    });

    test(
      'HsPlatformHealthBodySource reads 183 days only when history is available and authorized',
      () async {
        // Authorized on Android -> 183-day window, no prompts.
        final authHealth = _FakeHealth(
          granted: {
            HealthDataType.WEIGHT: true,
            HealthDataType.BODY_FAT_PERCENTAGE: true,
          },
          historyAvailable: true,
          historyAuthorized: true,
          points: [
            _hcPoint(HealthDataType.WEIGHT, 75.5, day90),
            _hcPoint(HealthDataType.BODY_FAT_PERCENTAGE, 17.2, day90),
          ],
        );
        final authSrc = HsPlatformHealthBodySource(
          health: authHealth,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(await authSrc.historyStatus(), HsHealthHistoryStatus.allowed);
        final authRead = await authSrc.read(kNow);
        expect(authRead.windowDays, kHsVitalsMaxDays);
        expect(
          authHealth.lastWindow!.$2.difference(authHealth.lastWindow!.$1).inDays,
          183,
        );
        expect(authHealth.authCalls, 0);
        expect(authHealth.historyRequestCalls, 0);

        // Available but not authorized -> stays at 30 days, status is notAllowed.
        final notAuthHealth = _FakeHealth(
          granted: {HealthDataType.WEIGHT: true},
          historyAvailable: true,
          historyAuthorized: false,
        );
        final notAuthSrc = HsPlatformHealthBodySource(
          health: notAuthHealth,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(
          await notAuthSrc.historyStatus(),
          HsHealthHistoryStatus.notAllowed,
        );
        final notAuthRead = await notAuthSrc.read(kNow);
        expect(notAuthRead.windowDays, 30);
        expect(
          notAuthHealth.lastWindow!.$2
              .difference(notAuthHealth.lastWindow!.$1)
              .inDays,
          30,
        );
        expect(notAuthHealth.historyRequestCalls, 0);

        // Old phone (not available) -> stays at 30 days, never checks authorized.
        final oldPhoneHealth = _FakeHealth(
          granted: {HealthDataType.WEIGHT: true},
          historyAvailable: false,
          historyAuthorized: true,
        );
        final oldPhoneSrc = HsPlatformHealthBodySource(
          health: oldPhoneHealth,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(
          await oldPhoneSrc.historyStatus(),
          HsHealthHistoryStatus.unavailable,
        );
        final oldRead = await oldPhoneSrc.read(kNow);
        expect(oldRead.windowDays, 30);
        expect(oldPhoneHealth.historyAuthorizedCalls, 0);

        // Plugin error on availability or authorization check -> fails closed to 30 days.
        final errAvail = _FakeHealth(
          granted: {HealthDataType.WEIGHT: true},
          throwOnHistoryAvailable: true,
        );
        final errAvailSrc = HsPlatformHealthBodySource(
          health: errAvail,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(
          await errAvailSrc.historyStatus(),
          HsHealthHistoryStatus.unavailable,
        );
        expect((await errAvailSrc.read(kNow)).windowDays, 30);

        final errAuth = _FakeHealth(
          granted: {HealthDataType.WEIGHT: true},
          historyAvailable: true,
          throwOnHistoryAuthorized: true,
        );
        final errAuthSrc = HsPlatformHealthBodySource(
          health: errAuth,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(
          await errAuthSrc.historyStatus(),
          HsHealthHistoryStatus.unavailable,
        );
        expect((await errAuthSrc.read(kNow)).windowDays, 30);
      },
    );

    test('iOS never queries or prompts for Health Connect history and stays at 30 days', () async {
      final iosHealth = _FakeHealth(
        granted: {HealthDataType.WEIGHT: null},
        historyAvailable: true,
        historyAuthorized: true,
        grantHistoryOnRequest: true,
        points: [_hcPoint(HealthDataType.WEIGHT, 75.0, day10)],
      );
      final iosSrc = HsPlatformHealthBodySource(
        health: iosHealth,
        isApple: true,
        packageName: () async => _kOwnApp,
      );
      expect(await iosSrc.historyStatus(), HsHealthHistoryStatus.unavailable);
      expect(await iosSrc.requestHistoryPermission(), isFalse);
      final res = await iosSrc.read(kNow);
      expect(res.windowDays, 30);
      expect(
        iosHealth.lastWindow!.$2.difference(iosHealth.lastWindow!.$1).inDays,
        30,
      );
      expect(iosHealth.healthConnectAvailableCalls, 0);
      expect(iosHealth.historyAvailableCalls, 0);
      expect(iosHealth.historyAuthorizedCalls, 0);
      expect(iosHealth.historyRequestCalls, 0);
    });

    test(
      'unavailable Health Connect never calls history methods and keeps 30-day reads',
      () async {
        final unavailable = _FakeHealth(
          granted: {HealthDataType.WEIGHT: true},
          healthConnectAvailable: false,
          historyAvailable: true,
          historyAuthorized: true,
          grantHistoryOnRequest: true,
          points: [_hcPoint(HealthDataType.WEIGHT, 75.2, day10)],
        );
        final src = HsPlatformHealthBodySource(
          health: unavailable,
          isApple: false,
          packageName: () async => _kOwnApp,
        );

        expect(await src.historyStatus(), HsHealthHistoryStatus.unavailable);
        expect(await src.requestHistoryPermission(), isFalse);
        final res = await src.read(kNow);
        expect(res.windowDays, 30);
        expect(
          unavailable.lastWindow!.$2.difference(unavailable.lastWindow!.$1).inDays,
          30,
        );
        expect(unavailable.healthConnectAvailableCalls, 3);
        expect(unavailable.historyAvailableCalls, 0);
        expect(unavailable.historyAuthorizedCalls, 0);
        expect(unavailable.historyRequestCalls, 0);

        // Plugin error on availability check also fails closed without touching history APIs.
        final errAvail = _FakeHealth(
          granted: {HealthDataType.WEIGHT: true},
          throwOnHealthConnectAvailable: true,
          historyAvailable: true,
          historyAuthorized: true,
        );
        final errSrc = HsPlatformHealthBodySource(
          health: errAvail,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(await errSrc.historyStatus(), HsHealthHistoryStatus.unavailable);
        expect(await errSrc.requestHistoryPermission(), isFalse);
        expect((await errSrc.read(kNow)).windowDays, 30);
        expect(errAvail.historyAvailableCalls, 0);
        expect(errAvail.historyAuthorizedCalls, 0);
        expect(errAvail.historyRequestCalls, 0);
      },
    );

    test(
      'requestHistoryPermission respects availability, existing grant, refusal and errors',
      () async {
        // Old phone: never prompts.
        final oldPhone = _FakeHealth(historyAvailable: false);
        final oldSrc = HsPlatformHealthBodySource(
          health: oldPhone,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(await oldSrc.requestHistoryPermission(), isFalse);
        expect(oldPhone.historyRequestCalls, 0);

        // Already authorized: returns true without prompting.
        final already = _FakeHealth(
          historyAvailable: true,
          historyAuthorized: true,
        );
        final alreadySrc = HsPlatformHealthBodySource(
          health: already,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(await alreadySrc.requestHistoryPermission(), isTrue);
        expect(already.historyRequestCalls, 0);

        // Refused: prompts once, returns false.
        final refused = _FakeHealth(
          historyAvailable: true,
          historyAuthorized: false,
          grantHistoryOnRequest: false,
        );
        final refusedSrc = HsPlatformHealthBodySource(
          health: refused,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(await refusedSrc.requestHistoryPermission(), isFalse);
        expect(refused.historyRequestCalls, 1);

        // Granted: prompts once, returns true, status becomes allowed.
        final granted = _FakeHealth(
          historyAvailable: true,
          historyAuthorized: false,
          grantHistoryOnRequest: true,
        );
        final grantedSrc = HsPlatformHealthBodySource(
          health: granted,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(await grantedSrc.requestHistoryPermission(), isTrue);
        expect(granted.historyRequestCalls, 1);
        expect(await grantedSrc.historyStatus(), HsHealthHistoryStatus.allowed);

        // Throws: returns false, never throws.
        final err = _FakeHealth(
          historyAvailable: true,
          throwOnHistoryRequest: true,
        );
        final errSrc = HsPlatformHealthBodySource(
          health: err,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(await errSrc.requestHistoryPermission(), isFalse);

        // Partial body permission (weight granted, body fat denied) still returns true.
        final partialBody = _FakeHealth(
          granted: {
            HealthDataType.WEIGHT: true,
            HealthDataType.BODY_FAT_PERCENTAGE: false,
          },
          grantBodyOnRequest: false,
        );
        final partialSrc = HsPlatformHealthBodySource(
          health: partialBody,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(await partialSrc.requestPermission(), isTrue);

        // Full body refusal returns false.
        final noBody = _FakeHealth(
          granted: {
            HealthDataType.WEIGHT: false,
            HealthDataType.BODY_FAT_PERCENTAGE: false,
          },
          grantBodyOnRequest: false,
        );
        final noBodySrc = HsPlatformHealthBodySource(
          health: noBody,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        expect(await noBodySrc.requestPermission(), isFalse);
      },
    );

    test(
      'hsVitalsFromBody cuts at 30 days by default and keeps 183 days with all filters when allowed',
      () {
        final points = [
          // >183 days ago: always dropped even with 183-day window.
          _hcPoint(HealthDataType.WEIGHT, 76.0, day184),
          // 180 days ago: kept only when healthDays is 183.
          _hcPoint(HealthDataType.WEIGHT, 76.2, day180),
          // 90 days ago: own-app write must still be excluded.
          _hcPoint(
            HealthDataType.WEIGHT,
            75.8,
            day90Morn,
            sourceName: _kOwnApp,
          ),
          // 90 days ago: household member weight + paired body fat excluded.
          _hcPoint(
            HealthDataType.WEIGHT,
            54.0,
            day90Morn.add(const Duration(minutes: 10)),
            sourceName: 'com.scale.shared',
          ),
          _hcPoint(
            HealthDataType.BODY_FAT_PERCENTAGE,
            28.5,
            day90Morn.add(const Duration(minutes: 10, seconds: 15)),
            sourceName: 'com.scale.shared',
          ),
          // 90 days ago: two readings of user on same day -> newest wins.
          _hcPoint(
            HealthDataType.WEIGHT,
            75.1,
            day90Morn.add(const Duration(minutes: 20)),
            sourceName: 'com.scale.shared',
          ),
          _hcPoint(
            HealthDataType.WEIGHT,
            75.6,
            day90Eve,
            sourceName: 'com.scale.shared',
          ),
          _hcPoint(
            HealthDataType.BODY_FAT_PERCENTAGE,
            17.4,
            day90Eve,
            sourceName: 'com.scale.shared',
          ),
          // 95 days ago: standalone body fat kept when 183-day window is open.
          _hcPoint(
            HealthDataType.BODY_FAT_PERCENTAGE,
            17.8,
            day95,
            sourceName: 'com.dexa.app',
          ),
          // 10 days ago: always inside 30-day window.
          _hcPoint(HealthDataType.WEIGHT, 74.9, day10),
        ];

        // Default 30-day window drops all 90..180 day points.
        final shortItems = hsVitalsFromBody(
          healthPoints: points,
          ownApp: _kOwnApp,
          isApple: false,
          now: kNow,
          profileWeightKg: 75.5,
        );
        expect(
          {for (final i in shortItems) '${i.day}|${i.metric}': i.value},
          {'${hsDay(day10)}|weight_kg': 74.9},
        );

        // 183-day window keeps valid 90..180 day points and still applies every filter.
        final longItems = hsVitalsFromBody(
          healthPoints: points,
          ownApp: _kOwnApp,
          isApple: false,
          now: kNow,
          profileWeightKg: 75.5,
          healthDays: kHsVitalsMaxDays,
        );
        expect({for (final i in longItems) '${i.day}|${i.metric}': i.value}, {
          '${hsDay(day180)}|weight_kg': 76.2,
          '${hsDay(day95)}|body_fat_pct': 17.8,
          '${hsDay(day90Eve)}|weight_kg': 75.6,
          '${hsDay(day90Eve)}|body_fat_pct': 17.4,
          '${hsDay(day10)}|weight_kg': 74.9,
        });
      },
    );

    test(
      'setSendVitals asks weight/body fat then history, and refusal or old phone keeps 30 days',
      () async {
        final order = <String>[];
        final health = _FakeHealth(
          granted: {
            HealthDataType.WEIGHT: true,
            HealthDataType.BODY_FAT_PERCENTAGE: true,
          },
          historyAvailable: true,
          historyAuthorized: false,
          onHistoryRequest: () async {
            order.add('history');
            return true;
          },
          points: [
            _hcPoint(HealthDataType.WEIGHT, 76.1, day90),
            _hcPoint(HealthDataType.WEIGHT, 74.8, day10),
          ],
        );
        final bodySrc = HsPlatformHealthBodySource(
          health: health,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        final collector = HsVitalsCollector(
          healthBody: bodySrc,
          profileWeightKg: () async => 75.0,
          now: () => kNow,
        );
        final hub = _Hub();
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          vitalsSource: collector.collect,
          requestVitalsPermission: () async {
            order.add('body');
            return bodySrc.requestPermission();
          },
          vitalsHistoryStatus: bodySrc.historyStatus,
          requestVitalsHistory: bodySrc.requestHistoryPermission,
        );
        await host.load();
        expect(host.vitalsHistory, HsHealthHistoryStatus.notAllowed);

        await host.setSendVitals(true);
        expect(order, ['body', 'history']);
        expect(host.vitals.enabled, isTrue);
        expect(host.vitalsHistory, HsHealthHistoryStatus.allowed);
        expect(
          {for (final x in hub.allItems) '${x['day']}|${x['metric']}': x['value']},
          {
            '${hsDay(day90)}|weight_kg': 76.1,
            '${hsDay(day10)}|weight_kg': 74.8,
          },
        );

        // History refusal: switch still enables and sends the 30-day window.
        final refusedHealth = _FakeHealth(
          granted: {HealthDataType.WEIGHT: true},
          historyAvailable: true,
          historyAuthorized: false,
          grantHistoryOnRequest: false,
          points: [
            _hcPoint(HealthDataType.WEIGHT, 76.1, day90),
            _hcPoint(HealthDataType.WEIGHT, 74.8, day10),
          ],
        );
        final refusedSrc = HsPlatformHealthBodySource(
          health: refusedHealth,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        final refusedCollector = HsVitalsCollector(
          healthBody: refusedSrc,
          profileWeightKg: () async => 75.0,
          now: () => kNow,
        );
        final hub2 = _Hub();
        final host2 = hostFor(
          hub2,
          MemoryTokens('tok'),
          vitalsSource: refusedCollector.collect,
          requestVitalsPermission: refusedSrc.requestPermission,
          vitalsHistoryStatus: refusedSrc.historyStatus,
          requestVitalsHistory: refusedSrc.requestHistoryPermission,
        );
        await host2.load();
        await host2.setSendVitals(true);
        expect(refusedHealth.historyRequestCalls, 1);
        expect(host2.vitals.enabled, isTrue);
        expect(host2.vitalsHistory, HsHealthHistoryStatus.notAllowed);
        expect(host2.canAllowVitalsHistory, isTrue);
        expect(
          {for (final x in hub2.allItems) '${x['day']}|${x['metric']}': x['value']},
          {'${hsDay(day10)}|weight_kg': 74.8},
        );

        // Refusing weight/body fat skips the history prompt, still turns switch on.
        var historyAsked = 0;
        final hub3 = _Hub();
        final host3 = hostFor(
          hub3,
          MemoryTokens('tok'),
          requestVitalsPermission: () async => false,
          vitalsHistoryStatus: () async => HsHealthHistoryStatus.notAllowed,
          requestVitalsHistory: () async {
            historyAsked++;
            return true;
          },
          vitalsSource: () async => [
            HsVital(
              day: hsDay(kNow),
              metric: 'recovery',
              value: 69,
              computedAt: kNow,
            ),
          ],
        );
        await host3.load();
        await host3.setSendVitals(true);
        expect(historyAsked, 0);
        expect(host3.vitals.enabled, isTrue);
        expect(hub3.allItems.single['metric'], 'recovery');
      },
    );

    testWidgets(
      'server screen shows button only when switch is ON, phone supports history, and not allowed; '
      'after yes it reads again, sends older data, hides button and updates text',
      (t) async {
        final health = _FakeHealth(
          granted: {
            HealthDataType.WEIGHT: true,
            HealthDataType.BODY_FAT_PERCENTAGE: true,
          },
          historyAvailable: true,
          historyAuthorized: false,
          grantHistoryOnRequest: false,
          points: [
            _hcPoint(HealthDataType.WEIGHT, 76.3, day90),
            _hcPoint(HealthDataType.BODY_FAT_PERCENTAGE, 17.5, day90),
            _hcPoint(HealthDataType.WEIGHT, 74.9, day10),
          ],
        );
        final bodySrc = HsPlatformHealthBodySource(
          health: health,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        final collector = HsVitalsCollector(
          healthBody: bodySrc,
          profileWeightKg: () async => 75.5,
          now: () => kNow,
        );
        final hub = _Hub();
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          vitalsSource: collector.collect,
          requestVitalsPermission: bodySrc.requestPermission,
          vitalsHistoryStatus: bodySrc.historyStatus,
          requestVitalsHistory: bodySrc.requestHistoryPermission,
        );
        await t.runAsync(host.load);

        await t.pumpWidget(
          MaterialApp(
            theme: buildTheme(Brightness.light),
            home: HsServerScreen(host: host, open: (_) async {}),
          ),
        );
        await t.pumpAndSettle();

        const buttonLabel = 'Allow older weight and body fat';
        // Switch OFF: button is hidden; text mentions 30 days.
        expect(find.text(buttonLabel), findsNothing);
        expect(
          find.textContaining(
            'Up to 6 months back (Health Connect weight and body fat from the last 30 days).',
          ),
          findsOneWidget,
        );

        // Turn switch ON while history is refused: 30-day data sent, button appears.
        await t.tap(find.widgetWithText(SwitchListTile, 'Send to my desk deck'));
        await t.pumpAndSettle();
        expect(host.vitals.enabled, isTrue);
        expect(find.text(buttonLabel), findsOneWidget);
        expect(
          find.textContaining('from the last 30 days'),
          findsOneWidget,
        );
        expect(hub.posts, hasLength(1));
        expect(
          {for (final x in hub.allItems) '${x['day']}|${x['metric']}': x['value']},
          {'${hsDay(day10)}|weight_kg': 74.9},
        );

        // Tap button and refuse: button stays visible, text unchanged, no extra POST.
        await t.tap(find.text(buttonLabel));
        await t.pumpAndSettle();
        expect(find.text(buttonLabel), findsOneWidget);
        expect(hub.posts, hasLength(1));

        // Tap button and allow: reads again, sends older weight & body fat, hides button, updates text.
        health.grantHistoryOnRequest = true;
        await t.tap(find.text(buttonLabel));
        await t.pumpAndSettle();
        expect(find.text(buttonLabel), findsNothing);
        expect(find.textContaining('30 days'), findsNothing);
        expect(find.textContaining('Up to 6 months back.'), findsOneWidget);
        expect(hub.posts, hasLength(2));
        expect(
          {
            for (final x in hub.batches.last)
              '${x['day']}|${x['metric']}': x['value'],
          },
          {
            '${hsDay(day90)}|weight_kg': 76.3,
            '${hsDay(day90)}|body_fat_pct': 17.5,
          },
        );
      },
    );

    testWidgets(
      'old phone or iOS never shows the history button even when switch is ON',
      (t) async {
        final hub = _Hub();
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          vitalsHistoryStatus: () async => HsHealthHistoryStatus.unavailable,
          requestVitalsHistory: () async => false,
        );
        await t.runAsync(host.load);
        await t.runAsync(() => host.setSendVitals(true));

        await t.pumpWidget(
          MaterialApp(
            theme: buildTheme(Brightness.light),
            home: HsServerScreen(host: host, open: (_) async {}),
          ),
        );
        await t.pumpAndSettle();

        expect(host.vitals.enabled, isTrue);
        expect(find.text('Allow older weight and body fat'), findsNothing);
        expect(
          find.textContaining('from the last 30 days'),
          findsOneWidget,
        );
      },
    );

    test('allowVitalsHistory resets askingVitalsHistory on failure and guards double-tap', () async {
      final entered = Completer<void>();
      final release = Completer<bool>();
      var calls = 0;
      final hub = _Hub();
      final host = hostFor(
        hub,
        MemoryTokens('tok'),
        vitalsHistoryStatus: () async => HsHealthHistoryStatus.notAllowed,
        requestVitalsHistory: () {
          calls++;
          if (calls == 1) {
            entered.complete();
            return release.future;
          }
          return Future<bool>.error(StateError('dialog failed'));
        },
      );
      await host.load();
      await host.vitals.setEnabled(true);

      final first = host.allowVitalsHistory();
      await entered.future;
      expect(host.askingVitalsHistory, isTrue);
      // Second tap while prompt is open is ignored.
      await host.allowVitalsHistory();
      expect(calls, 1);

      release.complete(false);
      await first;
      expect(host.askingVitalsHistory, isFalse);

      // An exception clears askingVitalsHistory in finally so the user can retry.
      await host.allowVitalsHistory();
      expect(calls, 2);
      expect(host.askingVitalsHistory, isFalse);
    });

    testWidgets(
      'refusing weight/body-fat permission hides history button, keeps subtitle '
      'off 6 months, and blocks allowVitalsHistory even when phone supports history',
      (t) async {
        final health = _FakeHealth(
          granted: {
            HealthDataType.WEIGHT: false,
            HealthDataType.BODY_FAT_PERCENTAGE: false,
          },
          grantBodyOnRequest: false,
          historyAvailable: true,
          historyAuthorized: false,
          grantHistoryOnRequest: true,
        );
        final bodySrc = HsPlatformHealthBodySource(
          health: health,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        final hub = _Hub();
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          requestVitalsPermission: bodySrc.requestPermission,
          vitalsBodyPermissionStatus: bodySrc.hasBodyPermission,
          vitalsHistoryStatus: bodySrc.historyStatus,
          requestVitalsHistory: bodySrc.requestHistoryPermission,
        );
        await t.runAsync(host.load);

        await t.pumpWidget(
          MaterialApp(
            theme: buildTheme(Brightness.light),
            home: HsServerScreen(host: host, open: (_) async {}),
          ),
        );
        await t.pumpAndSettle();

        await t.tap(find.widgetWithText(SwitchListTile, 'Send to my desk deck'));
        await t.pumpAndSettle();

        expect(host.vitals.enabled, isTrue);
        expect(host.vitalsBodyAllowed, isFalse);
        expect(host.canAllowVitalsHistory, isFalse);
        expect(host.vitalsHistoryActive, isFalse);
        expect(find.text('Allow older weight and body fat'), findsNothing);
        expect(
          find.textContaining('from the last 30 days'),
          findsOneWidget,
        );
        // Direct call to allowVitalsHistory must not prompt while body read is denied.
        await t.runAsync(host.allowVitalsHistory);
        expect(health.historyRequestCalls, 0);
      },
    );

    testWidgets(
      'revoking weight/body-fat permission hides 6-month subtitle and button '
      'even when history permission remains authorized',
      (t) async {
        final granted = <HealthDataType, bool?>{
          HealthDataType.WEIGHT: true,
          HealthDataType.BODY_FAT_PERCENTAGE: true,
        };
        final health = _FakeHealth(
          granted: granted,
          grantBodyOnRequest: true,
          historyAvailable: true,
          historyAuthorized: true,
        );
        final bodySrc = HsPlatformHealthBodySource(
          health: health,
          isApple: false,
          packageName: () async => _kOwnApp,
        );
        final hub = _Hub();
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          requestVitalsPermission: bodySrc.requestPermission,
          vitalsBodyPermissionStatus: bodySrc.hasBodyPermission,
          vitalsHistoryStatus: bodySrc.historyStatus,
          requestVitalsHistory: bodySrc.requestHistoryPermission,
        );
        await t.runAsync(host.load);
        await t.runAsync(() => host.setSendVitals(true));

        await t.pumpWidget(
          MaterialApp(
            theme: buildTheme(Brightness.light),
            home: HsServerScreen(host: host, open: (_) async {}),
          ),
        );
        await t.pumpAndSettle();

        expect(host.vitalsHistoryActive, isTrue);
        expect(find.textContaining('30 days'), findsNothing);
        expect(find.textContaining('Up to 6 months back.'), findsOneWidget);

        // User revokes weight/body-fat permission in Health Connect settings.
        granted[HealthDataType.WEIGHT] = false;
        granted[HealthDataType.BODY_FAT_PERCENTAGE] = false;
        await t.runAsync(host.refreshVitalsHistory);
        await t.pumpAndSettle();

        expect(host.vitalsBodyAllowed, isFalse);
        expect(host.vitalsHistoryActive, isFalse);
        expect(host.canAllowVitalsHistory, isFalse);
        expect(find.text('Allow older weight and body fat'), findsNothing);
        expect(
          find.textContaining('from the last 30 days'),
          findsOneWidget,
        );
      },
    );

    test(
      'setSendVitals and allowVitalsHistory share one in-flight permission guard',
      () async {
        final bodyEntered = Completer<void>();
        final bodyRelease = Completer<bool>();
        final historyEntered1 = Completer<void>();
        final historyRelease1 = Completer<bool>();
        final historyEntered2 = Completer<void>();
        final historyRelease2 = Completer<bool>();
        var bodyCalls = 0;
        var historyCalls = 0;
        var status = HsHealthHistoryStatus.notAllowed;
        var throwBody = false;

        final hub = _Hub();
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          requestVitalsPermission: () {
            bodyCalls++;
            if (throwBody) {
              return Future<bool>.error(StateError('body dialog failed'));
            }
            if (bodyCalls == 1) {
              bodyEntered.complete();
              return bodyRelease.future;
            }
            return Future<bool>.value(true);
          },
          vitalsBodyPermissionStatus: () async => true,
          vitalsHistoryStatus: () async => status,
          requestVitalsHistory: () async {
            historyCalls++;
            if (historyCalls == 1) {
              historyEntered1.complete();
              return historyRelease1.future;
            }
            historyEntered2.complete();
            final ok = await historyRelease2.future;
            if (ok) status = HsHealthHistoryStatus.allowed;
            return ok;
          },
        );
        await host.load();

        // While the first permission sheet is open, overlapping calls are ignored.
        final onFuture = host.setSendVitals(true);
        await bodyEntered.future;
        expect(host.askingVitalsPermission, isTrue);
        await host.setSendVitals(true);
        await host.setSendVitals(false);
        expect(bodyCalls, 1);
        expect(historyCalls, 0);

        // Between body sheet closing and history sheet closing, guard stays held.
        bodyRelease.complete(true);
        await historyEntered1.future;
        expect(host.askingVitalsPermission, isTrue);
        expect(host.vitals.enabled, isFalse);
        await host.setSendVitals(true);
        await host.setSendVitals(false);
        expect(bodyCalls, 1);
        expect(historyCalls, 1);

        // Refusing history finishes turning on and releases the guard.
        historyRelease1.complete(false);
        await onFuture;
        expect(host.askingVitalsPermission, isFalse);
        expect(host.vitals.enabled, isTrue);
        expect(host.canAllowVitalsHistory, isTrue);

        // While allowVitalsHistory is awaiting its prompt, setSendVitals is blocked.
        final allowFuture = host.allowVitalsHistory();
        await historyEntered2.future;
        expect(host.askingVitalsPermission, isTrue);
        await host.setSendVitals(false);
        await host.setSendVitals(true);
        expect(host.vitals.enabled, isTrue);
        expect(bodyCalls, 1);
        expect(historyCalls, 2);

        historyRelease2.complete(true);
        await allowFuture;
        expect(host.askingVitalsPermission, isFalse);
        expect(host.vitalsHistory, HsHealthHistoryStatus.allowed);

        // Failure in setSendVitals still clears the guard in finally.
        await host.setSendVitals(false);
        throwBody = true;
        await host.setSendVitals(true);
        expect(host.askingVitalsPermission, isFalse);
        expect(host.vitals.enabled, isTrue);
      },
    );

    test('a slow upload after allowing history does not keep the switch blocked', () async {
      final uploading = Completer<void>();
      final release = Completer<int>();
      var slow = false;
      var status = HsHealthHistoryStatus.notAllowed;
      final host = hostFor(
        _Hub(),
        MemoryTokens('tok'),
        requestVitalsPermission: () async => true,
        vitalsBodyPermissionStatus: () async => true,
        vitalsHistoryStatus: () async => status,
        requestVitalsHistory: () async {
          if (slow) status = HsHealthHistoryStatus.allowed;
          return slow;
        },
        heldDays: () {
          if (!slow) return Future<int>.value(0);
          if (!uploading.isCompleted) uploading.complete();
          return release.future;
        },
      );
      await host.load();
      await host.setSendVitals(true);
      expect(host.canAllowVitalsHistory, isTrue);

      slow = true;
      final allow = host.allowVitalsHistory();
      await uploading.future;
      expect(host.askingVitalsPermission, isFalse);

      release.complete(0);
      await allow;
    });

    testWidgets(
      'server screen disables desk-deck switch and history button while a permission prompt is open',
      (t) async {
        final bodyRelease = Completer<bool>();
        final historyRelease1 = Completer<bool>();
        final historyRelease2 = Completer<bool>();
        var bodyCalls = 0;
        var historyCalls = 0;
        var status = HsHealthHistoryStatus.notAllowed;

        final hub = _Hub();
        final host = hostFor(
          hub,
          MemoryTokens('tok'),
          requestVitalsPermission: () {
            bodyCalls++;
            return bodyRelease.future;
          },
          vitalsBodyPermissionStatus: () async => true,
          vitalsHistoryStatus: () async => status,
          requestVitalsHistory: () async {
            historyCalls++;
            if (historyCalls == 1) return historyRelease1.future;
            final ok = await historyRelease2.future;
            if (ok) status = HsHealthHistoryStatus.allowed;
            return ok;
          },
        );
        await t.runAsync(host.load);

        await t.pumpWidget(
          MaterialApp(
            theme: buildTheme(Brightness.light),
            home: HsServerScreen(host: host, open: (_) async {}),
          ),
        );
        await t.pumpAndSettle();

        final tile = find.widgetWithText(SwitchListTile, 'Send to my desk deck');
        final button = find.widgetWithText(
          TextButton,
          'Allow older weight and body fat',
        );
        expect(t.widget<SwitchListTile>(tile).onChanged, isNotNull);

        // Tap switch: disabled while weight/body-fat prompt is open.
        await t.tap(tile);
        await t.pump();
        expect(bodyCalls, 1);
        expect(t.widget<SwitchListTile>(tile).onChanged, isNull);
        await t.tap(tile);
        await t.pump();
        expect(bodyCalls, 1);

        // First prompt resolves, second (history) prompt opens: still disabled.
        bodyRelease.complete(true);
        await t.pump();
        expect(historyCalls, 1);
        expect(host.vitals.enabled, isFalse);
        expect(t.widget<SwitchListTile>(tile).onChanged, isNull);
        await t.tap(tile);
        await t.pump();
        expect(bodyCalls, 1);
        expect(historyCalls, 1);

        // History prompt refused: switch re-enables ON, history button appears enabled.
        historyRelease1.complete(false);
        await t.pumpAndSettle();
        expect(host.vitals.enabled, isTrue);
        expect(t.widget<SwitchListTile>(tile).onChanged, isNotNull);
        expect(button, findsOneWidget);
        expect(t.widget<TextButton>(button).onPressed, isNotNull);

        // Tap history button: BOTH switch and button are disabled while prompt is open.
        await t.tap(button);
        await t.pump();
        expect(historyCalls, 2);
        expect(t.widget<SwitchListTile>(tile).onChanged, isNull);
        expect(t.widget<TextButton>(button).onPressed, isNull);
        await t.tap(tile);
        await t.tap(button);
        await t.pump();
        expect(bodyCalls, 1);
        expect(historyCalls, 2);
        expect(host.vitals.enabled, isTrue);

        // Allow history: controls recover, button hides, subtitle updates.
        historyRelease2.complete(true);
        await t.pumpAndSettle();
        expect(t.widget<SwitchListTile>(tile).onChanged, isNotNull);
        expect(button, findsNothing);
        expect(find.textContaining('Up to 6 months back.'), findsOneWidget);
      },
    );
  });

  group('a weigh-in between two sends', () {
    HsVital kg(double v, [int minute = 0]) => HsVital(
      day: hsDay(kNow),
      metric: 'weight_kg',
      value: v,
      computedAt: kNow.toUtc().subtract(Duration(minutes: 30 - minute)),
    );

    var reads = 0;
    Future<void> Function()? slow;
    setUp(() {
      reads = 0;
      slow = null;
    });

    Future<(HsOverlayHost, _Hub, List<HsVital>)> rig({
      bool on = true,
      HsVitalsSource? all,
    }) async {
      final hub = _Hub();
      final body = <HsVital>[];
      var clock = kNow;
      final host = hostFor(
        hub,
        MemoryTokens('tok'),
        saveTiles: (_) async {},
        now: () => clock,
        vitalsSource: all ?? () async => fail('the band days must not be read'),
        bodySource: () async {
          reads++;
          final now = [...body];
          await slow?.call();
          return now;
        },
      );
      await host.load();
      if (on) await host.vitals.setEnabled(true);
      // The start asked for the widget, which may ask once in 2 minutes: later
      // it is free again, so a call that must not come would show.
      clock = kNow.add(const Duration(minutes: 10));
      hub.posts.clear();
      hub.sent.clear();
      return (host, hub, body);
    }

    int widgetCalls(_Hub hub) =>
        hub.sent.where((r) => r.path.endsWith('overlay/tiles')).length;

    test('goes once, by itself, and a second one the same day replaces it', () async {
      final (host, hub, body) = await rig();
      await host.sendWeighIn();
      expect(hub.posts, isEmpty);
      body.add(kg(75.5));
      await host.sendWeighIn();
      await host.sendWeighIn();
      expect([for (final x in hub.allItems) (x['metric'], x['value'])], [
        ('weight_kg', 75.5),
      ]);
      body[0] = kg(75.1, 10);
      await host.sendWeighIn();
      expect(hub.allItems.last['value'], 75.1);
      expect(hub.posts, hasLength(2));
    });

    test('never counts as the daily send of everything', () async {
      final (host, _, body) = await rig();
      body.add(kg(75.5));
      await host.sendWeighIn();
      expect(host.vitals.fullSentAt, isNull);
    });

    test('offline: the next check sends it', () async {
      final (host, hub, body) = await rig();
      body.add(kg(75.5));
      hub.down = true;
      await host.sendWeighIn();
      expect(hub.posts, isEmpty);
      hub.down = false;
      await host.sendWeighIn();
      expect(hub.allItems.single['value'], 75.5);
    });

    test('switch off, a delete waiting or the server being cleared: nothing is '
        'read or sent', () async {
      var (host, hub, body) = await rig(on: false);
      body.add(kg(75.5));
      await host.sendWeighIn();
      expect((reads, hub.posts.length, host.vitals.length), (0, 0, 0));

      (host, hub, body) = await rig();
      body.add(kg(75.5));
      hub.deleteStatus = 503;
      await host.vitals.setEnabled(false);
      expect(host.vitals.pendingDelete, isTrue);
      await host.sendWeighIn();
      expect((reads, hub.posts.length), (0, 0));

      (host, hub, body) = await rig();
      body.add(kg(75.5));
      await host.vitals.stop();
      await host.sendWeighIn();
      expect((reads, hub.posts.length), (0, 0));
    });

    test('server off or not linked: nothing is read or sent', () async {
      var (host, hub, body) = await rig();
      body.add(kg(75.5));
      await host.controller.markServerOff();
      await host.sendWeighIn();
      expect((reads, hub.posts.length, widgetCalls(hub)), (0, 0, 0));

      (host, hub, body) = await rig();
      body.add(kg(75.5));
      slow = () async => host.controller.markServerOff();
      await host.sendWeighIn();
      expect((reads, hub.posts.length, host.vitals.length), (1, 0, 0));

      reads = 0;
      final bare = hostFor(
        hub,
        MemoryTokens(),
        bodySource: () async => fail('not linked'),
      );
      await bare.load();
      await bare.sendWeighIn();
    });

    test('a weighing the server puts off does not ask for the widget', () async {
      final (host, hub, body) = await rig();
      body.add(kg(75.5));
      hub.rejected = 1;
      await host.sendWeighIn();
      expect((hub.posts.length, widgetCalls(hub)), (1, 0));
    });

    test('switched off during the read: nothing is kept or sent', () async {
      final (host, hub, body) = await rig();
      body.add(kg(75.5));
      slow = () => host.vitals.setEnabled(false);
      await host.sendWeighIn();
      expect((reads, hub.posts.length, host.vitals.length), (1, 0, 0));
    });

    test('the widget asks again only after a weighing was taken', () async {
      final (host, hub, body) = await rig();
      await host.sendWeighIn();
      body.add(kg(75.5));
      hub.postStatus = 503;
      await host.sendWeighIn();
      expect(hub.posts, hasLength(1));
      expect(widgetCalls(hub), 0);
      hub.postStatus = 200;
      await host.sendWeighIn();
      expect(widgetCalls(hub), 1);
      await host.sendWeighIn();
      expect((hub.posts.length, widgetCalls(hub)), (2, 1));
    });

    test('another figure that waits is not sent every 10 minutes', () async {
      final (host, hub, _) = await rig();
      await host.vitals.add(
        HsVital(
          day: hsDay(kNow),
          metric: 'recovery',
          value: 60,
          computedAt: kNow.toUtc(),
        ),
        today: hsDay(kNow),
      );
      await host.sendWeighIn();
      expect((hub.posts.length, host.vitals.length), (0, 1));
    });

    test('a read that fails does not hold up a weighing that waits', () async {
      final (host, hub, body) = await rig();
      body.add(kg(75.5));
      hub.down = true;
      await host.sendWeighIn();
      hub.down = false;
      slow = () async => throw StateError('no health store');
      await host.sendWeighIn();
      expect(hub.allItems.single['value'], 75.5);
    });

    test('a slow read never sends an older weighing after a newer one', () async {
      late List<HsVital> now;
      final gate = Completer<void>();
      final (host, hub, body) = await rig(all: () async => [...now]);
      body.add(kg(75.0));
      now = [kg(75.5, 10)];
      slow = () => gate.future;
      final old = host.sendWeighIn();
      await pumpEventQueue();
      final all = host.collect();
      await pumpEventQueue();
      gate.complete();
      await Future.wait([old, all]);
      expect(
        hub.allItems.where((x) => x['metric'] == 'weight_kg').last['value'],
        75.5,
      );
    });
  });
}
