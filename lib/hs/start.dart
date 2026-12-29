import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../compute/inputs/measurement_inputs.dart' show weighings;
import '../data/db.dart' show LocalDb;
import '../data/local_repository.dart';
import '../data/local_repository_impl.dart' show coachToday;
import '../widget/widget_service.dart';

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
import 'vitals_collector.dart';
import 'watch_route.dart';

/// AppState's repository, which the Progress score is read from.
LocalRepository? hsRepository;

Future<HsProgressSeries?> _progressSeries() async {
  final repo = hsRepository;
  // The score goes to the server; days that are a WHOOP export's stay here (D3).
  return repo == null ? null : hsServerProgressSeries(repo);
}

Future<HsStrainTarget?> _todayStrainTarget(String day) async {
  final repo = hsRepository;
  if (repo == null) return null;
  final cd = await repo.getInsights();
  if (cd['built_for_day'] != day) return null;
  final st = coachToday(cd)?['strain_target'];
  if (st is! Map) return null;
  final lo = st['low'], hi = st['high'];
  if (lo is! num || hi is! num || !lo.isFinite || !hi.isFinite) return null;
  final builtAt = cd['built_at_epoch'];
  return (
    low: lo.toDouble(),
    high: hi.toDouble(),
    computedAt: builtAt is num
        ? DateTime.fromMillisecondsSinceEpoch(
            builtAt.toInt() * 1000,
            isUtc: true,
          )
        : null,
  );
}

Future<int?> _todayRecoveryPin(String day) async =>
    await LocalDb.headlinePinIsOwn() ? await LocalDb.headlinePinFor(day) : null;

/// Profile weight in kg for household filtering. Falls back to
/// `SharedPreferences` (`local_profile_json`) when [hsRepository] is not wired
/// yet or [AppState]'s profile load has not finished at startup.
@visibleForTesting
Future<double?> hsProfileWeightKg() async {
  final repo = hsRepository;
  if (repo != null) {
    final w = (await repo.getProfile())['weight_kg'];
    if (w is num && w.isFinite && w > 0) return w.toDouble();
  }
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString('local_profile_json');
  if (raw == null) return null;
  final decoded = jsonDecode(raw) as Map;
  final w = decoded['weight_kg'];
  return w is num && w.isFinite && w > 0 ? w.toDouble() : null;
}

/// Edge finished deriving something. Cheap when nothing changed.
void hsOnDayComputed() {
  unawaited(
    HsOverlayHost.instance.value?.collect().catchError((_) {}) ??
        Future.value(),
  );
  unawaited(HsSleepModel.instance.value?.load() ?? Future.value());
  HsReadinessBrief.nudge(force: true);
  // A band sync that completes a Run's window ends in a derive: its post-run
  // picture may now be final. Throttled inside.
  HsSynthesisPush.onDayComputed();
}

/// Every 10 minutes while the band is connected, also in the background: a new
/// day result, which sends everything, can be 45 minutes away.
void hsOnBandTick() => unawaited(
  HsOverlayHost.instance.value?.sendWeighIn().catchError((_) {}) ??
      Future.value(),
);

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
    unawaited(
      HsWatchRoutes(
        hsRouteRoot!,
        imports: hsImportedWorkouts,
      ).prune().then((_) {}, onError: (_) {}),
    );
    HsSleepModel.instance.value = HsSleepModel(
      days: const HsLocalDays(),
      hrNight: (day) async =>
          OvernightStore(await overnightDir())
              .night(day, await overnightWindow(day)),
      now: DateTime.now,
    );
    final dir = Directory('${support.path}/hs_overlay')
      ..createSync(recursive: true);
    final healthBody = HsPlatformHealthBodySource();
    final vitalsCollector = HsVitalsCollector(
      days: const HsSendableDays(),
      strainTarget: _todayStrainTarget,
      recoveryPin: _todayRecoveryPin,
      profileWeightKg: hsProfileWeightKg,
      scaleWeighings: () => weighings(),
      healthBody: healthBody,
      now: DateTime.now,
    );
    final host = HsOverlayHost(
      transport: HsTransport(),
      tokens: const HsSecureTokenStore(),
      dataDir: dir,
      days: const HsSendableDays(),
      heldDays: HsSendableDays.heldCount,
      sessions: const HsLocalSessions(),
      approx: hsHrOnlyNight,
      progress: _progressSeries,
      vitalsSource: vitalsCollector.collect,
      bodySource: vitalsCollector.collectBody,
      requestVitalsPermission: healthBody.requestPermission,
      vitalsBodyPermissionStatus: healthBody.hasBodyPermission,
      vitalsHistoryStatus: healthBody.historyStatus,
      requestVitalsHistory: healthBody.requestHistoryPermission,
      saveTiles: WidgetService.setDeckTiles,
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
