import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

class _LinkServer extends FakeServer {
  _LinkServer(this.link);
  final String link;
  @override
  Future<OverlayReply> send(OverlayRequest r) async =>
      r.path.endsWith('v1/enrol/start')
          ? OverlayReply(200, jsonEncode({'nonce': 'n', 'poll_secret': 's', 'links': {'telegram': link}}))
          : super.send(r);
}

void main() {
  test('the enrolment link is only ever a web or Telegram link', () async {
    for (final (link, ok) in [
      ('https://t.me/x?start=1', true),
      ('tg://resolve?domain=x', true),
      ('intent://scan/#Intent;scheme=zxing;end', false),
      ('tel:5550100', false),
      ('file:///sdcard/x', false),
    ]) {
      final host = hostFor(_LinkServer(link), MemoryTokens());
      await host.load();
      await host.startLink();
      expect(host.enrolment != null, ok, reason: link);
    }
  });
}
