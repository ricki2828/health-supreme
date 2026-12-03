import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'overlay_host.dart';
import 'token_store.dart';

/// Called once by main(). Never delays or fails startup.
void startHsOverlay() => unawaited(_start());

Future<void> _start() async {
  try {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/hs_overlay')..createSync(recursive: true);
    final host = HsOverlayHost(
      transport: HsTransport(),
      tokens: const HsSecureTokenStore(),
      dataDir: dir,
    );
    await host.load();
    HsOverlayHost.instance.value = host;
  } catch (_) {
    // The overlay is optional; the strap app must start without it.
  }
}
