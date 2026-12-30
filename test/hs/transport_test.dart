import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

class _Tokens implements HsTokenStore {
  String? value = 'tok';
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String token) async => value = token;
  @override
  Future<void> delete() async => value = null;
}

void main() {
  for (final delete in [true, false]) {
    test('${delete ? 'deleting' : 'switching off'} over the wire never calls DELETE /v1/overlay', () async {
      final seen = <String>[];
      final tokens = _Tokens();
      final host = HsOverlayHost(
        transport: HsTransport(client: MockClient((r) async {
          seen.add('${r.method} ${r.url.path}');
          final own = r.method == 'DELETE' || r.url.path.endsWith('revoke');
          return http.Response(own ? '{"status":"ok","app":"health"}' : '{}', 200);
        })),
        tokens: tokens,
        dataDir: null,
        stateStore: MemoryOverlayStateStore(),
      );
      await host.load();
      await (delete ? host.deleteFromServer() : host.switchOff());
      expect(seen.where((s) => s.startsWith('DELETE')),
          [if (delete) 'DELETE /v1/overlay/app']);
      if (!delete) expect(seen.last, 'POST /v1/devices/self/revoke');
      expect(tokens.value, isNull);
      expect(host.linked, isFalse);
    });
  }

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
      ('DELETE', '/v1/overlay'),
    ]) {
      await transport.send(OverlayRequest(method: method, path: path, headers: const {}));
    }
    expect(seen, [
      'GET $kHsCompanionUrl/v1/overlay?with=others',
      'PUT $kHsCompanionUrl/v1/overlay',
      'POST $kHsCompanionUrl/v1/overlay/habits',
      'DELETE $kHsCompanionUrl/v1/overlay/app',
    ]);
  });
}
