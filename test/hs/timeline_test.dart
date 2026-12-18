import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/launch.dart';
import 'package:openstrap_edge/hs/timeline.dart';

class _Launcher implements HsLauncher {
  _Launcher(this.installed);
  final Set<String> installed;
  final List<String> opened = [], stores = [];
  @override
  Future<bool> openApp(String p) async {
    if (!installed.contains(p)) return false;
    opened.add(p);
    return true;
  }

  @override
  Future<bool> openStore(String p) async {
    stores.add(p);
    return true;
  }
}

Map<String, dynamic> _row(String start, String end, {String status = 'done'}) => {
      'status': status,
      'start_ts': DateTime.parse(start).millisecondsSinceEpoch ~/ 1000,
      'end_ts': DateTime.parse(end).millisecondsSinceEpoch ~/ 1000,
      'type': 'running',
      'strain': 9.5,
    };

void main() {
  // The server's own contract fixture (run-solo companion-server).
  final reply = jsonDecode(File('test/hs/overlay_activities_reply.json').readAsStringSync());

  test('the contract fixture parses', () {
    final s = hsParseActivities(reply)!;
    expect(s, hasLength(4));
    expect(s.map((e) => e.from), [HsFrom.run, HsFrom.manual, HsFrom.strapAuto, HsFrom.slot]);
    expect(s.last.slotId, 'fx-prac-20261124');
    expect(s.last.avgHr, 128);
    expect(s.first.opId, isNull);
    expect(hsParseActivities({'v': 2, 'sessions': []}), isNull);
  });

  test('a strap session shows only where nothing else covers it', () {
    final server = hsParseActivities(reply)!;
    final covered = hsStrapSession(_row('2026-11-24T07:10:00Z', '2026-11-24T07:50:00Z'))!;
    final alone = hsStrapSession(_row('2026-11-20T07:00:00Z', '2026-11-20T08:00:00Z'))!;
    final merged = hsMergeTimeline(server: server, pending: [], strap: [covered, alone]);
    expect(merged, hasLength(5));
    expect(merged.where((s) => s.from == HsFrom.strap).single.kind, 'run');
    expect(merged.first.start.isAfter(merged.last.start), isTrue);
  });

  test('a queued add shows until the server returns it', () {
    final server = hsParseActivities(reply)!;
    final same = hsPendingSession({
      'op_id': 'op-fixture2', 'start': '2026-11-23T08:00:00Z', 'end': '2026-11-23T08:45:00Z',
      'kind': 'walk', 'source': 'manual',
    })!;
    final fresh = hsPendingSession({
      'op_id': 'new', 'start': '2026-11-21T08:00:00Z', 'end': '2026-11-21T08:45:00Z',
      'kind': 'walk', 'source': 'manual',
    })!;
    final merged = hsMergeTimeline(server: server, pending: [same, fresh], strap: []);
    expect(merged, hasLength(5));
    expect(merged.where((s) => s.pending).single.opId, 'new');
  });

  test('a live or broken strap row is not shown', () {
    expect(hsStrapSession(_row('2026-11-20T07:00:00Z', '2026-11-20T08:00:00Z', status: 'live')), isNull);
    expect(hsStrapSession({'status': 'done', 'start_ts': 100, 'end_ts': null}), isNull);
  });

  test('launch: the installed app opens; otherwise the store page', () async {
    final has = _Launcher({'app.runsupreme'});
    expect(await hsOpenSibling(kHsRunPackages, has), isTrue);
    expect(has.opened, ['app.runsupreme']);
    expect(has.stores, isEmpty);
    final none = _Launcher({});
    await hsOpenSibling(kHsGymPackages, none);
    expect(none.stores, ['app.gymsupreme']);
  });

  test('every launch package is declared in the manifest queries', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    for (final p in [...kHsRunPackages, ...kHsGymPackages]) {
      expect(manifest, contains('<package android:name="$p" />'));
    }
  });

  group('kept workouts', () {
    HsSession at(HsFrom from, {int h = 9, int mins = 60}) => HsSession(
        start: DateTime(2026, 12, 18, h), end: DateTime(2026, 12, 18, h).add(Duration(minutes: mins)), kind: 'run', from: from);

    test('a live recording yields to its own server copy, and a Run report does not hide it', () {
      final copy = hsMergeTimeline(server: [at(HsFrom.manual)], pending: const [], strap: const [], kept: [at(HsFrom.strap)]);
      expect(copy.map((s) => s.from), [HsFrom.manual]);
      final over = hsMergeTimeline(server: [at(HsFrom.run)], pending: const [], strap: const [], kept: [at(HsFrom.strap)]);
      expect(over.map((s) => s.from).toSet(), {HsFrom.run, HsFrom.strap});
    });

    test('a kept workout still covers a watch import of the same time', () {
      final out = hsMergeTimeline(
          server: const [], pending: const [], strap: const [], kept: [at(HsFrom.strap)], watch: [at(HsFrom.watch)]);
      expect(out.map((s) => s.from), [HsFrom.strap]);
    });
  });
}
