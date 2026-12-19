// Edge's detector knows only its own sessions. Before it asks about a bout,
// look at what Run and Gym already recorded.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'activity_changed.dart';
import 'overlay_host.dart';
import 'run_strain.dart';
import 'sibling_index.dart';
import 'sibling_signal.dart';
import 'session_synthesis_push.dart' show HsSynthesisPush, kHsSynthesisPushPref;
import 'sibling_strain_push.dart' show kHsStrainPushPref;
import 'timeline.dart';
import 'token_store.dart';

/// Epoch seconds.
typedef HsSpan = ({int start, int end});

/// A session Run or Gym sent to the server; [app] is 'run' or 'gym'. [strain]
/// is the server's, the figure the Activity list adds up.
typedef HsRecorded = ({int start, int end, String app, double? strain, bool estimated});

/// The last good server answer, without asking again.
Future<List<HsRecorded>> hsCachedSessions() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return [
      for (final p in jsonDecode(prefs.getString(kHsKnownPref) ?? '[]') as List)
        (
          start: (p as List)[0] as int,
          end: p[1] as int,
          app: p[2] as String,
          strain: p.length > 3 ? (p[3] as num?)?.toDouble() : null,
          estimated: p.length > 4 && p[4] == true,
        ),
    ];
  } catch (_) {
    return const [];
  }
}

/// How long a bout waits for Run Supreme to report before it is asked about.
const int kHsHoldSec = 30 * 60;

/// At least half the bout, and five minutes, inside recorded sessions. Measured
/// against the BOUT: a run followed by a long game stays a question.
bool hsAlreadyRecorded(int start, int end, List<HsSpan> known) {
  final shared = _shared(start, end, known);
  return shared >= 300 && shared * 2 >= end - start;
}

/// Whether the list already shows this session, however short: no 5-min floor.
bool hsAlreadyListed(int start, int end, List<HsSpan> rows) =>
    _shared(start, end, rows) * 2 >= end - start;

/// Seconds of [start]..[end] inside [known], counted once.
int _shared(int start, int end, List<HsSpan> known) {
  final cut = [
    for (final k in known)
      if (k.start < end && k.end > start) (start: math.max(k.start, start), end: math.min(k.end, end)),
  ]..sort((a, b) => a.start.compareTo(b.start));
  var shared = 0, until = start;
  for (final c in cut) {
    shared += math.max(0, c.end - math.max(c.start, until));
    until = math.max(until, c.end);
  }
  return shared;
}

/// Accepted copies the user chose to keep beside the recorded session.
Future<Set<String>> hsKeptDoubles() async =>
    {...?(await SharedPreferences.getInstance()).getStringList(kHsKeptPref)};

/// [listed]: the ids still on screen; older choices are dropped with this write.
Future<void> hsKeepBoth(String id, {Set<String>? listed}) async {
  final kept = await hsKeptDoubles();
  if (listed != null) kept.retainAll(listed);
  await (await SharedPreferences.getInstance())
      .setStringList(kHsKeptPref, {...kept, id}.toList());
}

/// Everything cached about Run and Gym: goes with the link and with a reset.
/// Call after the token is deleted. Never throws.
Future<void> hsForgetKnown() async {
  HsStoredGate._seen = null;
  // A derive-time pass waiting on its timer must not outlive the wipe.
  HsSynthesisPush.cancelPending();
  try {
    final prefs = await SharedPreferences.getInstance();
    for (final k in const [kHsKnownPref, kHsKnownAtPref, kHsHeldPref, kHsRunStrainPref, kHsStrainPushPref, kHsSynthesisPushPref]) {
      await prefs.remove(k);
    }
  } catch (_) {}
}

abstract class HsDetectionGate {
  /// The sessions Run and Gym recorded; null when neither is connected, so
  /// nothing is held or hidden. A screen passes [wait] false and is never
  /// kept long by the network.
  Future<List<HsSpan>?> known(DatabaseExecutor db, {bool wait = false});

  /// Server sessions the Activity list may show.
  Future<List<HsRecorded>> sessions();

  /// Bouts held back from a notification, to be announced when the hold ends.
  Future<Set<String>> heldIds();
  Future<void> setHeldIds(Set<String> ids);
}

const String kHsKnownPref = 'hs_known_sessions';
const String kHsKnownAtPref = 'hs_known_at';
const String kHsHeldPref = 'hs_held_bouts';
const String kHsKeptPref = 'hs_kept_doubles';

/// Server runs (cached, so a background pass and an offline phone still have
/// them) plus the Run and Gym workouts already imported from Health Connect.
class HsStoredGate implements HsDetectionGate {
  const HsStoredGate({this.tokens = const HsSecureTokenStore(), this.transport, this.now = DateTime.now});
  final HsTokenStore tokens;
  final OverlayTransport? transport;
  final DateTime Function() now;

  static HsTransport? _http;

