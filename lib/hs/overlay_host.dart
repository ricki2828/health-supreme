// Health Supreme's side of the shared fitness overlay (daily check-in and
// Health Age) on the runner's own companion server. Enrolment is the same
// Telegram nonce flow as Run Supreme, with `app: "health"`.
//
// The device token lives in the Android Keystore and the overlay cache in the
// app support directory. Neither is in the database, so neither is in a
// database export; Android backup is off for the whole app.
//
// The hub never calls PUT week-plan: Run Supreme owns the week.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supreme_overlay/supreme_overlay.dart';

import 'activities.dart';
import 'atomic_file.dart';
import 'collector.dart';
import 'deck_tiles.dart';
import 'detection_gate.dart';
import 'habit_queue.dart';
import 'habit_score_model.dart';
import 'health_age_tile.dart';
import 'progress_inputs.dart';
import 'progress_upload.dart';
import 'sports.dart';
import 'timeline.dart';
import 'upload_queue.dart';
import 'vitals_collector.dart' show HsHealthHistoryStatus;
import 'vitals_upload.dart';
import 'workouts.dart';

const String kHsCompanionUrl = 'https://companion.taiaroa.xyz';

/// Sessions for the local days [from]..[to] (the server allows 62 days).
String hsActivitiesPath(DateTime from, DateTime to) =>
    '/v1/overlay/activities?from=${hsDay(from)}&to=${hsDay(to)}';

/// The stored series today's Progress is scored from; null when unreadable.
typedef HsProgressSource = Future<HsProgressSeries?> Function();

/// Daily vitals ready for `POST /v1/overlay/vitals`.
typedef HsVitalsSource = Future<List<HsVital>> Function();

/// The one secret the hub holds.
abstract class HsTokenStore {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> delete();
}

/// [OverlayTransport] over plain HTTPS. Logs nothing: bodies hold health data.
class HsTransport implements OverlayTransport {
  HsTransport({http.Client? client}) : _http = client ?? http.Client();
  final http.Client _http;

  @override
  Future<OverlayReply> send(OverlayRequest request) async {
    try {
      var path = request.path.replaceFirst(RegExp('^/'), '');
      // DELETE v1/overlay wipes EVERY app's rows. The hub only ever removes
      // its own, whatever asked (the shared client's turnOff included).
      if (request.method == 'DELETE' && path == 'v1/overlay') path += '/app';
      // The week holds only the caller's own rows unless asked: the hub shows
      // Run's slots too.
      if (request.method == 'GET' && path == 'v1/overlay') path += '?with=others';
      final r = http.Request(request.method, Uri.parse('$kHsCompanionUrl/$path'))
        ..followRedirects = false
        ..headers.addAll(request.headers);
      if (request.body != null) r.bodyBytes = utf8.encode(request.body!);
      final res = await http.Response.fromStream(
        await _http.send(r).timeout(const Duration(seconds: 30)),
      ).timeout(const Duration(seconds: 30));
      return OverlayReply(res.statusCode, utf8.decode(res.bodyBytes, allowMalformed: true));
    } catch (_) {
      throw const OverlayNetworkError();
    }
  }
}

/// What `DELETE /v1/overlay/app` or `POST /v1/devices/self/revoke` came to.
/// Only [done] means the server copy is gone, or the link ended. Neither
/// route is ever gated, so a 404 is a proxy or a missing route:
/// [unreachable], like any other failure.
enum HsServerDelete { done, unreachable, unauthorized }

/// One enrolment in progress. [pollSecret] stays in memory only.
@immutable
class HsEnrolment {
  const HsEnrolment(this.nonce, this.pollSecret, this.link);
  final String nonce, pollSecret;
  final Uri link;
}

