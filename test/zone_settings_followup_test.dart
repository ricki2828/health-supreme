// Follow-ups to matching Run Supreme's zones (review of PR #53):
// - a change to the zone settings re-derives the days still open, so the
//   Strain card's zone bar follows at once (finalized days keep theirs);
// - an observed max held back by the guard can be taken as the max in one tap
//   (Run's "accept");
// - a cleared zones resting HR stays cleared;
// - the strain inputs only say "measured maximum" when it was measured.
// Synthetic numbers only.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion;
import 'package:openstrap_edge/compute/hr_max.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/activity/day_strain.dart';
import 'package:openstrap_edge/ui2/activity/zones.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Spy extends AppState {
  _Spy() : super.forTesting();
  final rederived = <Set<String>>[];
  final zoneSaves = <Map<String, dynamic>>[];
  bool record = false;

  Completer<bool>? hold;
  bool fail = false;

  @override
  Future<bool> rederiveDays(Set<String> days) async {
    rederived.add(days);
    if (fail) throw StateError('derive failed');
    return hold?.future ?? true;
  }

  @override
  Future<void> updateZoneSettings(Map<String, dynamic> fields) {
    if (record) {
      zoneSaves.add(fields);
      return Future.value();
    }
    return super.updateZoneSettings(fields);
  }
}

Widget _host(AppState app, Widget home) =>
    ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await LocalDb.close();
    LocalDb.dbName = 'zone_settings_followup_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'a zone setting saved re-derives the open days, not finalized ones',
    () async {
      for (final (day, fin) in [
        ('2026-12-09', true),
        ('2026-12-10', false),
        ('2026-12-11', false),
      ]) {
        await LocalDb.putDayResult(
          dayId: day,
          algoVersion: kAlgoVersion,
          payloadJson: jsonEncode({'date': day}),
          windowJson: '{}',
          finalized: fin,
        );
      }
      final app = _Spy()..user = {'age': 40};
      await app.updateZoneSettings({'max_hr': 188});
      expect(app.user!['max_hr'], 188);
      await app.zoneRederive;
      expect(app.rederived, [
        {'2026-12-10', '2026-12-11'},
      ]);
    },
  );

  test('the save returns without waiting on the re-derive, and a failed '
      're-derive does not escape', () async {
    final held = _Spy()
      ..user = {'age': 40}
      ..hold = Completer<bool>();
    // Completes although the re-derive never does.
    await held
        .updateZoneSettings({'max_hr': 190})
        .timeout(const Duration(seconds: 5));
    expect(held.user!['max_hr'], 190);
    held.hold!.complete(true);
    await held.zoneRederive;

    final failing = _Spy()
      ..user = {'age': 40}
      ..fail = true;
    await failing.updateZoneSettings({'max_hr': 192});
    await failing.zoneRederive; // logged, not thrown
    expect(failing.user!['max_hr'], 192);
    expect(failing.rederived, hasLength(1));
  });

  test('a cleared zones resting HR stays cleared', () {
    expect(
      HrZoneSettings.fromProfile({'resting_hr': 55}).restingHr,
      55,
      reason: 'never typed: the profile resting HR',
    );
    expect(
      HrZoneSettings.fromProfile({'resting_hr': 55, 'zone_resting_hr': 0})
          .restingHr,
      isNull,
      reason: 'cleared: the profile resting HR does not come back',
    );
    expect(
      HrZoneSettings.fromProfile({'resting_hr': 55, 'zone_resting_hr': 50})
          .restingHr,
      50,
    );
  });

  testWidgets('clearing the zones resting HR saves "none", not a blank that '
      'lets the profile resting HR back in', (t) async {
    t.view.physicalSize = const Size(360 * 2, 2400 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = _Spy()..record = true;
    addTearDown(app.dispose);
    await t.pumpWidget(
      _host(
        app,
        const ZonesDetail(
          data: ZonesData(
            source: 'reserve',
            maxSource: 'typed',
            maxHr: 188,
            typedMaxHr: 188,
            method: 'reserve',
            appliedMethod: 'reserve',
            restingHr: 54,
            typedRestingHr: 54,
            zones: [
              (zone: 1, name: 'Warm-up', lo: 108, hi: 134),
              (zone: 2, name: 'Easy', lo: 134, hi: 148),
              (zone: 3, name: 'Aerobic', lo: 148, hi: 161),
              (zone: 4, name: 'Threshold', lo: 161, hi: 175),
              (zone: 5, name: 'Max effort', lo: 175, hi: 188),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    final rest = find.byKey(const ValueKey('zones-resting-hr'));
    await t.ensureVisible(rest);
    await t.tap(rest);
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText), '');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(app.zoneSaves, [
      {'zone_resting_hr': 0},
    ]);
  });

  testWidgets('a held-back observed max is taken as the max in one tap', (
    t,
  ) async {
    t.view.physicalSize = const Size(360 * 2, 2400 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = _Spy()..record = true;
    addTearDown(app.dispose);
    await t.pumpWidget(
      _host(
        app,
        const ZonesDetail(
          data: ZonesData(
            source: 'age',
            maxSource: 'age',
            maxHr: 180,
            age: 40,
            observedHeldBack: 205,
            zones: [
              (zone: 1, name: 'Warm-up', lo: 90, hi: 108),
              (zone: 2, name: 'Easy', lo: 108, hi: 126),
              (zone: 3, name: 'Aerobic', lo: 126, hi: 144),
              (zone: 4, name: 'Threshold', lo: 144, hi: 162),
              (zone: 5, name: 'Max effort', lo: 162, hi: 180),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    final use = find.byKey(const ValueKey('zones-max-hr-use-held'));
    expect(use, findsOneWidget);
    expect(t.widget<Text>(use).data, 'Use 205 as my max');
    await t.ensureVisible(use);
    await t.tap(use);
    await t.pump();
    expect(app.zoneSaves, [
      {'max_hr': 205},
    ]);
  });

  for (final (source, measured) in [
    ('observed', true),
    ('typed', false),
    ('reserve', false),
    ('custom', false),
  ]) {
    testWidgets('strain inputs, zones from $source: '
        '${measured ? '"measured maximum"' : '"zone settings"'}', (t) async {
      t.view.physicalSize = const Size(360 * 2, 2400 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final app = _Spy();
      addTearDown(app.dispose);
      await t.pumpWidget(
        _host(
          app,
          DayStrainDetail(
            data: DayStrainData(
              day: DateTime(2026, 12, 10),
              curve: [for (var i = 0; i < 1440; i++) i < 420 ? null : 1.0],
              strain: 9.0,
              zoneMin: const [40, 30, 10, 5, 1],
              zoneLowerBpm: const [94, 113, 132, 151, 170],
              maxHrUsed: 186,
              zoneSource: source,
              zoneMaxHr: 188,
            ),
          ),
        ),
      );
      await t.pump();
      expect(
        find.textContaining('your measured maximum', skipOffstage: false),
        measured ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining(
          'your heart-rate zone settings',
          skipOffstage: false,
        ),
        measured ? findsNothing : findsOneWidget,
      );
    });
  }
}
