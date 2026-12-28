import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/deck_tiles.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/widget/widget_service.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

final String kReply = jsonEncode({
  'v': 1,
  'day': '2030-01-05',
  'made_at': 1893838800,
  'tiles': [
    {'key': 'recovery', 'title': 'Recovery', 'big': '81%'},
  ],
});

/// [FakeServer] that also knows the tiles.
class _Server extends FakeServer {
  _Server({this.status = 200, String? body}) : body = body ?? kReply;
  int status;
  String body;
  Completer<void>? hold;

  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    if (r.path != kHsTilesPath) return super.send(r);
    sent.add(r);
    await hold?.future;
    return OverlayReply(status, body);
  }

  int get asked => sent.where((r) => r.path == kHsTilesPath).length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(HsOverlayHost, _Server, List<String?>)> linked({_Server? server}) async {
    final s = server ?? _Server(), saved = <String?>[];
    final host = HsOverlayHost(
      transport: s,
      tokens: MemoryTokens('tok'),
      dataDir: null,
      stateStore: MemoryOverlayStateStore(),
      now: () => kNow,
      saveTiles: (j) async => saved.add(j),
    );
    await host.load();
    return (host, s, saved);
  }

  test('a reply is saved as it came, signed in, after the other calls', () async {
    final (_, s, saved) = await linked();
    expect(saved, [kReply]);
    expect(s.sent.last.path, kHsTilesPath);
    expect(s.sent.last.headers['Authorization'], 'Bearer tok');
  });

  test("the server's own sample is kept", () async {
    final sample = File('test/hs/fixtures/deck_tiles_reply.json').readAsStringSync();
    expect(hsTilesUsable(sample), isTrue);
    final (_, _, saved) = await linked(server: _Server(body: sample));
    expect(saved, [sample]);
  });

  test('an older server, a busy one or an unreadable reply changes nothing', () async {
    for (final (status, body) in [
      (404, '{"detail":"not found"}'),
      (429, '{}'),
      (500, ''),
      (200, '<html>'),
      (200, '{"v":2,"made_at":1,"tiles":[{}]}'),
      (200, '{"v":1,"made_at":1,"tiles":[]}'),
      (200, '[]'),
    ]) {
      final (host, _, saved) = await linked(server: _Server(status: status, body: body));
      expect(saved, isEmpty, reason: '$status $body');
      expect(host.linked, isTrue);
    }
  });

  test('switching off, a reset and a refused token all empty the widget', () async {
    final (a, _, savedA) = await linked();
    await a.switchOff();
    expect(savedA, [kReply, null]);

    final (b, _, savedB) = await linked();
    await b.forget();
    expect(savedB, [kReply, null]);

    final (c, _, savedC) = await linked(server: _Server(status: 401, body: '{}'));
    expect(c.linked, isFalse);
    expect(savedC, [null]);
  });

  test('a reply that lands after unlinking is dropped', () async {
    final s = _Server()..hold = Completer<void>();
    final saved = <String?>[];
    final host = HsOverlayHost(
      transport: s,
      tokens: MemoryTokens('tok'),
      dataDir: null,
      stateStore: MemoryOverlayStateStore(),
      now: () => kNow,
      saveTiles: (j) async => saved.add(j),
    );
    final loading = host.load();
    while (s.asked == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    await host.forget();
    s.hold!.complete();
    await loading;
    expect(saved, [null]);
  });

  testWidgets('calls close together become one now and one at the end', (t) async {
    var at = kNow, calls = 0;
    final tiles = HsDeckTiles(
      get: (_) async {
        calls++;
        return OverlayReply(200, kReply);
      },
      save: (_) async {},
      now: () => at,
    );
    await tiles.refresh();
    at = at.add(const Duration(seconds: 30));
    await tiles.refresh();
    await tiles.refresh();
    expect(calls, 1);
    at = at.add(const Duration(seconds: 90));
    await t.pump(const Duration(seconds: 90));
    expect(calls, 2);
    await tiles.refresh();
    await tiles.clear(); // stops the waiting call
    await t.pump(const Duration(minutes: 5));
    expect(calls, 2);
  });

  test('the widget gets the text under its own key, and "Delete everything" empties it', () async {
    final written = <String, Object?>{}, updated = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async {
      final args = call.arguments is Map ? call.arguments as Map : const {};
      if (call.method == 'saveWidgetData') written['${args['id']}'] = args['data'];
      if (call.method == 'updateWidget') updated.add(args['qualifiedAndroidName']);
      return true;
    });
    await WidgetService.setDeckTiles(kReply);
    expect(written, {'deck_tiles': kReply});
    // The class as the app declares it: a short name would be looked for under the application id.
    expect(updated, ['wtf.openstrap.openstrap_edge.DeckWidgetProvider']);
    await WidgetService.setDeckTiles(null);
    expect(written['deck_tiles'], '');
    written['deck_tiles'] = kReply;
    updated.clear();
    await WidgetService.clear();
    expect(written['deck_tiles'], '');
    expect(updated.first, 'wtf.openstrap.openstrap_edge.DeckWidgetProvider');
  });
}
