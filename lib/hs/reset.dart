// What "Delete everything" means for the overlay: delete means delete. The
// hub's server rows go first, then the phone. The token is never kept.
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'activity_changed.dart';
import 'daybook.dart';
import 'deep_link.dart';
import 'live_bus.dart';
import 'detection_gate.dart';
import 'suggest_review.dart' show kHsSugRoutinesPref;
import 'watch_route.dart';
import 'overlay_host.dart';
import 'readiness_brief.dart';
import 'overnight_service.dart';
import 'sleep_corrections.dart';
import 'sleep_model.dart';

/// Set by main(), so a reset can drop the token even if the overlay never
/// started. Null in upstream's tests.
HsTokenStore? hsTokenStore;

const String kHsUnreachableOnReset =
    "Couldn't reach your server. Your phone data can still be wiped, but the "
    'server copy stays until you delete it from Run (Settings, Companion) or '
    'Telegram.';

/// The wipe forgets the token without reaching the server, so say so.
const String kHsLinkKept =
    'This phone forgets the link. Your server accepts the old link until you '
    'link this app again.';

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
    case final result &&
        (HsServerDelete.unreachable || HsServerDelete.unauthorized):
      if (!context.mounted) return false;
      final wipe = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (d) => AlertDialog(
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(kHsUnreachableOnReset),
              // A refused token is already dead: nothing to say about it.
              if (result == HsServerDelete.unreachable) ...const [
                SizedBox(height: 12),
                Text(kHsLinkKept),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(d).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(d).pop(true),
              child: const Text('Wipe phone anyway'),
            ),
          ],
        ),
      );
      // The token itself goes with the wipe (resetAllData).
      return wipe == true;
  }
}

/// Best effort: a failure here must not stop the database wipe.
Future<void> hsForgetOverlay() async {
  sleepCorrectionFailures.clearAll();
  hsPendingGone.clear();
  hsImportProblem.value = null;
  hsDeleteDaybook();
  hsDeleteRoutes();
  await HsReadinessBrief.clear();
  // Run's live-HR lease ends with the wipe; its next poll starts a new one.
  // Not awaited: the owner is off at once; the native release is posted behind it.
  HsLiveBus.instance.release().ignore();
  await HsDeepLinks.clear();
  HsSleepModel.instance.value?.clear();
  // Synchronous, so it is done before the wipe goes on. The root is known
  // whenever capture has been started.
  try {
    final overnight = hsOvernightRoot;
    if (overnight != null && overnight.existsSync()) {
      overnight.deleteSync(recursive: true);
    }
  } catch (_) {}
  try {
    final host = HsOverlayHost.instance.value;
    if (host != null) {
      await host.forget();
    } else {
      await hsTokenStore?.delete();
    }
  } catch (_) {}
  await hsForgetKnown();
  // A choice about the user's own workouts: survives an unlink, not a reset.
  try {
    await (await SharedPreferences.getInstance()).remove(kHsKeptPref);
  } catch (_) {}
  // Likewise the "Not a workout" times of day (H2).
  try {
    await (await SharedPreferences.getInstance()).remove(kHsSugRoutinesPref);
  } catch (_) {}
}

/// What a switch-off left on the server, and where it can still be deleted.
const String kHsServerKept =
    'What this app sent is still on your server, private to you. To delete it, '
    'use Delete my health data in Run Supreme (Settings, Companion).';

/// Added to the reset dialog while linked, or while a switch-off left the
/// server its copy.
String hsResetNote() {
  final host = HsOverlayHost.instance.value;
  if (host == null) return '';
  if (host.linked) {
    return '\n\nWhat this app sent to your server is deleted first. If that fails, '
        'you will be asked before anything on this phone is wiped.\n\n'
        'Your check-in answers and Health Age history stay on your server; '
        'delete them in Run Supreme (Settings, Companion).';
  }
  return host.serverKept ? '\n\n$kHsServerKept' : '';
}
