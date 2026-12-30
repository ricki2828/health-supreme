import 'dart:convert';

import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/vitals_collector.dart'
    show HsHealthHistoryStatus;
import 'package:openstrap_edge/hs/activities.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../../packages/supreme_overlay/test/fixtures.dart';

final DateTime kNow = tue;

class MemoryTokens implements HsTokenStore {
  MemoryTokens([this.value]);
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String token) async => value = token;
  @override
  Future<void> delete() async => value = null;
}

class FakeServer implements OverlayTransport {
  FakeServer({this.confirmStatus = 200, this.overlayStatus = 200, this.offline = false, this.healthAge, this.why = const []});
  final List<String> why;
  final int confirmStatus, overlayStatus;
  final bool offline;
  final Object? healthAge;
  final List<OverlayRequest> sent = [];

  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    if (offline) throw const OverlayNetworkError();
    sent.add(r);
    final path = r.path.replaceFirst(RegExp('^/'), '');
    if (r.method == 'DELETE') {
      return const OverlayReply(200, '{"status":"ok","app":"health"}');
    }
    if (path == 'v1/devices/self/revoke') {
      return const OverlayReply(200, '{"status":"ok","app":"health"}');
    }
    if (path == 'v1/enrol/start') {
      return OverlayReply(200, jsonEncode({'nonce': 'n', 'poll_secret': 's', 'links': {'telegram': 'https://t.me/x'}}));
    }
    if (path == 'v1/enrol/confirm') {
      return OverlayReply(confirmStatus, jsonEncode({'state': 'claimed', 'token': 'tok'}));
    }
    return OverlayReply(overlayStatus, jsonEncode(overlayJson(healthAge: healthAge, why: why)));
  }
}

/// One scored strap day, shaped like Edge's stored row.
Map<String, dynamic> fakeDayRow(String day,
    {int? computedAt, bool night = true, int steps = 9000, int observedSec = 25480}) {
  final wake = DateTime.parse('${day}T07:00:00');
  final onset = wake.subtract(const Duration(hours: 8));
  return {
    'day_id': day,
    // After the day ended, unless a test says otherwise.
    'computed_at': computedAt ??
        wake.add(const Duration(hours: 18)).millisecondsSinceEpoch,
    'skipped': 0,
    'partial': 0,
    'imported': 0,
    'rhr': 57.4,
    'rmssd': 44.5,
    'payload_json': jsonEncode({
      if (night)
        'sleep': {
          'window': {'value': {'onset_ms': onset.millisecondsSinceEpoch, 'offset_ms': wake.millisecondsSinceEpoch}},
          'accounting': {'value': {'tst_sec': 25860, 'in_bed_sec': 28000, 'observed_in_bed_sec': observedSec}},
        },
      'scalars': {'steps': steps},
      // The band's data runs an hour past the wake: a settled night.
      'data_edge_sec': wake.millisecondsSinceEpoch ~/ 1000 + 3600,
    }),
  };
}

class FakeDays implements HsDaySource {
  FakeDays(this.rows);

  /// [count] nights ending on the days before [kNow].
  factory FakeDays.nights(int count) =>
      FakeDays([for (var i = 1; i <= count; i++) fakeDayRow(hsDay(kNow, i))]);

  final List<Map<String, dynamic>> rows;

  @override
  Future<List<Map<String, dynamic>>> recent(int limit) async =>
      (rows.toList()..sort((a, b) => '${b['day_id']}'.compareTo('${a['day_id']}')))
          .take(limit)
          .toList();

  @override
  Future<Map<String, dynamic>?> day(String dayId) async =>
      rows.where((r) => r['day_id'] == dayId).firstOrNull;
}

HsOverlayHost hostFor(
  OverlayTransport server,
  HsTokenStore tokens, {
  HsDaySource? days,
  HsProgressSource? progress,
  HsVitalsSource? vitalsSource,
  HsVitalsSource? bodySource,
  Future<void> Function(String? json)? saveTiles,
  Future<bool> Function()? requestVitalsPermission,
  Future<bool> Function()? vitalsBodyPermissionStatus,
  Future<HsHealthHistoryStatus> Function()? vitalsHistoryStatus,
  Future<bool> Function()? requestVitalsHistory,
  DateTime Function()? now,
  Future<int> Function()? heldDays,
  HsSessionSource? sessions,
}) =>
    HsOverlayHost(
      days: days,
      progress: progress,
      vitalsSource: vitalsSource,
      bodySource: bodySource,
      saveTiles: saveTiles,
      requestVitalsPermission: requestVitalsPermission,
      vitalsBodyPermissionStatus: vitalsBodyPermissionStatus,
      vitalsHistoryStatus: vitalsHistoryStatus,
      requestVitalsHistory: requestVitalsHistory,
      heldDays: heldDays,
      sessions: sessions,
      transport: server,
      tokens: tokens,
      dataDir: null,
      stateStore: MemoryOverlayStateStore(),
      now: now ?? () => kNow,
    );