  /// Told when the cached server runs really changed, so Run's and Gym's windows
  /// are reconciled with them. Set by HsSiblingSync.
  static void Function()? onServerRuns;

  /// Told when a drain inside [known] brought new reports, so the sync does its
  /// after-work (tell the pages, read Health Connect) that the drain consumed.
  static void Function()? onSignals;

  /// The last token read, kept a minute: a badge refresh must not wait on the
  /// Keystore each time.
  static ({HsTokenStore store, String token, DateTime at})? _seen;

  /// [failed]: it could not be read, which is not the same as no link.
  Future<({String? token, bool failed})> _link() async {
    final seen = _seen;
    if (seen != null &&
        identical(seen.store, tokens) &&
        now().difference(seen.at).abs() < const Duration(minutes: 1)) {
      return (token: seen.token, failed: false);
    }
    try {
      // The Keystore can hang on some phones; a list must not.
      final token = await tokens.read().timeout(const Duration(seconds: 3));
      _seen = token == null ? null : (store: tokens, token: token, at: now());
      return (token: token, failed: false);
    } catch (_) {
      return (token: null, failed: true);
    }
  }

  /// Unreadable (a locked phone), but linked before: the cache stands. Only a
  /// saved answer counts: it is written after the still-linked check, while the
  /// asked-at time can land after an unlink.
  Future<bool> _wasLinked() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.containsKey(kHsKnownPref);
  }

  @override
  Future<List<HsSpan>?> known(DatabaseExecutor db, {bool wait = false}) async {
    final link = await _link();
    // A report Run or Gym queued while HS was closed or in the background is
    // written first: a band sync that derives a bout asks here (wait) before it
    // prompts. A screen read does not drain; the foreground sync has.
    if (wait && await hsDrainSiblingSignals(db) > 0) onSignals?.call();
    final token = link.token;
    final server = token != null
        ? await _server(token, wait)
        : link.failed && await _wasLinked()
            ? await hsCachedSessions()
            : null;
    // One list of windows for every source, less what a deleted report accounts
    // for: the phone's own report is read straight from the database and never
    // waits on the two-minute server throttle. An open session counts up to now.
    final windows = await HsSiblingIndex.all(db,
        serverRuns: server ?? const [], nowSec: now().millisecondsSinceEpoch ~/ 1000);
    if (server == null && windows.isEmpty) return null;
    return HsSiblingIndex.spans(windows);
  }

  @override
  Future<List<HsRecorded>> sessions() async {
    final link = await _link();
    return link.token != null || link.failed ? hsCachedSessions() : const [];
  }

  /// Asked at most every two minutes; the last good answer is kept.
  Future<List<HsRecorded>> _server(String token, bool wait) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final at = prefs.getInt(kHsKnownAtPref) ?? 0, nowMs = now().millisecondsSinceEpoch;
    if (nowMs - at >= 120000 || nowMs < at) {
      await prefs.setInt(kHsKnownAtPref, nowMs);
      final fetch = _fetch(token, prefs);
      // A slow answer still lands in the cache for the next look.
      await (wait ? fetch : fetch.timeout(const Duration(milliseconds: 1500), onTimeout: () {}));
    }
    return hsCachedSessions();
  }

  /// The 31 days the Activity list shows. Never throws.
  Future<void> _fetch(String token, SharedPreferences prefs) async {
    try {
      final today = now();
      final reply = await (transport ?? (_http ??= HsTransport()))
          .send(OverlayRequest(
            method: 'GET',
            path: hsActivitiesPath(DateTime(today.year, today.month, today.day - 31), today),
            headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'},
          ))
          .timeout(const Duration(seconds: 6));
      final sessions = reply.ok ? hsParseActivities(reply.json) : null;
      // Unlinked while it was in flight: nothing is written back.
      if (sessions == null || await tokens.read() != token) return;
      final was = prefs.getString(kHsKnownPref);
      final list = jsonEncode([
          for (final s in sessions)
            if (s.from == HsFrom.run || s.from == HsFrom.gym)
              [
                s.start.millisecondsSinceEpoch ~/ 1000,
                s.end.millisecondsSinceEpoch ~/ 1000,
                s.from == HsFrom.run ? 'run' : 'gym',
                s.strain,
                s.estimated,
              ],
      ]);
      await prefs.setString(kHsKnownPref, list);
      // A page that read before this answer reads again. Never on the same
      // answer: that read would ask, be told the same, and go round for ever.
      if (list != (was ?? '[]')) {
        hsActivityChanged.value++;
        onServerRuns?.call();
      }
    } catch (_) {
      // Offline: the cache stands.
    }
  }

  @override
  Future<Set<String>> heldIds() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return {...?prefs.getStringList(kHsHeldPref)};
  }

  @override
  Future<void> setHeldIds(Set<String> ids) async =>
      (await SharedPreferences.getInstance()).setStringList(kHsHeldPref, ids.toList());
}
