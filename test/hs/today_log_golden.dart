// Run by the CI "goldens" job: Today's log. Synthetic data only; the clock is
// pinned to 14 Dec 2026, noon.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/data/med_store.dart';
import 'package:openstrap_edge/hs/today_log_parts.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

import '../support/bundled_fonts.dart';

const _alcohol = JournalFieldSpec(
  key: 'custom_no_alcohol',
  label: 'No alcohol',
  kind: JournalFieldKind.rating,
  unit: '',
  max: 1,
  step: 1,
  custom: true,
);
const _read = JournalFieldSpec(
  key: 'custom_read',
  label: 'Read before bed',
  kind: JournalFieldKind.rating,
  unit: '',
  max: 1,
  step: 1,
  custom: true,
);

class _Repo extends LocalRepository {
  _Repo({this.habits = const [], this.mood, this.failReads = false});
  final List<JournalFieldSpec> habits;
  final int? mood;
  final bool failReads;

  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(String date) async {
    if (failReads) throw StateError('read failed');
    return {
      if (mood != null) 'mood': JournalMetricValue(mood!.toDouble()),
      if (habits.isNotEmpty) habits.first.key: const JournalMetricValue(1),
    };
  }

  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => [
    ...kJournalFields,
    ...habits,
  ];
}

class _App extends AppState {
  _App(this.cycle) : super.forTesting();
  final bool cycle;

  @override
  bool get cycleTrackingEnabled => cycle;

  @override
  Future<void> refreshAiReminders() async {}
}

Future<void> _seed(
  WidgetTester t, {
  required bool meds,
  bool skipped = false,
  bool taken = false,
  bool history = false,
}) async {
  await t.runAsync(() async {
    final db = await LocalDb.instance;
    await db.delete('med_def');
    await db.delete('med_dose');
    await db.delete('journal_metric');
    if (history) {
      for (final d in [
        '2026-12-08',
        '2026-12-09',
        '2026-12-10',
        '2026-12-12',
        '2026-12-13',
      ]) {
        await LocalDb.putJournalMetrics(d, {
          'custom_no_alcohol': const JournalMetricValue(1),
        });
      }
    }
    if (meds) {
      await MedDb.putDef(
        db,
        MedDef(
          key: 'vitd',
          label: 'Vitamin D',
          schedule: const [MedSchedule(8 * 60, [])],
          createdAt: DateTime(2026, 12, 1).millisecondsSinceEpoch,
        ),
      );
      // The skipped picture also shows a medication that is not due today.
      if (skipped) {
        await MedDb.putDef(
          db,
          MedDef(
            key: 'mag',
            label: 'Magnesium',
            schedule: const [
              MedSchedule(21 * 60, [6, 7]),
            ],
            createdAt: DateTime(2026, 12, 1).millisecondsSinceEpoch,
          ),
        );
      }
      if (taken || skipped) {
        await MedDb.mark(
          db,
          medKey: 'vitd',
          date: '2026-12-14',
          slotMin: 8 * 60,
          taken: taken,
          skipped: skipped,
        );
      }
    }
  });
}

void main() {
  setUpAll(() async {
    await loadFonts();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'hs_today_log_golden.db';
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDownAll(LocalDb.close);

  final scenarios = <String, Future<void> Function(WidgetTester)>{
    // The picture: mood answered, habits ticked and not, a dose taken.
    'normal': (t) => _seed(t, meds: true, taken: true, history: true),
    // Nothing logged, nothing scheduled.
    'empty': (t) => _seed(t, meds: false),
    // A skipped dose.
    'skipped': (t) => _seed(t, meds: true, skipped: true, history: true),
    // The habit read fails: mood and habits say so, medication still works.
    'failed': (t) => _seed(t, meds: true, taken: true),
  };

  for (final s in scenarios.entries) {
    for (final scale in [1.0, 1.3]) {
      final suffix = scale == 1 ? '' : '_x13';
      testWidgets('today_log_${s.key}$suffix', (t) async {
        t.view.physicalSize = Size(360 * 2, (scale == 1 ? 1100 : 1500) * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        await s.value(t);
        final empty = s.key == 'empty';
        final repo = _Repo(
          habits: empty ? const [] : const [_alcohol, _read],
          mood: empty ? null : 4,
          failReads: s.key == 'failed',
        );
        final app = _App(s.key == 'normal');
        app.repo = repo;
        addTearDown(app.dispose);
        await t.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: app,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(Brightness.light),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: WellnessScreen(
                simple: true,
                now: () => DateTime(2026, 12, 14, 12),
              ),
            ),
          ),
        );
        for (var i = 0; i < 25; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
        // The subject is on the page before the picture is taken.
        expect(find.byType(HsMoodCard), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        if (s.key == 'failed') {
          expect(find.text('This could not be read'), findsOneWidget);
          expect(find.byType(HsTickRow), findsOneWidget);
        } else if (s.key == 'empty') {
          expect(find.text('No habits yet'), findsOneWidget);
          expect(find.text('Nothing scheduled'), findsOneWidget);
        } else {
          expect(find.byType(HsTickRow), findsNWidgets(3));
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/today_log_${s.key}$suffix.png'),
        );
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
