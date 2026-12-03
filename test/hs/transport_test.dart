import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

void main() {
  test('only the overlay read asks for the other apps\' rows', () async {
    final seen = <String>[];
    final transport = HsTransport(client: MockClient((r) async {
      seen.add('${r.method} ${r.url}');
      return http.Response('{}', 200);
    }));
    for (final (method, path) in [
      ('GET', '/v1/overlay'),
      ('PUT', '/v1/overlay'),
      ('POST', '/v1/overlay/habits'),
    ]) {
      await transport.send(OverlayRequest(method: method, path: path, headers: const {}));
    }
    expect(seen, [
      'GET $kHsCompanionUrl/v1/overlay?with=others',
      'PUT $kHsCompanionUrl/v1/overlay',
      'POST $kHsCompanionUrl/v1/overlay/habits',
    ]);
  });
}