class HsOverlayHost extends ChangeNotifier {
  HsOverlayHost({
    required this.transport,
    required this.tokens,
    required Directory? dataDir,
    OverlayStateStore? stateStore,
    DateTime Function()? now,
    HsDaySource? days,
    HsApproxNight? approx,
    HsSessionSource? sessions,
    HsProgressSource? progress,
    HsVitalsSource? vitalsSource,
    HsVitalsSource? bodySource,
    Future<bool> Function()? requestVitalsPermission,
    Future<bool> Function()? vitalsBodyPermissionStatus,
    Future<HsHealthHistoryStatus> Function()? vitalsHistoryStatus,
    Future<bool> Function()? requestVitalsHistory,
    Future<int> Function()? heldDays,
    Future<void> Function(String? json)? saveTiles,
  }) : _progress = progress,
       _vitalsSource = vitalsSource,
       _bodySource = bodySource,
       _requestVitalsPermission = requestVitalsPermission,
       _vitalsBodyPermissionStatus = vitalsBodyPermissionStatus,
       _vitalsHistoryStatus = vitalsHistoryStatus,
       _requestVitalsHistory = requestVitalsHistory,
       _heldDays = heldDays,
       _now = now ?? DateTime.now,
       vitalsBodyAllowed = vitalsBodyPermissionStatus == null {
    scores = HsProgressQueue(
      transport: transport,
      token: () => _token,
      onUnauthorized: _unlink,
      file: dataDir == null ? null : File('${dataDir.path}/progress_queue.json'),
    );
    vitals = HsVitalsQueue(
      transport: transport,
      token: () => _token,
      onUnauthorized: _unlink,
      file: dataDir == null ? null : File('${dataDir.path}/vitals_queue.json'),
      now: _now,
    );
    tiles = saveTiles == null
        ? null
        : HsDeckTiles(get: (path) => _authed('GET', path), save: saveTiles, now: now);
    workouts = sessions == null
        ? null
        : HsWorkouts(
            source: sessions,
            sports: sports,
            now: now ?? DateTime.now,
            file: dataDir == null ? null : File('${dataDir.path}/workouts.json'),
          );
    collector = days == null
        ? null
        : HsCollector(
            days: days,
            approx: approx,
            now: now ?? DateTime.now,
            file: dataDir == null ? null : File('${dataDir.path}/upload_ledger.json'),
          );
    controller = OverlayController(
      client: OverlayClient(
        transport: _SourceTap(transport, () => _token, () => _habitPosts, (reply, on, sources, posts) async {
          sports.read(reply);
          await _saveHabitScore(reply['habit_score'], crossed: posts != _habitPosts);
          await collector?.gateOn();
          await workouts?.gateOn();
          await _saveSources(on, sources);
        }),
        token: () async => _token,
        onUnauthorized: _unlink,
      ),
      dataDir: dataDir,
      store: stateStore,
      now: now,
    );
    _sourcesFile = dataDir == null ? null : File('${dataDir.path}/factor_sources.json');
    _keptFile = dataDir == null ? null : File('${dataDir.path}/server_kept');
    _habitScoreFile = dataDir == null ? null : File('${dataDir.path}/habit_score.json');
    habitQueue = HsHabitQueue(
      send: _sendHabits,
      file: dataDir == null ? null : File('${dataDir.path}/habit_queue.json'),
    );
    uploads = HsUploadQueue(
      transport: transport,
      token: () => _token,
      onUnauthorized: _unlink,
      onGateStop: () {
        sports.clear();
        collector?.stop();
        workouts?.stop();
      },
      onGateOff: () async {
        await collector?.gateOff();
        await workouts?.gateOff();
        await scores.clear();
        await _clearHabitScore();
        await vitals.gateOff();
      },
      file: dataDir == null ? null : File('${dataDir.path}/uploads.json'),
    )..onSportsRefused = sports.refused;
  }

  /// Planning runs around other sports, as the server last said.
  final HsSports sports = HsSports();

  /// The home-screen widget's copy of the deck's figures. Null in most tests.
  late final HsDeckTiles? tiles;

  /// Null where there is no database to read (most tests).
  late final HsCollector? collector;

  /// Null where there is no database to read.
  late final HsWorkouts? workouts;

  Future<void> setSendWorkouts(bool on) async {
    await workouts?.setEnabled(on, uploads);
    notifyListeners();
    // Off: this sends the tombstones for anything withdrawn.
    await collect();
  }

  /// Switch "Send to my desk deck" on or off. Turning on asks for weight and
  /// body-fat read permission, then for older Health Connect history when the
  /// phone supports it; a refusal still enables and sends the rest. Turning
  /// off drops queued items and calls `DELETE /v1/overlay/vitals` until the
  /// server confirms.
  Future<void> setSendVitals(bool on) async {
    if (_askingVitalsPermission) return;
    if (on) {
      if (!linked) return;
      _askingVitalsPermission = true;
      notifyListeners();
      var enabled = false;
      try {
        var bodyGranted = _requestVitalsPermission == null;
        if (_requestVitalsPermission != null) {
          try {
            bodyGranted = await _requestVitalsPermission();
          } catch (_) {
            bodyGranted = false;
          }
        }
        if (!linked) return;
        vitalsBodyAllowed = bodyGranted;
        if (bodyGranted && _requestVitalsHistory != null) {
          var historyGranted = false;
          try {
            historyGranted = await _requestVitalsHistory();
          } catch (_) {}
          if (!linked) return;
          await refreshVitalsHistory();
          if (!linked) return;
          if (historyGranted && _vitalsHistoryStatus == null) {
            vitalsHistory = HsHealthHistoryStatus.allowed;
          }
        } else if (_vitalsHistoryStatus != null ||
            _vitalsBodyPermissionStatus != null) {
          await refreshVitalsHistory();
          if (!linked) return;
        }
        await vitals.setEnabled(true);
        enabled = true;
      } finally {
        _askingVitalsPermission = false;
        notifyListeners();
      }
      if (enabled) await collect();
      return;
    }
    await vitals.setEnabled(false);
    notifyListeners();
    await vitals.flush();
  }

  /// Whether Health Connect >30-day weight and body-fat reads are actually
  /// active: both weight/body-fat read permission and history permission are
  /// granted.
  bool get vitalsHistoryActive =>
      vitalsBodyAllowed && vitalsHistory == HsHealthHistoryStatus.allowed;

  /// Whether the "Allow older weight and body fat" button should be shown
  /// under the desk-deck switch (already on, weight/body-fat read allowed,
  /// supported by the phone, and history not yet allowed).
  bool get canAllowVitalsHistory =>
      linked &&
      vitals.enabled &&
      vitalsBodyAllowed &&
      vitalsHistory == HsHealthHistoryStatus.notAllowed;

  /// Whether a desk-deck Health Connect permission prompt (`setSendVitals` or
  /// `allowVitalsHistory`) is currently in flight.
  bool get askingVitalsPermission => _askingVitalsPermission;

