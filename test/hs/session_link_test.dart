// healthsupreme://session/{id}: the session Run or Gym means, from what the
// phone was told and the band's own heart rate. Synthetic data only.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/strain_scale.dart' show oldStrainToNew;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/hs/match.dart';
import 'package:openstrap_edge/hs/route.dart';
import 'package:openstrap_edge/hs/run_strain.dart';
import 'package:openstrap_edge/hs/session_detail.dart';
import 'package:openstrap_edge/hs/session_link.dart';
import 'package:openstrap_edge/hs/session_screen.dart';
import 'package:openstrap_edge/hs/session_synthesis_push.dart';
import 'package:openstrap_edge/hs/sibling_signal.dart';
import 'package:openstrap_edge/hs/sibling_strain_push.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Yesterday: kept figures are dropped after 32 days.
final _start = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 86400, _end = _start + 1800;

class _Data implements HsSessionData {
  _Data({this.hr = true});
  final bool hr;
  var asked = 0, storeReads = 0, routeReads = 0;
  @override
  Future<List<Map<String, dynamic>>> sessions(int from, int to) async => const [];
  @override
  Future<List<HsBeat>> beats(int from, int to) async =>
      [if (hr) for (var s = from; s < to; s++) (sec: s, hr: 140)];
  @override
  Future<Map<String, dynamic>> workout(String id) async => const {};
  @override
  Future<bool> watchAllowed() async {
    asked++;
    return false;
  }

  @override
  Future<List<HsBeat>> watchBeats(int from, int to, String source) async {
    storeReads++;
    return const [];
  }

  @override
  Future<List<HsFix>?> route(int from, int to) async {
    routeReads++;
    return null;
  }
}

