// Closing the targets sheet must not dispose its controllers while the sheet
// is still animating out (debug-only assertion).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/screens/nutrition_screen.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalDb.close();
    LocalDb.dbName = 'nutrition_targets_close_test.db';
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
  });
  tearDown(() async => LocalDb.close());

  testWidgets('dismissing the targets sheet with a focused field is clean',
      (t) async {
    t.view.physicalSize = const Size(390 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final app = AppState()..initialized = true;
    addTearDown(app.dispose);
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ChangeNotifierProvider<AppState>.value(
            value: app, child: const Scaffold(body: NutritionScreen()))));
    await _settle(t);
    await t.tap(find.text('Goals'));
    await _settle(t);
    await t.tap(find.text('Set a target'));
    await t.pumpAndSettle();
    await t.tap(find.byType(TextField).first);
    await t.pump();
    await t.tap(find.text('Save'));
    // Unsaved fields: Save on blank inputs only reads them.
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
