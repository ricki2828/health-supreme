// The Sleep tab already holds what left Today: the alarm, and tonight's sleep
// plan (need and bedtime). Proved here, not assumed.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/sync/paired_device.dart';
import 'package:provider/provider.dart';
import 'package:openstrap_edge/ui2/profile/alarm.dart';
import 'package:openstrap_edge/ui2/screens/sleep_tab.dart';
import 'package:openstrap_edge/ui2/screens/wellness_screen.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

Future<void> _pump(WidgetTester t) async {
  t.view.physicalSize = const Size(360 * 2, 4000 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final app = AppState.forTesting()..paired = PairedDevice('band', null);
  addTearDown(app.dispose);
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: SleepTab()),
      ),
    ),
  );
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('the Sleep tab has an Alarm door that opens the alarm', (
    t,
  ) async {
    await _pump(t);
    final door = find.text('Alarm');
    expect(door, findsOneWidget);
    await t.ensureVisible(door);
    await t.tap(door);
    await t.pumpAndSettle();
    expect(find.byType(AlarmScreen), findsOneWidget);
  });

  testWidgets('the Sleep tab carries the sleep plan (need and bedtime)', (
    t,
  ) async {
    await _pump(t);
    final plan = find.byWidgetPredicate(
      (w) => w is WellnessScreen && w.sleepPlanOnly,
    );
    expect(plan, findsOneWidget);
  });
}
