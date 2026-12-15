// An imported WHOOP workout's zone minutes were binned by WHOOP's own zones.
// This app must not draw them against its own bands or ceiling, must say whose
// they are, and must not add them to its own minutes. SYNTHETIC data only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/models.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/bundled_fonts.dart';

RawRecord _raw(int ts, int counter) => RawRecord(
  counter: counter,
  packetType: 47,
  hex: 'beef$counter',
  capturedAt: ts * 1000,
  recTs: ts,
);

Sample _sample(int ts, int counter, int hr) => Sample(
  tsEpoch: ts,
  counter: counter,
  hr: hr,
  rrIntervalsMs: const [],
  ax: 0,
  ay: 0,
  az: 0,
  spo2RedRaw: 0,
  spo2IrRaw: 0,
  skinTempRaw: 0,
);

void main() {
  late LocalRepositoryImpl repo;
  // Two sessions a few hours apart, two days ago, so `month` holds both.
  final base = DateTime.now().subtract(const Duration(days: 2));
  final whoopStart = DateTime(base.year, base.month, base.day, 8);
  final ownStart = DateTime(base.year, base.month, base.day, 14);
  int sec(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

  Map<String, dynamic> row(
    String id,
    String source,
    DateTime start,
    List<num> zones,
  ) => {
    'id': id,
    'start_ts': sec(start),
    'end_ts': sec(start.add(const Duration(minutes: 30))),
    'type': 'run',
    'status': 'done',
    'source': source,
    'calories': 300.0,
    'strain': 9.0,
    'duration_min': 30,
    'zone_min_json': '[${zones.join(',')}]',
    'created_at': DateTime.now().millisecondsSinceEpoch,
  };

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LocalDb.dbName = 'openstrap_whoop_zone_display_test.db';
    await LocalDb.close();
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    repo = LocalRepositoryImpl(getProfileMap: () => {'age': 30});
    await LocalDb.putSession(
      row('whoop_1', 'whoop', whoopStart, [5, 10, 20, 15, 10]),
    );
    await LocalDb.putSession(row('own_1', 'manual', ownStart, [1, 2, 3, 4, 5]));
    // The band's own heart rate across BOTH windows: a session whose split is
    // rescored from it changes; a WHOOP one must not.
    final raws = <RawRecord>[];
    final samples = <Sample?>[];
    var c = 1;
    for (final start in [whoopStart, ownStart]) {
      for (var t = sec(start); t <= sec(start) + 30 * 60; t++) {
        raws.add(_raw(t, c));
        samples.add(_sample(t, c, 172));
        c++;
      }
    }
    await LocalDb.commitSyncBatch(raws, samples, deviceFamily: 'gen4');
  });

  tearDownAll(() async {
    await LocalDb.close();
  });

  group('repository', () {
    test(
      'a WHOOP workout keeps its own split and is not marked rebinned',
      () async {
        final w = await repo.getWorkout('whoop_1');
        expect(w['zone_min'], [
          5,
          10,
          20,
          15,
          10,
        ], reason: 'the band HR over the same window rescored WHOOP minutes');
        expect(w['zone_min_rebinned'], isFalse);
        expect(w['source'], 'whoop');
      },
    );

    test(
      'control: the same HR does rescore one of the app\'s own sessions',
      () async {
        final w = await repo.getWorkout('own_1');
        expect(
          w['zone_min'],
          isNot([1, 2, 3, 4, 5]),
          reason: 'if this fails the WHOOP check above proves nothing',
        );
      },
    );

    test(
      'the summary leaves WHOOP minutes out of the app\'s own sum',
      () async {
        final r = await repo.getWorkouts(range: 'month');
        final summary = r['summary'] as Map;
        expect(summary['count'], 2);
        final own = (await repo.getWorkout('own_1'))['zone_min'] as List;
        // getWorkouts reads the stored rows; whichever split own_1 holds there,
        // the sum is exactly that and carries none of WHOOP's 5/10/20/15/10.
        final stored =
            (r['workouts'] as List).firstWhere(
                  (w) => (w as Map)['id'] == 'own_1',
                )['zone_min']
                as List;
        expect(summary['zone_min'], stored);
        expect(stored.length, own.length);
        expect(summary['zone_min'], isNot([6, 12, 23, 19, 15]));
      },
    );
  });

  group('copy', () {
    test('the WHOOP footnote names WHOOP, with or without a ceiling', () {
      for (final max in [null, 187]) {
        final t = zonesWhy('whoop', max);
        expect(t, contains('WHOOP'));
        expect(t, isNot(contains('age')));
        expect(t, isNot(contains('187')));
      }
      expect(zonesWhy('observed', 187), isNot(contains('WHOOP')));
    });
  });

  group('card', () {
    ActivityResult result(String? source) => ActivityResult(
      allActivities.firstWhere((a) => archOf(a) == Arch.basic),
      start: whoopStart,
      duration: const Duration(minutes: 30),
      strain: 9.0,
      calories: 300,
      zoneMinutes: const [5, 10, 20, 15, 10],
      zoneSource: source,
    );

    Future<void> pump(
      WidgetTester t,
      ActivityResult r, {
      Locale locale = const Locale('en'),
      double scale = 1.0,
    }) async {
      t.view.physicalSize = const Size(412 * 2, 1800 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: ActivitySummary(r, weightKg: 72.4),
        ),
      );
      await t.pumpAndSettle();
    }

    setUpAll(loadFonts);

    testWidgets('a WHOOP workout is titled and footnoted as WHOOP zones', (
      t,
    ) async {
      await pump(t, result('whoop'));
      expect(find.text('WHOOP zones', skipOffstage: false), findsOneWidget);
      expect(find.text('Time in zones', skipOffstage: false), findsNothing);
      expect(
        find.textContaining('binned them by its own', skipOffstage: false),
        findsOneWidget,
      );
      expect(
        find.textContaining('estimated from your age', skipOffstage: false),
        findsNothing,
      );
    });

    testWidgets('control: the app\'s own zones keep their title', (t) async {
      await pump(t, result(null));
      expect(find.text('Time in zones', skipOffstage: false), findsOneWidget);
      expect(find.text('WHOOP zones', skipOffstage: false), findsNothing);
    });

    for (final (code, title) in [
      ('de', 'WHOOP-Zonen'),
      ('ru', 'Зоны WHOOP'),
      ('th', 'โซน WHOOP'),
    ]) {
      testWidgets('the label is translated ($code)', (t) async {
        await pump(t, result('whoop'), locale: Locale(code));
        expect(find.text(title, skipOffstage: false), findsOneWidget);
        expect(find.text('WHOOP zones', skipOffstage: false), findsNothing);
      });
    }

    testWidgets('a WHOOP workout without a trace does not blame the band', (
      t,
    ) async {
      await pump(t, result('whoop'));
      expect(
        find.text('No heart rate for this session', skipOffstage: false),
        findsNothing,
      );
      expect(find.text('Check band connection', skipOffstage: false),
          findsNothing);
      expect(find.text('Heart rate from WHOOP', skipOffstage: false),
          findsOneWidget);
    });

    testWidgets('control: the app\'s own session still says so', (t) async {
      await pump(t, result(null));
      expect(
        find.text('No heart rate for this session', skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('the calorie footnote names WHOOP as the source', (t) async {
      await pump(t, result('whoop'));
      expect(find.textContaining('WHOOP exported', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('effort level', skipOffstage: false),
          findsNothing);
      await pump(t, result(null));
      expect(find.textContaining('WHOOP exported', skipOffstage: false),
          findsNothing);
    });

    testWidgets('legible at 1.3 text scale', (t) async {
      await pump(t, result('whoop'), scale: 1.3);
      expect(find.text('WHOOP zones', skipOffstage: false), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