  bool get askingVitalsHistory => _askingVitalsPermission;
  bool _askingVitalsPermission = false;

  /// Refreshes [vitalsBodyAllowed] and [vitalsHistory] from Health Connect
  /// without prompting.
  Future<void> refreshVitalsHistory() async {
    final checkBody = _vitalsBodyPermissionStatus;
    final checkHistory = _vitalsHistoryStatus;
    if (!linked || (checkBody == null && checkHistory == null)) return;
    var nextBody = vitalsBodyAllowed;
    if (checkBody != null) {
      try {
        nextBody = await checkBody();
      } catch (_) {
        nextBody = false;
      }
      if (!linked) return;
    }
    var nextHistory = vitalsHistory;
    if (checkHistory != null) {
      try {
        nextHistory = await checkHistory();
      } catch (_) {
        nextHistory = HsHealthHistoryStatus.unavailable;
      }
      if (!linked) return;
    }
    if (nextBody != vitalsBodyAllowed || nextHistory != vitalsHistory) {
      vitalsBodyAllowed = nextBody;
      vitalsHistory = nextHistory;
      notifyListeners();
    }
  }

  /// Asks Android Health Connect for older weight and body fat history for
  /// people who already have the desk-deck switch on and weight/body-fat read
  /// permission granted. After a yes, reads again and sends.
  Future<void> allowVitalsHistory() async {
    if (!linked ||
        !vitals.enabled ||
        !vitalsBodyAllowed ||
        _askingVitalsPermission ||
        _requestVitalsHistory == null) {
      return;
    }
    _askingVitalsPermission = true;
    notifyListeners();
    var granted = false;
    var send = false;
    try {
      try {
        granted = await _requestVitalsHistory();
      } catch (_) {}
      if (!linked) return;
      await refreshVitalsHistory();
      if (!linked) return;
      if (granted && _vitalsHistoryStatus == null) {
        vitalsHistory = HsHealthHistoryStatus.allowed;
        notifyListeners();
      }
      send = vitals.enabled &&
          vitalsBodyAllowed &&
          (granted || vitalsHistory == HsHealthHistoryStatus.allowed);
    } finally {
      _askingVitalsPermission = false;
      notifyListeners();
    }
    // After the guard: a slow upload must not keep the switch blocked.
    if (send) await collect();
  }

  /// Nights on offer for the one-time backfill; 0 for none.
  int get backfillNights => linked ? collector?.offer ?? 0 : 0;

  Future<void> answerBackfill({required bool send}) => _guard(() async {
        await collector?.answer(send: send);
        if (send) await _sendUploads();
      });

  /// Edge has scored something new.
  Future<void> collect() async {
    if (!loaded || !linked) return;
    await _sendUploads();
    await _countHeld();
    notifyListeners();
  }

  final Future<int> Function()? _heldDays;

  /// Recent days that are not sent because an import made or could have moved
  /// them. The server page says so.
  int heldDays = 0;

  Future<void> _countHeld() async {
    try {
      heldDays = await _heldDays?.call() ?? 0;
    } catch (_) {
      // Unreadable now: the last count stands.
    }
  }

  /// Set by main() once storage is ready, so screens listen for it. Null in
  /// tests of upstream screens, where nothing shows.
  static final ValueNotifier<HsOverlayHost?> instance = ValueNotifier(null);

  final OverlayTransport transport;
  final HsTokenStore tokens;

  /// Health Age factor key to `measured | self | estimate`, from the last
  /// reply. The shared model (4b78c35d) does not carry it. Kept in a file
  /// beside the overlay cache: outside the database (so outside exports) and
  /// outside Android backup, which is off for the whole app.
  /// Empty unless they belong to the Health Age on screen: a stale source
  /// would put the wrong chip on a factor.
  Map<String, String> get factorSources =>
      _sourcesOn == controller.snapshot?.healthAge?.computedOn
          ? _sources
          : const {};
  Map<String, String> _sources = const {};
  DateTime? _sourcesOn;
  late final File? _sourcesFile;

  Future<void> _saveSources(String? computedOn, Map<String, String> sources) async {
    _sources = sources;
    _sourcesOn = DateTime.tryParse(computedOn ?? '');
    try {
      await _sourcesFile
          ?.writeAsString(jsonEncode({'on': computedOn, 'sources': sources}));
    } on FileSystemException {
      // Chips are then absent after a restart, never wrong.
    }
  }

