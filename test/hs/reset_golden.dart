// Run by the CI "goldens" job: the server-unreachable choice before a wipe.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/reset.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../support/bundled_fonts.dart';
import 'hs_fakes.dart';

class _Down extends FakeServer {
  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    if (r.method == 'DELETE') throw const OverlayNetworkError();
    return super.send(r);
  }
}

void main() {
  setUpAll(loadFonts);

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';
    testWidgets('wipe anyway$suffix', (t) async {
      t.view.physicalSize = const Size(412 * 2, 915 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final host = hostFor(_Down(), MemoryTokens('tok'));
      await t.runAsync(host.load);
      HsOverlayHost.instance.value = host;
      addTearDown(() => HsOverlayHost.instance.value = null);
      await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(onPressed: () => hsDeleteServerCopy(c), child: const Text('go')),
          ),
        ),
      ));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/wipe_anyway$suffix.png'));
    });
  }
}
