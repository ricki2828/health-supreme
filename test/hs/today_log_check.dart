// Run WITHOUT --dart-define=HS_CLOUD_FEATURES: this is the build that ships.
// No _test suffix, so the shards (which turn the flag on) do not pick it up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs_flags.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

class _Repo extends LocalRepository {
  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(
    String date,
  ) async => {};

  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => kJournalFields;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'hs_today_log_check.db';
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDownAll(LocalDb.close);

  testWidgets('the shipped build draws Today\'s log by default', (t) async {
    expect(kHsDarkOnly, isTrue, reason: 'run this file without the cloud flag');
    t.view.physicalSize = const Size(720, 1600);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    app.repo = _Repo();
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const WellnessScreen(),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('HOW ARE YOU?'), findsOneWidget);
    expect(find.byType(SubTabs), findsNothing);
    expect(find.byKey(const Key('hs-log-note')), findsOneWidget);
  });
}