  Future<void> _loadSources() async {
    try {
      final f = _sourcesFile;
      if (f == null || !await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map;
      _sources = Map<String, String>.from(j['sources'] as Map);
      _sourcesOn = DateTime.tryParse(j['on'] as String? ?? '');
    } catch (_) {}
  }

  Future<void> _clearSources() async {
    _sources = const {};
    _sourcesOn = null;
    try {
      await _sourcesFile?.delete();
    } on FileSystemException {
      // Never written.
    }
  }

  /// The Daily Habit Score as it should look now: the server's last answer with
  /// every press on top that has not arrived yet. Null on a server without it;
  /// Today then keeps the older check-in card.
  HsHabitScoreSnapshot? get habitScore {
    var s = _habitServer;
    if (s == null) return null;
    // A kept answer from before 04:00 must not file today's presses under
    // yesterday. The server says which day it was, the phone only how many
    // times 04:00 has passed since: the two may be in different time zones.
    final made = s.generatedTime;
    if (made != null) {
      // By the clock on the wall: on the two clock-change days 04:00 is not
      // four hours after midnight.
      DateTime day(DateTime t) {
        final l = t.toLocal();
        return DateTime.parse('${hsDay(l, l.hour < s!.rolloverHour ? 1 : 0)}T00:00:00Z');
      }

      final passed = day(_now()).difference(day(made)).inDays;
      if (passed > 0) s = s.afterDays(passed);
    }
    for (final e in habitQueue.edits) {
      final day = s!.days[e.day];
      if (day != null) s = s.withOptimisticDay(day.withOptimisticPillar(e.pillar, e.value, e.editedAt.toUtc().toIso8601String()));
    }
    return s;
  }

  bool get habitScoreSaving => _habitSends > 0;

  /// What to say under the check-in when a press has not been saved.
  String? get habitNote => _habitRefused
      ? 'Not saved. Tap it again.'
      : !habitQueue.isEmpty && _habitSends == 0
          ? 'Waiting for a connection. It sends by itself.'
          : null;

  HsHabitScoreSnapshot? _habitServer;
  int _habitSends = 0;
  bool _habitRefused = false;
  static final _random = Random.secure();

  /// Never made from the clock: after a restart the same moment can come again.
  static String _habitOpId() =>
      'hs-${[for (var i = 0; i < 16; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
  late final File? _habitScoreFile;
  final _habitWriter = HsAtomicWriter();

  /// Presses the server has not confirmed yet.
  late final HsHabitQueue habitQueue;

  /// Goes up with every answer to a press.
  int _habitPosts = 0;

  /// [crossed]: a press was answered while this reply was on its way.
  Future<void> _saveHabitScore(Object? raw, {bool crossed = false}) async {
    final parsed = HsHabitScoreSnapshot.fromJson(raw);
    if (parsed == null) {
      // The server no longer has it: the older check-in card comes back.
      if (raw == null && (_habitServer != null || !habitQueue.isEmpty)) await _clearHabitScore();
      return;
    }
    // Two answers can cross on the way: the older one must not undo a press.
    // The server writes whole seconds, so equal times do not say which is older.
    final was = _habitServer?.generatedTime, at = parsed.generatedTime;
    if (was != null && at != null) {
      if (crossed ? !at.isAfter(was) : at.isBefore(was) && was.difference(at) < const Duration(minutes: 10)) return;
    }
    _habitServer = parsed;
    notifyListeners();
    await _habitWriter.run(() async {
      final f = _habitScoreFile;
      if (f == null || !identical(_habitServer, parsed)) return;
      try {
        await hsReplace(f, jsonEncode(raw));
      } on FileSystemException {
        // Stays in memory only.
      }
    });
  }

  Future<void> _loadHabitScore() async {
    await habitQueue.load();
    try {
      final f = _habitScoreFile;
      if (f == null || !await f.exists()) return;
      _habitServer ??= HsHabitScoreSnapshot.fromJson(jsonDecode(await f.readAsString()));
    } catch (_) {
      // Unreadable: the next answer brings it back.
    }
  }

  Future<void> _forgetHabitScore() async {
    _habitServer = null;
    _habitRefused = false;
    notifyListeners();
    await _habitWriter.run(() async {
      final f = _habitScoreFile;
      if (f == null) return;
      try {
        await hsDelete(f);
      } on FileSystemException {
        // Never written.
      }
    });
  }

  Future<void> _clearHabitScore() async {
    await habitQueue.clear();
    await _forgetHabitScore();
  }

  Future<HsHabitSend> _sendHabits(List<HsHabitEdit> edits) async {
    final bearer = _token;
    if (bearer == null) return HsHabitSend.wait;
    final r = await _authed('POST', '/v1/overlay/habits/v2', {
      'edits': [for (final e in edits) e.toJson()],
    });
    if (r == null || _token != bearer) return HsHabitSend.wait;
    if (!r.ok) {
      final again = r.status == 401 || r.status == 408 || r.status == 425 || r.status == 429 || r.status >= 500;
      return again ? HsHabitSend.wait : HsHabitSend.refused;
    }
    final j = r.json;
    // Unreadable: the press stays, or it would go missing from the screen.
    if (j is! Map || HsHabitScoreSnapshot.fromJson(j['habit_score']) == null) return HsHabitSend.wait;
    _habitPosts++;
    await _saveHabitScore(j['habit_score']);
    final results = j['results'];
    final refused = results is List && results.any((x) => x is Map && x['status'] == 'rejected');
    return refused ? HsHabitSend.refused : HsHabitSend.done;
  }

  Future<bool> _logHabits(String day, Map<HsHabitPillarKind, String?> values) async {
    final shown = habitScore?.days[day];
    if (!linked || shown == null || values.entries.any((e) => !e.key.accepts(e.value))) return false;
    // The phone's clock may be behind the laptop's, or be set back: this press
    // is later than what it is pressed on, a waiting press included.
    var at = _now().toUtc();
    for (final p in values.keys) {
      final seen = DateTime.tryParse(shown.pillar(p).editedAt ?? '');
      if (seen != null && !at.isAfter(seen)) at = seen.toUtc().add(const Duration(seconds: 1));
    }
    _habitRefused = false;
    final kept = habitQueue.add([
      for (final e in values.entries)
        HsHabitEdit(
          opId: _habitOpId(),
          day: day,
          pillar: e.key,
          value: e.value,
          editedAt: at,
        ),
    ]);
    notifyListeners();
    await kept;
    return flushHabits();
  }

  /// Sends what waits. False: something still waits or was refused.
  Future<bool> flushHabits() async {
    if (!linked || habitQueue.isEmpty) return habitQueue.isEmpty;
    _habitSends++;
    notifyListeners();
    var out = HsHabitSend.wait;
    try {
      out = await habitQueue.flush();
    } finally {
      _habitSends--;
      if (linked && out == HsHabitSend.refused) _habitRefused = true;
      notifyListeners();
    }
    if (linked && out == HsHabitSend.done && habitQueue.isEmpty) {
      unawaited(tiles?.refresh().catchError((_) {}) ?? Future.value());
      return true;
    }
    return false;
  }

  /// One press. A null [value] clears it; Sleep and Exercise go back to automatic.
  Future<bool> logHabitV2(String day, HsHabitPillarKind pillar, String? value) =>
      _logHabits(day, {pillar: value});

  /// No drinks, clean food, no sweets, in one press.
  Future<bool> logHabitCleanDay(String day) => _logHabits(day, const {
        HsHabitPillarKind.alcohol: 'none',
        HsHabitPillarKind.nutrition: 'clean',
        HsHabitPillarKind.sugar: 'none',
      });

  /// Clears every answer of [day].
  Future<bool> resetHabitDay(String day) =>
      _logHabits(day, {for (final p in HsHabitPillarKind.values) p: null});

  late final OverlayController controller;
  late final HsUploadQueue uploads;

  /// Today's Progress score, on its way to the server.
  late final HsProgressQueue scores;
  final HsProgressSource? _progress;

  /// Daily vitals on their way to the desk deck.
  late final HsVitalsQueue vitals;
  final HsVitalsSource? _vitalsSource;
  final HsVitalsSource? _bodySource;
  final Future<bool> Function()? _requestVitalsPermission;
  final Future<bool> Function()? _vitalsBodyPermissionStatus;
  final Future<HsHealthHistoryStatus> Function()? _vitalsHistoryStatus;
  final Future<bool> Function()? _requestVitalsHistory;
  final DateTime Function() _now;

  /// Whether Health Connect READ permission is granted for weight or body fat.
  bool vitalsBodyAllowed;

  /// Current state of Health Connect >30-day history permission for desk
  /// vitals. Always [HsHealthHistoryStatus.unavailable] on iOS.
  HsHealthHistoryStatus vitalsHistory = HsHealthHistoryStatus.unavailable;

  String? _token;
  bool loaded = false;

  /// The kept answer "this server is off" has been read.
  bool _opened = false;

  /// What waits in the files has been read (all but the check-in's own).
  bool _filesRead = false;
  bool busy = false;
  String? problem;
  HsEnrolment? enrolment;

  bool get linked => _token != null;

  Future<void> load() async {
    try {
      _token = await tokens.read();
    } catch (_) {
      problem = 'Could not read the saved link.';
    }
    loaded = true;
    _opened = !linked; // nothing was kept
    controller.enabled = linked;
    await uploads.load();
    await scores.load();
    await vitals.load();
    await collector?.load();
    await workouts?.load();
    if (uploads.damaged) {
      await collector?.forgetSent();
      await workouts?.requeue();
      // Last: until then a restart must ask for it all again.
      await uploads.save();
    }
    try {
      serverKept = !linked && await (_keptFile?.exists() ?? Future.value(false));
    } on FileSystemException {
      // The reminder only.
    }
    if (linked) {
      await _loadSources();
      await _loadHabitScore();
      await refreshVitalsHistory();
    }
    _filesRead = true;
    notifyListeners();
    if (linked) {
      await controller.open();
      _opened = true;
      await _sendUploads();
      await _countHeld();
      notifyListeners();
    } else {
      _opened = true; // unlinked meanwhile: nothing is kept any more
    }
  }

  /// Today and the server screen both watch the app lifecycle: one resume at a
  /// time, however many ask.
  Future<void> resume() => _resuming ??= _resume().whenComplete(() => _resuming = null);
  Future<void>? _resuming;

  Future<void> _resume() async {
    if (!linked) return;
    // It may be a new day by now, also without a connection.
    if (_habitServer != null) notifyListeners();
    await refreshVitalsHistory();
    await controller.resume();
    await _sendUploads();
  }

  Future<void> _sendUploads() async {
    if (controller.serverOff) {
      collector?.stop();
      workouts?.stop();
      if (sports.on) {
        sports.clear();
        notifyListeners();
      }
      await uploads.clear();
      await scores.clear();
      await _clearHabitScore();
      await vitals.gateOff();
      if (vitals.pendingDelete) await vitals.flush();
      await collector?.gateOff();
      await workouts?.gateOff();
      return;
    }
    try {
      await collector?.collect(uploads);
    } catch (_) {
      // An unreadable day must not stop what is already queued.
    }
    try {
      await workouts?.collect(uploads, _tombstone);
    } catch (_) {
      // Nor an unreadable session.
    }
    await uploads.flush();
    await flushHabits();
    await _sendProgress();
    await _sendVitals();
    // After the uploads, so the figures it gets already count them.
    try {
      await tiles?.refresh();
    } catch (_) {
      // The widget keeps what it has.
    }
  }

  /// Daily vitals for the desk deck, or an unconfirmed server delete when off.
  Future<void> _sendVitals() async {
    if (!linked) return;
    if (vitals.pendingDelete) {
      await vitals.flush();
      return;
    }
    if (!vitals.enabled) return;
    final read = _vitalsSource;
    if (read != null) await _queueVitals(read);
    await vitals.flush();
  }

  bool get _vitalsOpen =>
      linked &&
      !controller.serverOff &&
      vitals.enabled &&
      !vitals.pendingDelete &&
      !vitals.stopped;

  /// One read at a time: a slow one must not queue an older weighing after a
  /// newer one went out.
  Future<void> _queueVitals(HsVitalsSource read, {bool some = false}) =>
      _reading = _reading.then((_) async {
        if (!_vitalsOpen) return;
        try {
          final at = _now();
          // One that never answers must not hold up every later one.
          final items = await read().timeout(const Duration(minutes: 2));
          if (!_vitalsOpen || hsDay(at) != hsDay(_now())) return;
          await vitals.addAll(items, today: hsDay(at), some: some);
        } catch (_) {
          // Unreadable now; the next check tries again.
        }
      });
  Future<void> _reading = Future.value();

  /// A new weigh-in for the desk deck and the widget, between two sends of the
  /// rest. Nothing goes out when there is none; one that could not be sent is
  /// tried again here.
  Future<void> sendWeighIn() async {
    final read = _bodySource;
    if (read == null || !_opened || !_vitalsOpen) return;
    await _queueVitals(read, some: true);
    if (!_vitalsOpen || !vitals.waitsFor(const {'weight_kg', 'body_fat_pct'})) {
      return;
    }
    final before = vitals.accepted;
    await vitals.flush();
    if (vitals.accepted == before || !_vitalsOpen) return;
    try {
      await tiles?.refresh();
    } catch (_) {
      // The widget keeps what it has.
    }
  }

  /// Today's score, as Today works it out, and anything still waiting.
  Future<void> _sendProgress() async {
    final read = _progress;
    if (read == null || !linked) return;
    try {
      final at = _now();
      final series = await read();
      // A failed read would send a null over a good number. A read across
      // midnight would file the new day's numbers under yesterday.
      if (series != null && series.failed.isEmpty && hsDay(at) == hsDay(_now())) {
        await scores.add(hsDay(at), hsProgressAt(series, 0), at);
      }
    } catch (_) {
      // Unreadable now; the next collect tries again.
    }
    await scores.flush();
  }

  Future<OverlayReply?> _post(String path, Map<String, Object?> body) async {
    try {
      return await transport.send(OverlayRequest(
        method: 'POST',
        path: path,
        headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode(body),
      ));
    } on OverlayNetworkError {
      return null;
    }
  }

  Future<void> _guard(Future<void> Function() work) async {
    if (busy) return;
    busy = true;
    problem = null;
    notifyListeners();
    try {
      await work();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// `POST /v1/enrol/start`. The caller opens [HsEnrolment.link].
  Future<void> startLink() => _guard(() async {
        final r = await _post('v1/enrol/start', const {'app': 'health'});
        final j = r != null && r.ok ? r.json : null;
        final links = j is Map ? j['links'] : null;
        final link = links is Map ? Uri.tryParse('${links['telegram']}') : null;
        if (j is Map && j['nonce'] is String && j['poll_secret'] is String && link != null && const {'https', 'tg'}.contains(link.scheme)) {
          enrolment = HsEnrolment(j['nonce'] as String, j['poll_secret'] as String, link);
        } else if (r?.status == 422) {
          // A server from before this app refuses `{"app":"health"}`.
          problem = 'Your server needs an update. Try again later';
        } else {
          problem = 'Could not start. Check the connection and try again.';
        }
      });

  /// `POST /v1/enrol/confirm` with the code the bot sent, then switches the
  /// overlay on.
  Future<void> confirm(String code) => _guard(() async {
        final e = enrolment;
        if (e == null) return;
        final r = await _post('v1/enrol/confirm',
            {'nonce': e.nonce, 'poll_secret': e.pollSecret, 'code': code.trim()});
        final j = r != null && r.ok ? r.json : null;
        final token = j is Map ? j['token'] : null;
        if (token is! String || token.isEmpty) {
          problem = switch (r?.status) {
            403 => 'Wrong code.',
            410 => 'That link expired. Start again.',
            _ => 'Not linked yet. Tap Start in Telegram, then enter the code.',
          };
          if (r?.status == 410) enrolment = null;
          return;
        }
        await tokens.write(token);
        _token = token;
        enrolment = null;
        await _setServerKept(false);
        await _turnOn();
        await refreshVitalsHistory();
        try {
          await workouts?.begin();
          await collector?.begin();
          // Today goes at once; earlier nights wait for the answer.
          await _sendUploads();
        } catch (_) {}
      });

  Future<void> retryOn() => _guard(_turnOn);

  /// Ends the link (`POST /v1/devices/self/revoke`): the server keeps every
  /// row and takes nothing more from this phone, which forgets the link and
  /// its overlay copy. Linking again never backfills.
  ///
  /// Answers still waiting go first; while one cannot, the link stays, or it
  /// would be lost.
  Future<void> switchOff() => _guard(() async {
        if (_token == null) return;
        if (!_filesRead) {
          problem = 'Still starting. Try again in a moment.';
          return;
        }
        var withdrawn = workouts == null;
        for (final step in <Future<void> Function()>[
          () => controller.loaded ? controller.flush() : controller.open(),
          flushHabits,
          () async => workouts?.collect(uploads, _tombstone),
          uploads.flush,
          () async => withdrawn = await workouts?.withdraw(uploads, _tombstone) ?? true,
          () async => vitals.pendingDelete ? vitals.flush() : null,
          // The check-in may have gone off in Run Supreme since: then nothing
          // that waits can be sent, and waiting for it would never end.
          () async => controller.hasPending || !habitQueue.isEmpty ? controller.refresh() : null,
        ]) {
          if (_token == null) break;
          try {
            await step();
          } catch (_) {
            // One that fails must not keep the others from running.
          }
        }
        if (_token == null) {
          // Refused meanwhile, so already unlinked. The rows are still there.
          await _setServerKept(true);
          return;
        }
        if (!controller.serverOff && (controller.hasPending || !habitQueue.isEmpty)) {
          problem = 'Still on: an answer has not reached your server yet. Try again.';
          return;
        }
        if (vitals.pendingDelete) {
          problem = 'Still on: the desk deck figures are not off your server yet. Try again.';
          return;
        }
        if (!withdrawn) {
          problem = 'Still on: a workout you took back is not off your server yet. Try again.';
          return;
        }
        switch (await _stopped(() => _ask('POST', '/v1/devices/self/revoke'))) {
          case HsServerDelete.done || HsServerDelete.unauthorized:
            try {
              await _unlink();
              await _setServerKept(true);
            } finally {
              _startQueues();
            }
          case HsServerDelete.unreachable:
            problem = 'Could not switch off. Nothing has changed. Try again.';
        }
      });

  /// True from a switch-off until the next link or delete: what this app sent
  /// is still on the server, and this phone can no longer delete it.
  bool serverKept = false;
  late final File? _keptFile;

  Future<void> _setServerKept(bool kept) async {
    serverKept = kept;
    notifyListeners();
    final f = _keptFile;
    if (f == null) return;
    try {
      kept ? await f.writeAsString('1') : await hsDelete(f);
    } on FileSystemException {
      // Only the reminder is lost, or was never written.
    }
  }

  /// Removes the hub's own rows from the server (`DELETE /v1/overlay/app`),
  /// then forgets the link and local data. Linking again never backfills.
  ///
  /// Only the server's own "ok" counts. A 404 can be a proxy or a missing
  /// route, and forgetting the token on one would strand the rows.
  Future<void> deleteFromServer() => _guard(() async {
        if (_token == null) return;
        switch (await deleteServerRows()) {
          case HsServerDelete.done:
            try {
              await _unlink();
              await _setServerKept(false);
            } finally {
              _startQueues();
            }
          case HsServerDelete.unauthorized:
            await _unlink();
            await _setServerKept(true);
            problem = 'Unlinked, but what this app sent may still be on the server. '
                'Link again, then delete it.';
          case HsServerDelete.unreachable:
            problem = 'Could not delete it. Nothing was removed. Try again.';
        }
      });

  /// The one server delete the hub makes. Only the server's own "ok" is
  /// [HsServerDelete.done].
  Future<HsServerDelete> deleteServerRows() =>
      _stopped(() => _ask('DELETE', '/v1/overlay/app'));

  void _startQueues() {
    uploads.start();
    scores.start();
    habitQueue.start();
    vitals.start();
  }

  Future<HsServerDelete> _stopped(Future<HsServerDelete> Function() call) async {
    final linkedBefore = _token != null;
    // An upload still in the air could land after the delete. They stay
    // stopped after a "done", until the caller has unlinked.
    await uploads.stop();
    await scores.stop();
    await habitQueue.stop();
    await vitals.stop();
    // One of those uploads may have been refused, which unlinks.
    var done = false;
    try {
      final result = linkedBefore && _token == null
          ? HsServerDelete.unauthorized
          : await call();
      done = result == HsServerDelete.done;
      return result;
    } finally {
      if (!done) _startQueues();
    }
  }

  Future<HsServerDelete> _ask(String method, String path) async {
    final bearer = _token;
    if (bearer == null) return HsServerDelete.unreachable;
    final OverlayReply reply;
    try {
      reply = await transport.send(OverlayRequest(
        method: method,
        path: path,
        headers: {'Authorization': 'Bearer $bearer', 'Accept': 'application/json'},
      ));
    } on OverlayNetworkError {
      return HsServerDelete.unreachable;
    }
    if (reply.status == 401) return HsServerDelete.unauthorized;
    final j = reply.status == 200 ? reply.json : null;
    return j is Map && j['status'] == 'ok'
        ? HsServerDelete.done
        : HsServerDelete.unreachable;
  }

  Future<OverlayReply?> _authed(String method, String path, [Map<String, Object?>? body]) async {
    final bearer = _token;
    if (bearer == null) return null;
    final OverlayReply reply;
    try {
      reply = await transport.send(OverlayRequest(
        method: method,
        path: path,
        headers: {
          'Authorization': 'Bearer $bearer',
          'Accept': 'application/json',
          if (body != null) 'Content-Type': 'application/json',
        },
        body: body == null ? null : jsonEncode(body),
      ));
    } on OverlayNetworkError {
      return null;
    }
    if (reply.status == 401 && bearer == _token) await _unlink();
    return reply;
  }

  /// Sessions for the local days [from]..[to]; null when they cannot be read.
  Future<List<HsSession>?> activities(DateTime from, DateTime to) async {
    final r = await _authed('GET', hsActivitiesPath(from, to));
    return r != null && r.ok ? hsParseActivities(r.json) : null;
  }

  /// The fixed days as the server has them now; null when they cannot be read,
  /// and then they must not be saved either.
  Future<List<HsFixedDay>?> fixedDays() async {
    final r = await _authed('GET', '/v1/overlay');
    return r != null && r.ok ? hsFixedDays(r.json) : null;
  }

  /// Replaces ALL fixed days. [days] must come from [fixedDays].
  Future<bool> saveFixedDays(List<HsFixedDay> days) async {
    final r = await _authed('PUT', '/v1/overlay/fixed-slots', {
      'slots': [for (final d in days) d.toJson()],
    });
    final j = r != null && r.ok ? r.json : null;
    if (j is! Map || j['status'] != 'ok') return false;
    await controller.resume();
    notifyListeners();
    return true;
  }

  /// "No" to "Did you play?". Not queued: the question stays until it arrived.
  Future<bool> slotMissed(String slotId) async {
    final r = await _authed('PUT', '/v1/overlay/slot-missed', {'slot_id': slotId, 'missed': true});
    final j = r != null && r.ok ? r.json : null;
    if (j is! Map || j['status'] != 'applied') return false;
    await controller.resume();
    notifyListeners();
    return true;
  }

  /// Sends what is queued.
  Future<void> flushActivities() async {
    await uploads.flush();
    // A flush already running may have started before this was queued.
    await uploads.flush();
    notifyListeners();
  }

  /// Dropped from the queue, and tombstoned on the server in case it arrived.
  Future<bool> deleteActivity(String opId) async {
    // Written down first: a failed delete is retried on the next collect.
    await workouts?.tombstone(opId);
    final gone = await _tombstone(opId) ?? false;
    if (gone) await workouts?.tombstoned(opId);
    return gone;
  }

  /// 404: the check-in is off in Run Supreme and the server does not hold it
  /// (one it holds is deleted whatever is off, see its OVERLAY_API.md).
  Future<bool?> _tombstone(String opId) async {
    await uploads.dropActivity(opId);
    final r = await _authed('DELETE', '/v1/overlay/activities/${Uri.encodeComponent(opId)}');
    return r?.status == 404 ? null : r != null && r.ok;
  }

  /// "Delete everything": forgets the token and every local copy on the phone.
  /// The server copy is deleted first, by `hsDeleteServerCopy`.
  Future<void> forget() async {
    enrolment = null;
    problem = null;
    await uploads.stop();
    await scores.stop();
    await habitQueue.stop();
    await vitals.stop();
    await _unlink();
    await _setServerKept(false);
    _startQueues();
  }

  Future<void> _turnOn() async {
    controller.enabled = true;
    final o = await controller.turnOn();
    if (o != OverlayOutcome.ok) {
      problem = o == OverlayOutcome.off
          ? 'The server does not have this switched on for you.'
          : 'Linked, but could not turn it on. Try again.';
    }
  }

  Future<void> _unlink() async {
    _token = null;
    vitalsBodyAllowed = _vitalsBodyPermissionStatus == null;
    vitalsHistory = HsHealthHistoryStatus.unavailable;
    sports.clear();
    controller.enabled = false;
    // The token first: if a file delete fails, the link must not come back.
    await tokens.delete();
    for (final clear in [
      controller.clearLocal,
      uploads.clear,
      scores.clear,
      vitals.clear,
      () async => collector?.reset(),
      () async => workouts?.reset(),
      () async => tiles?.clear(),
      _clearSources,
      _clearHabitScore,
    ]) {
      try {
        await clear();
      } on FileSystemException {
        // The rest still goes.
      }
    }
    await hsForgetKnown();
    notifyListeners();
  }
}

class _SourceTap implements OverlayTransport {
  _SourceTap(this.inner, this.token, this.posts, this.onSources);
  final OverlayTransport inner;
  final String? Function() token;

  /// Read before the request leaves, to tell which answers crossed.
  final int Function() posts;
  final Future<void> Function(Map reply, String? computedOn, Map<String, String>, int posts) onSources;

  @override
  Future<OverlayReply> send(OverlayRequest request) async {
    final before = posts();
    final reply = await inner.send(request);
    final j = request.method == 'GET' && reply.ok ? reply.json : null;
    // Only a reply the controller will accept, for the link that is still on:
    // one landing after an unlink must not write the file back.
    final bearer = token();
    if (j is! Map || j['v'] != 1 || bearer == null ||
        request.headers['Authorization'] != 'Bearer $bearer') {
      return reply;
    }
    final age = j['health_age'];
    final factors = age is Map ? age['factors'] : null;
    final on = age is Map ? age['computed_on'] : null;
    await onSources(j, on is String ? on : null, {
      if (factors is List)
        for (final f in factors)
          if (f is Map && f['key'] is String) ...{
            if (f['source'] is String) f['key'] as String: f['source'] as String,
            // The date of the VO2 figure used; kept beside the sources.
            if (f['key'] == 'vo2' && f['vo2_as_of'] is String)
              kHsVo2AsOf: f['vo2_as_of'] as String,
          },
    }, before);
    return reply;
  }
}
