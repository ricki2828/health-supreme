// A server that plans around other sports, for the sports and screen tests.
import 'dart:async';
import 'dart:convert';

import 'package:openstrap_edge/hs/activities.dart';
import 'package:openstrap_edge/hs/sports.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../../packages/supreme_overlay/test/fixtures.dart';

class CoachRows implements HsSessionSource {
  final List<Map<String, dynamic>> rows = [];
  bool fail = false;
  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) async => fail
      ? throw StateError('locked')
      : [for (final r in rows) if ((r['start_ts'] as int) >= from.millisecondsSinceEpoch ~/ 1000) r];
}

/// Refuses what a server with the switch off, or an older one, refuses.
class CoachServer implements OverlayTransport {
  bool coach = true, old = false, offline = false;

  /// The list of sessions cannot be read; the rest can.
  bool noList = false;

  /// A session cannot be deleted.
  bool noDelete = false;

  /// The next lists of sessions wait for this.
  Completer<void>? hold;
  Object? fixed;

  /// Extra slots of this week.
  List<Map<String, Object?>> slots = const [];
  final List<Map<String, Object?>> stored = [];
  final List<OverlayRequest> puts = [];

  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    if (offline) throw const OverlayNetworkError();
    final path = r.path.replaceFirst(RegExp('^/'), '');
    if (r.method == 'POST' && path == 'v1/overlay/activities') {
      final b = Map<String, Object?>.from(jsonDecode(r.body!) as Map);
      if (old && (b.containsKey('hard') || kHsCoachKinds.contains(b['kind']))) return const OverlayReply(422, '{}');
      if (!coach && kHsCoachKinds.contains(b['kind'])) {
        return const OverlayReply(200, '{"status":"rejected","reason":"kind"}');
      }
      stored.add(b);
      return const OverlayReply(200, '{"status":"applied"}');
    }
    if (r.method == 'DELETE' && noDelete) return const OverlayReply(503, '');
    if (r.method == 'GET' && path.startsWith('v1/overlay/activities')) {
      await hold?.future;
      return noList ? const OverlayReply(503, '') : const OverlayReply(200, '{"v":1,"sessions":[]}');
    }
    if (r.method == 'PUT') {
      puts.add(r);
      if (coach && path.endsWith('fixed-slots')) fixed = (jsonDecode(r.body!) as Map)['slots'];
      if (!coach) return const OverlayReply(200, '{"status":"rejected","reason":"off"}');
      return OverlayReply(200, jsonEncode({'status': path.endsWith('fixed-slots') ? 'ok' : 'applied'}));
    }
    return OverlayReply(200, jsonEncode({
      ...overlayJson(),
      if (slots.isNotEmpty) 'week': {'monday': '2026-11-23', 'source': 'default', 'slots': slots},
      if (coach) 'caps': {'plan_ownership': true, 'coach_sports': true},
      'fixed_slots': ?fixed,
    }));
  }
}

const kCoachDay = {
  'slot_id': 'legs', 'weekday': 0, 'time': '07:00', 'title': 'Gym', 'match': false,
  'kind': 'gym', 'hard': null, 'legs': true, 'missed': ['2026-11-23'],
};
