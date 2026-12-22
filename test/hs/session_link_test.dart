// healthsupreme://session/{id}: the session Run or Gym means, from what the
// phone was told and the band's own heart rate. Synthetic data only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/match.dart';
import 'package:openstrap_edge/hs/route.dart';
import 'package:openstrap_edge/hs/session_detail.dart';
import 'package:openstrap_edge/hs/session_link.dart';
import 'package:openstrap_edge/hs/session_screen.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _start = 1766090000, _end = _start + 1800;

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
    Future<void> put(String id, {String app = 'gym', int? end = _end, int deleted = 0}) => db.insert('sibling_session',
        {'id': id, 'app': app, 'start_ts': _start, 'end_ts': end, 'deleted': deleted, 'sent_at': _end});

    test('a finished one is found with its app and times', () async {
      await put('gym-0001-abcd');
      expect(await hsReportedSession(db, 'gym-0001-abcd'), (app: 'gym', start: _start, end: _end));
    });
    test('unknown, still running and deleted ones are not', () async {
      await put('running-1', end: null);
      await put('deleted-1', deleted: 1);
      expect(await hsReportedSession(db, 'nobody-knows'), isNull);
      expect(await hsReportedSession(db, 'running-1'), isNull);
      expect(await hsReportedSession(db, 'deleted-1'), isNull);
    });
  });

  group('what it shows', () {
    const gym = (app: 'gym', start: _start, end: _end);
    test('the band heart rate and strain, asking for no permission', () async {
      final data = _Data();
      final d = (await hsLoadReportedSession(data, gym, const [], (_, _) async => (strain: 9.4, covered: 1.0, after: true)))!;
      expect([d.kind, d.recordedBy, d.figures.strain, d.figures.avg, d.fromWatch], ['gym', 'Gym Supreme', 9.4, 140, false]);
      expect([data.asked, data.storeReads, data.routeReads], [0, 0, 0]);
    });
    test('strain follows the rule for what the apps are sent', () async {
      Future<HsSessionDetail> at(double covered) async =>
          (await hsLoadReportedSession(_Data(), gym, const [], (_, _) async => (strain: 9.4, covered: covered, after: true)))!;
      expect((await at(0.79)).figures.strain, isNull);
      final part = await at(0.9);
      expect([part.figures.strain, part.strainApprox], [9.4, true]);
      expect((await at(0.96)).strainApprox, isFalse);
    });
    test("Health Connect's copy of the session is not an earlier one", () async {
      final d = (await hsLoadReportedSession(
        _Data(),
        gym,
        const [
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
          _Data(), (app: 'run', start: _start, end: _end), const [], (_, _) async => (strain: 12.34, covered: 0.9, after: true));
      await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: HsSessionScreen(load: (_) async => d)));
      await t.pumpAndSettle();
      expect(find.text('~12.3'), findsOneWidget);
      expect(find.textContaining('Recorded in Run Supreme'), findsOneWidget);
      expect(find.textContaining('Imported from another app'), findsNothing);
      expect(find.text('Share the watch route'), findsNothing);
    });
  });
}