void main() {
  group('which session an id means', () {
    late Database db;
    setUpAll(sqfliteFfiInit);
    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await db.execute('CREATE TABLE sibling_session (id TEXT, app TEXT, start_ts INTEGER, end_ts INTEGER, '
          'deleted INTEGER, sent_at INTEGER)');
    });
    tearDown(() => db.close());
    Future<void> put(String id, {String app = 'gym', bool running = false, int deleted = 0}) => db.insert('sibling_session',
        {'id': id, 'app': app, 'start_ts': _start, 'end_ts': running ? null : _end, 'deleted': deleted, 'sent_at': _end});

    test('a finished one is found with its app and times', () async {
      await put('gym-0001-abcd');
      expect(await hsReportedSession(db, 'gym-0001-abcd'), (app: 'gym', id: 'gym-0001-abcd', start: _start, end: _end));
    });
    test('unknown, still running and deleted ones are not', () async {
      await put('running-1', running: true);
      await put('deleted-1', deleted: 1);
      expect(await hsReportedSession(db, 'nobody-knows'), isNull);
      expect(await hsReportedSession(db, 'running-1'), isNull);
      expect(await hsReportedSession(db, 'deleted-1'), isNull);
    });
  });

  group('reports still waiting to be read', () {
    const channel = MethodChannel(kSiblingChannelName);
    const id = 'gym-0001-abcd';
    late List<Map<String, Object>> queue;
    var seq = 0;
    void waiting(String event, {int late = 0}) => queue.add({
          'seq': ++seq,
          'json': jsonEncode({
            'v': 1, 'app': 'gym', 'id': id, 'event': event, 'kind': 'gym', //
            'start_ts': _start, 'end_ts': _end, 'sent_at': _end + late,
          }),
        });
    Future<void> wipe() async {
      await LocalDb.close();
      await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    }

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.dbName = 'hs_session_link_test.db';
      queue = [];
      await wipe();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'peek') return List.of(queue);
        if (c.method == 'ack') queue.removeWhere((e) => (e['seq'] as int) <= ((c.arguments as Map)['seq'] as int));
        return null;
      });
    });
    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      await wipe();
    });

    test('a finish just tapped from opens', () async {
      expect(await hsSessionLinkScreen(id, null), isNull);
      waiting('end');
      expect(await hsSessionLinkScreen(id, null), isA<HsSessionScreen>());
    });
    test('another drain taking it first does not lose it', () async {
      waiting('end');
      final other = hsDrainSiblingSignals(await LocalDb.instance);
      expect(await hsSessionLinkScreen(id, null), isA<HsSessionScreen>());
      expect(await other, 1);
    });
    test('a waiting delete of a known session is heard first', () async {
      waiting('end');
      await hsDrainSiblingSignals(await LocalDb.instance);
      waiting('delete', late: 60);
      expect(await hsSessionLinkScreen(id, null), isNull);
    });
  });

  group('what it shows', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    final gym = (app: 'gym', id: 'gym-0001-abcd', start: _start, end: _end);
    test('the band heart rate and strain, asking for no permission', () async {
      final data = _Data();
      final d = (await hsLoadReportedSession(data, gym, const [], (_, _) async => (strain: 9.4, covered: 1.0, after: true)))!;
      expect([d.kind, d.recordedBy, d.figures.strain, d.figures.avg, d.fromWatch], ['gym', 'Gym Supreme', 9.4, 140, false]);
      expect([data.asked, data.storeReads, data.routeReads], [0, 0, 0]);
    });
    test("zones are Health's own, with no strap session to borrow from", () async {
      SharedPreferences.setMockInitialValues({
        'local_profile_json': jsonEncode({'age': 40}),
      });
      final zones = await HsSynthesisPush.appZoneLower();
      expect(zones, [90, 108, 126, 144, 162]);
      final d = (await hsLoadReportedSession(_Data(), gym, const [], (_, _) async => null, zones: zones))!;
      expect(d.figures.zoneLower, zones);
      // 30 minutes at 140.
      expect(d.figures.zoneMin, [0, 0, 30, 0, 0]);
      SharedPreferences.setMockInitialValues({});
      expect(await HsSynthesisPush.appZoneLower(), isNull);
    });
    test('strain follows the rule for what the apps are sent', () async {
      Future<HsSessionDetail> at(double covered) async {
        SharedPreferences.setMockInitialValues({});
        return (await hsLoadReportedSession(_Data(), gym, const [], (_, _) async => (strain: 9.4, covered: covered, after: true)))!;
      }
      expect((await at(0.79)).figures.strain, isNull);
      final part = await at(0.9);
      expect([part.figures.strain, part.strainApprox], [9.4, true]);
      expect((await at(0.96)).strainApprox, isFalse);
    });
    group('once the heart rate is pruned', () {
      Future<HsSessionDetail> open({HsWindowScore? now}) async =>
          (await hsLoadReportedSession(_Data(hr: false), gym, const [], (_, _) async => now))!;
      void sent({int? start, double cover = 0.97, int? v = kHsStrainPushScaleVersion}) => SharedPreferences.setMockInitialValues({
            kHsStrainPushPref: jsonEncode({
              'app.gymsupreme|gym:gym-0001-abcd': {
                's': 11.4,
                'f': true,
                'c': cover,
                'st': start ?? _start,
                'e': _end,
                'v': ?v,
              },
            }),
          });

      test('the figure the app was sent is still shown', () async {
        sent();
        expect((await open()).figures.strain, 11.4);
      });
      test('what is left of the heart rate does not replace it', () async {
        sent();
        final d = await open(now: (strain: 3.0, covered: 0.4, after: true));
        expect([d.figures.strain, d.strainApprox], [11.4, false]);
      });
      test('fuller heart rate does', () async {
        sent(cover: 0.85);
        expect((await open(now: (strain: 12.0, covered: 0.99, after: true))).figures.strain, 12.0);
      });
      test("the lists' own kept figure stands in when nothing was sent", () async {
        await open(now: (strain: 9.4, covered: 0.9, after: true));
        final d = await open();
        expect([d.figures.strain, d.strainApprox], [9.4, true]);
      });
      test('a figure for other times is not this session\'s', () async {
        sent(start: _start - 600);
        expect((await open()).figures.strain, isNull);
      });
      test('a v2 figure wins over an older-scale entry for a sibling package', () async {
        SharedPreferences.setMockInitialValues({
          kHsStrainPushPref: jsonEncode({
            'app.gymsupreme|gym:gym-0001-abcd': {'s': 10.0, 'f': true, 'c': 0.99, 'st': _start, 'e': _end},
            'app.gymsupreme.dogfood|gym:gym-0001-abcd': {'s': 14.2, 'f': true, 'c': 0.97, 'st': _start, 'e': _end, 'v': kHsStrainPushScaleVersion},
          }),
        });
        expect((await open()).figures.strain, 14.2);
      });
      test('a legacy-only sent figure is converted onto the current strain scale', () async {
        sent(v: null);
        expect((await open()).figures.strain, closeTo(oldStrainToNew(11.4), 1e-6));
      });
      test('a v2 measured figure beats a legacy-scale sent figure regardless of cover', () async {
        sent(v: 1, cover: 0.99);
        final d = await open(now: (strain: 13.8, covered: 0.85, after: true));
        expect([d.figures.strain, d.strainApprox], [13.8, true]);
      });
      Future<HsSessionDetail> openUnscored(Map<String, Object?> kept, [Map<String, Object?>? push]) async {
        SharedPreferences.setMockInitialValues({
          kHsRunStrainPref: jsonEncode({'$_start-$_end': kept}),
          if (push != null) kHsStrainPushPref: jsonEncode(push),
        });
        return (await hsLoadReportedSession(_Data(hr: false), gym, const [], (_, _) async => throw StateError('busy')))!;
      }

      test('a kept old-scale figure is converted when it cannot be scored again', () async {
        final d = await openUnscored({'s': 9.4, 'c': 0.97, 'f': true});
        expect(d.figures.strain, closeTo(oldStrainToNew(9.4), 1e-6));
      });
      test('and it does not replace the figure sent on this scale', () async {
        final d = await openUnscored(
          {'s': 9.4, 'c': 0.99, 'f': true},
          {'app.gymsupreme|gym:gym-0001-abcd': {'s': 11.4, 'f': true, 'c': 0.85, 'st': _start, 'e': _end, 'v': kHsStrainPushScaleVersion}},
        );
        expect(d.figures.strain, 11.4);
      });
      test('one unreadable entry does not hide the other package\'s, and v1 counts as old', () async {
        Map<String, Object?> e(double s, double c, Object? v) => {'s': s, 'f': true, 'c': c, 'st': _start, 'e': _end, 'v': ?v};
        SharedPreferences.setMockInitialValues({
          kHsStrainPushPref: jsonEncode({
            'app.gymsupreme|gym:gym-0001-abcd': e(10.0, 0.82, '2'),
            'app.gymsupreme.dogfood|gym:gym-0001-abcd': e(11.4, 0.97, kHsStrainPushScaleVersion),
          }),
        });
        expect((await open()).figures.strain, 11.4);
        SharedPreferences.setMockInitialValues({
          kHsStrainPushPref: jsonEncode({
            'app.gymsupreme|gym:gym-0001-abcd': e(10.0, 0.99, null),
            'app.gymsupreme.dogfood|gym:gym-0001-abcd': e(8.0, 0.82, 1),
          }),
        });
        expect((await open()).figures.strain, closeTo(oldStrainToNew(10.0), 1e-6));
      });
    });
    test("Health Connect's copy of the session is not an earlier one", () async {
      final d = (await hsLoadReportedSession(
        _Data(),
        gym,
        [
          {'uuid': 'hc-same', 'start_ts': _start + 5, 'end_ts': _end - 5, 'kind': 'weight_training', 'source': 'app.gymsupreme'},
          {'uuid': 'hc-before', 'start_ts': _start - 90000, 'end_ts': _end - 90000, 'kind': 'weight_training', 'source': 'app.gymsupreme'},
        ],
        (_, _) async => null,
      ))!;
      expect(d.earlier, hasLength(1));
    });
    testWidgets('no stored heart rate says why, and still names the app', (t) async {
      final d = await hsLoadReportedSession(_Data(hr: false), gym, const [], (_, _) async => null);
      await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: HsSessionScreen(load: (_) async => d)));
      await t.pumpAndSettle();
      expect(find.textContaining('kept for a few days only'), findsOneWidget);
      expect(find.textContaining('Recorded in Gym Supreme'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
    });
    testWidgets('the screen names the app and does not deny having strain', (t) async {
      final d = await hsLoadReportedSession(
          _Data(), (app: 'run', id: 'run-0001-abcd', start: _start, end: _end), const [], (_, _) async => (strain: 12.34, covered: 0.9, after: true));
      await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: HsSessionScreen(load: (_) async => d)));
      await t.pumpAndSettle();
      expect(find.text('~12.3'), findsOneWidget);
      expect(find.textContaining('Recorded in Run Supreme'), findsOneWidget);
      expect(find.textContaining('Imported from another app'), findsNothing);
      expect(find.text('Share the watch route'), findsNothing);
    });
  });
}
