import 'dart:convert';

import 'package:openstrap_edge/hs/overlay_host.dart';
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
    if (path == 'v1/enrol/start') {
      return OverlayReply(200, jsonEncode({'nonce': 'n', 'poll_secret': 's', 'links': {'telegram': 'https://t.me/x'}}));
    }
    if (path == 'v1/enrol/confirm') {
      return OverlayReply(confirmStatus, jsonEncode({'state': 'claimed', 'token': 'tok'}));
    }
    return OverlayReply(overlayStatus, jsonEncode(overlayJson(healthAge: healthAge, why: why)));
  }
}

HsOverlayHost hostFor(OverlayTransport server, HsTokenStore tokens) => HsOverlayHost(
      transport: server,
      tokens: tokens,
      dataDir: null,
      stateStore: MemoryOverlayStateStore(),
      now: () => kNow,
    );
