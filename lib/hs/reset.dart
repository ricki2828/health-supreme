// What "Delete everything" means for the overlay: delete means delete. The
// hub's server rows go first, then the phone. The token is never kept.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'overlay_host.dart';
import 'overnight_service.dart';

/// Set by main(), so a reset can drop the token even if the overlay never
/// started. Null in upstream's tests.
HsTokenStore? hsTokenStore;

const String kHsUnreachableOnReset =
    "Couldn't reach your server. Your phone data can still be wiped, but the "
    'server copy stays until you delete it from Run (Settings, Companion) or '
    'Telegram.';

/// Run after the user confirms the reset and before anything is wiped. False
/// means they cancelled, and nothing has changed.
Future<bool> hsDeleteServerCopy(BuildContext context) async {
  final host = HsOverlayHost.instance.value;
  if (host == null || !host.linked) return true;
  switch (await host.deleteServerRows()) {
    case HsServerDelete.done:
      await hsForgetOverlay();
      return true;
    // A refused token cannot delete either: same warning, same choice.
    case HsServerDelete.unreachable || HsServerDelete.unauthorized:
      if (!context.mounted) return false;
      final wipe = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (d) => AlertDialog(
          content: const Text(kHsUnreachableOnReset),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(d).pop(false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.of(d).pop(true),
                child: const Text('Wipe phone anyway')),
          ],
        ),
      );
      // The token itself goes with the wipe (resetAllData).
      return wipe == true;
  }
}

/// Best effort: a failure here must not stop the database wipe.
Future<void> hsForgetOverlay() async {
  // Not awaited: the wipe must not wait on the platform for this.
  unawaited(_deleteOvernight());
  try {
    final host = HsOverlayHost.instance.value;
    if (host != null) {
      await host.forget();
    } else {
      await hsTokenStore?.delete();
    }
  } catch (_) {}
}

Future<void> _deleteOvernight() async {
  try {
    final overnight = await overnightDir();
    if (await overnight.exists()) await overnight.delete(recursive: true);
  } catch (_) {}
}

/// Added to the reset dialog only while linked.
String hsResetNote() => HsOverlayHost.instance.value?.linked ?? false
    ? '\n\nWhat this app sent to your server is deleted first. If that fails, '
        'you will be asked before anything on this phone is wiped.\n\n'
        'Your Health Age history stays on your server; switch off Health Age '
        'in Run to remove it.'
    : '';
