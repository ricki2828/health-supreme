// With no WHOOP MG connected the Take ECG button must look disabled.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/screens/ecg.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'ecg_take_disabled.db';
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDownAll(LocalDb.close);

  testWidgets('Take ECG button is dimmed while no band is connected', (
    t,
  ) async {
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const EcgHomeScreen(),
        ),
      ),
    );
    await t.pump();
    // The button text appears twice: the card title, then the button.
    final badge = t.widget<Container>(
      find
          .ancestor(
            of: find.text('Take ECG').last,
            matching: find.byType(Container),
          )
          .first,
    );
    final p = P.of(t.element(find.byType(EcgHomeScreen)));
    expect((badge.decoration! as BoxDecoration).color, p.track);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });
}
