import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../data/local_repository.dart';

import 'activities.dart';
import 'collector.dart';
import 'daybook.dart';
import 'overlay_host.dart';
import 'readiness_brief.dart';
import 'session_synthesis_push.dart';
import 'sibling_sync.dart';
import 'overnight_hook.dart';
import 'overnight_nights.dart';
import 'overnight_service.dart';
import 'progress_inputs.dart';
import 'sleep_model.dart';
import 'session_detail.dart';
import 'today_progress.dart';
import 'token_store.dart';
import 'watch_route.dart';

/// AppState's repository, which the Progress score is read from.
LocalRepository? hsRepository;

Future<HsProgressSeries?> _progressSeries() async {
  final repo = hsRepository;
  // The score goes to the server; days that are a WHOOP export's stay here (D3).
  return repo == null ? null : hsServerProgressSeries(repo);
}

/// Edge finished deriving something. Cheap when nothing changed.
void hsOnDayComputed() {
  unawaited(HsOverlayHost.instance.value?.collect().catchError((_) {}) ?? Future.value());
  unawaited(HsSleepModel.instance.value?.load() ?? Future.value());
  HsReadinessBrief.nudge(force: true);
  // A band sync that completes a Run's window ends in a derive: its post-run
  // picture may now be final. Throttled inside.
  HsSynthesisPush.onDayComputed();
}

/// Called once by main(). Never delays or fails startup.
void startHsOverlay() => unawaited(_start());

Future<void> _start() async {
  // Reports Run and Gym queued while HS was closed are read at launch, not at the
  // first resume.
  HsSiblingSync.start();
  try {
    final support = await getApplicationSupportDirectory();
    hsDaybookRoot = Directory('${support.path}/hs_daybook');
    hsRouteRoot = Directory('${support.path}/hs_routes');
    unawaited(HsWatchRoutes(hsRouteRoot!, imports: hsImportedWorkouts).prune().then((_) {}, onError: (_) {}));
    HsSleepModel.instance.value = HsSleepModel(
      days: const HsLocalDays(),
      hrNight: (day) async =>
          OvernightStore(await overnightDir()).night(day, await overnightWindow(day)),
      now: DateTime.now,
    );
    final dir = Directory('${support.path}/hs_overlay')..createSync(recursive: true);
    final host = HsOverlayHost(
      transport: HsTransport(),
      tokens: const HsSecureTokenStore(),
      dataDir: dir,
      days: const HsSendableDays(),
      heldDays: HsSendableDays.heldCount,
      sessions: const HsLocalSessions(),
      approx: hsHrOnlyNight,
      progress: _progressSeries,
    );
    HsOverlayHost.instance.value = host;
    await host.load();
    HsReadinessBrief.nudge();
    // Back in front, or leaving: send what has been scored since.
    AppLifecycleListener(
      onResume: () {
        unawaited(host.collect());
        unawaited(HsSleepModel.instance.value?.load() ?? Future.value());
        HsReadinessBrief.nudge();
      },
      onHide: () => unawaited(host.collect()),
    );
  } catch (_) {
    // The overlay is optional; the strap app must start without it.
  }
}
