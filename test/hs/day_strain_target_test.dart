// Today's strain target sits on top of the Strain page, and only for today: it
// goes the moment the page steps to another day, not when that day has loaded.
// Synthetic data only.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/activity/day_strain.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _today = todayLabel();
final _yesterday = dayLabelOf(DateTime.now().subtract(const Duration(days: 1)));

class _Repo extends LocalRepository {
  final hold = <String, Completer<void>>{};

  @override
  Future<List<String>> availableDays() async => [_today, _yesterday];

  @override
  Future<Map<String, dynamic>> getDayStrain(String date) async {
    await hold[date]?.future;
    final d = DateTime.parse(date);
    int at(int h) =>
        DateTime(d.year, d.month, d.day, h).millisecondsSinceEpoch ~/ 1000;
    return {
      'strain': 6.0,
      'curve': [
        {'t': at(9), 'v': 1.0},
        {'t': at(18), 'v': 5.0},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> getDayWear(String date) async => const {};
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('the target goes as soon as the page steps off today', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(390 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final repo = _Repo();
    final app = AppState.forTesting()..repo = repo;
    addTearDown(app.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ChangeNotifierProvider<AppState>.value(
          value: app,
          child: const DayStrainDetail(
            target: {'value': 12.0, 'low': 10.2, 'high': 13.8},
            doneStrain: 5,
          ),
        ),
      ),
    );
    await _settle(t);
    expect(find.text('Aim for 12.0 strain'), findsOneWidget);

    repo.hold[_yesterday] = Completer<void>();
    await t.tap(find.bySemanticsLabel('Previous day'));
    await t.pump();
    // Yesterday is still loading: today's target must already be gone.
    expect(find.text('Aim for 12.0 strain'), findsNothing);
    repo.hold[_yesterday]!.complete();
    await _settle(t);
    expect(find.text('Aim for 12.0 strain'), findsNothing);
  });
}
