// What "Delete everything" means for the overlay.
library;

import 'overlay_host.dart';

/// Best effort: a failure here must not stop the database wipe.
Future<void> hsForgetOverlay() async {
  try {
    await HsOverlayHost.instance.value?.forget();
  } catch (_) {}
}

/// Added to the reset dialog only while linked.
String hsResetNote() => HsOverlayHost.instance.value?.linked ?? false
    ? '\n\nThe link to your server is removed from this phone. What was already '
        'sent stays on the server: use "Switch off" on Today first to remove it.'
    : '';
