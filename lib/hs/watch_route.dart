// A watch session's GPS route, read from Health Connect after the system's own
// one-route consent. It is location data: kept in files of its own on this
// phone, not in Edge's database (which is exported whole), not backed up (the
// app excludes everything), never sent.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'route.dart';

const MethodChannel kHsRouteChannel = MethodChannel('hs/route');

/// Known from startup, so "Delete everything" can remove it without waiting.
Directory? hsRouteRoot;

Future<Directory> hsRouteDir() async => hsRouteRoot ??= Directory(
  '${(await getApplicationSupportDirectory()).path}/hs_routes',
);

/// "Delete everything" only.
void hsDeleteRoutes() {
  try {
    final dir = hsRouteRoot;
    if (dir != null && dir.existsSync()) dir.deleteSync(recursive: true);
  } catch (_) {}
}

class HsWatchRoutes {
  HsWatchRoutes(this.dir, {required this.imports});
  final Directory dir;

  /// Every row of Edge's `imported_workout` (uuid, start_ts, end_ts).
  final Future<List<Map<String, dynamic>>> Function() imports;

  File _file(String uuid) =>
      File('${dir.path}/${base64Url.encode(utf8.encode(uuid))}.json');

  /// A route (or a refusal) goes once its imported workout has gone: checked at
  /// app start and when a session is opened.
  Future<List<Map<String, dynamic>>> prune() async {
    final rows = await imports(); // a failed read throws, and deletes nothing
    if (await dir.exists()) {
      final keep = {for (final r in rows) _file('${r['uuid']}').path};
      await for (final f in dir.list()) {
        if (f is File && !keep.contains(f.path)) await f.delete();
      }
    }
    return rows;
  }

  /// Watch workouts covering at least half of [from, to) (seconds), most first.
  Future<List<String>> _matching(int from, int to) async {
    final found = <(int, String)>[];
    for (final r in await prune()) {
      final a = r['start_ts'], b = r['end_ts'];
      if (a is! int || b is! int) continue;
      final shared = (b < to ? b : to) - (a > from ? a : from);
      if (shared >= (to - from) ~/ 2) found.add((shared, '${r['uuid']}'));
    }
    found.sort((x, y) => y.$1.compareTo(x.$1));
    return [for (final f in found) f.$2];
  }

  /// The watch route for [from, to). Empty when there is none; null when it was
  /// not shared. Asks for consent once, and only while [mayAsk] (the session is
  /// still on screen).
  Future<List<HsFix>?> forSession(
    int from,
    int to, {
    bool Function()? mayAsk,
  }) async {
    try {
      // The same game can arrive from two apps, only one of them with a route.
      for (final uuid in await _matching(from, to)) {
        final file = _file(uuid);
        if (await file.exists()) {
          final saved = jsonDecode(await file.readAsString()) as Map;
          return saved['declined'] == true ? null : _fixes(saved['points']);
        }
        var reply = await kHsRouteChannel.invokeMapMethod<String, Object?>(
          'read',
          {'id': uuid},
        );
        if (reply?['state'] == 'consent') {
          if (mayAsk != null && !mayAsk()) return const [];
          reply = await kHsRouteChannel.invokeMapMethod<String, Object?>(
            'ask',
            {'id': uuid},
          );
        }
        switch (reply?['state']) {
          case 'data':
            await _save(file, {'points': reply!['points']});
            return _fixes(reply['points']);
          case 'declined':
            await _save(file, {'declined': true}); // not asked again by itself
            return null;
          case 'none':
            continue;
          default:
            return const []; // could not be read or asked: try next time
        }
      }
    } catch (_) {}
    return const [];
  }

  /// The user asks to be asked again.
  Future<void> forgetRefusal(int from, int to) async {
    for (final uuid in await _matching(from, to)) {
      final file = _file(uuid);
      if (await file.exists() &&
          (jsonDecode(await file.readAsString()) as Map)['declined'] == true) {
        await file.delete();
      }
    }
  }

  Future<void> _save(File file, Map<String, Object?> value) async {
    await dir.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(value), flush: true);
    await tmp.rename(file.path);
  }

  /// `[ms, lat, lng, accuracy?]` rows, bad ones dropped, in time order.
  static List<HsFix> _fixes(Object? points) {
    final out = <HsFix>[];
    for (final p in points is List ? points : const []) {
      if (p is! List || p.length < 4) continue;
      final ms = p[0], lat = p[1], lng = p[2], accuracy = p[3];
      if (ms is! int || lat is! num || lng is! num) continue;
      if (!(lat.abs() <= 90 && lng.abs() <= 180)) continue;
      out.add((
        ms: ms,
        lat: lat.toDouble(),
        lng: lng.toDouble(),
        accuracy: accuracy is num ? accuracy.toDouble() : null,
      ));
    }
    return out..sort((a, b) => a.ms.compareTo(b.ms));
  }
}
