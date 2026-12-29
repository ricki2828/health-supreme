// The weigh-in card on Health: which readings it takes, what it says about
// their age, that nothing it shows judges them, and typing one in.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/vitals_upload.dart';
import 'package:openstrap_edge/hs/weigh_in.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'hs_fakes.dart';

final _now = DateTime(2026, 11, 24, 9, 30);
const _today = '2026-11-24';

class _Repo extends LocalRepository {
  final days = <String, Map<String, JournalMetricValue>>{};
  bool broken = false;

  @override
  Future<void> editJournalMetrics(
    String date,
    void Function(Map<String, JournalMetricValue> day) edit,
  ) async {
    if (broken) throw StateError('locked');
    edit(days[date] ??= {});
  }
}

HsVital _weight(double kg, DateTime at) => HsVital(
  day: at.toIso8601String().substring(0, 10),
  metric: 'weight_kg',
  value: kg,
  computedAt: at.toUtc(),
);

void main() {
  Future<_Repo> pump(
    WidgetTester t, {
    HsWeighIns? data,
    HsWeighInLoader? loader,
    double scale = 1,
    double width = 360,
    bool imperial = false,
    DateTime Function()? now,
    AppState? app,
  }) async {
    t.view.physicalSize = Size(width * 2, 640 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final state = app ?? AppState.forTesting();
    if (app == null) addTearDown(state.dispose);
    final repo = _Repo();
    state.repo = repo;
    final units = await UnitsController.bootstrap();
    if (imperial) await units.setSystem(UnitSystem.imperial);
    addTearDown(units.dispose);
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: state),
          ChangeNotifierProvider<UnitsController>.value(value: units),
          ChangeNotifierProvider<ThemeController>.value(
            value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
          ),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              children: [
                HsWeighInCard(
                  data: data,
                  loader: loader ?? (_) async => const HsWeighIns(),
                  now: now ?? () => _now,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await t.pump();
    return repo;
  }

  group('what it says', () {
    testWidgets('today, with the trend and not the change', (t) async {
      await pump(
        t,
        data: const HsWeighIns(byDay: {'2026-11-22': 74, _today: 72.4}),
      );
      expect(find.text('72.4 kg'), findsOneWidget);
      // Two days at a 7-day half-life: 74 - 1.6 * 0.18.
      expect(find.text('Today · 7-day trend 73.7 kg'), findsOneWidget);
      expect(find.textContaining('1.6'), findsNothing);
    });

    testWidgets('one reading has no trend', (t) async {
      await pump(t, data: const HsWeighIns(byDay: {'2026-11-23': 72.4}));
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.textContaining('trend'), findsNothing);
    });

    testWidgets('seven days old is still plain, eight is a badge', (t) async {
      await pump(t, data: const HsWeighIns(byDay: {'2026-11-17': 72.4}));
      final plain = t.widget<Text>(find.text('7 days ago')).style!;
      await pump(t, data: const HsWeighIns(byDay: {'2026-11-16': 72.4}));
      final badge = t.widget<Text>(find.text('8 days ago')).style!;
      expect(badge.fontSize, lessThan(plain.fontSize!));
      // The badge is the page's own grey: age is not a fault.
      final p = P.of(t.element(find.text('8 days ago')));
      expect(badge.color, p.ink2);
      expect(find.text('72.4 kg'), findsOneWidget);
    });

    testWidgets('an old reading stays, with its date', (t) async {
      await pump(t, data: const HsWeighIns(byDay: {'2026-09-02': 72.4}));
      expect(find.text('72.4 kg'), findsOneWidget);
      expect(find.textContaining('Sep'), findsOneWidget);
    });

    testWidgets('a day ahead of the clock is not the latest', (t) async {
      await pump(
        t,
        data: const HsWeighIns(byDay: {'2026-11-23': 72, '2026-11-25': 80}),
      );
      expect(find.text('72 kg'), findsOneWidget);
      expect(find.textContaining('80'), findsNothing);
      expect(find.textContaining('trend'), findsNothing);
    });

    testWidgets('no weigh-in: the profile, and says so', (t) async {
      await pump(t, data: const HsWeighIns(profileKg: 71));
      expect(find.text('71 kg'), findsOneWidget);
      expect(
        find.text('From your profile. No weigh-in found.'),
        findsOneWidget,
      );
      await pump(t, data: const HsWeighIns());
      expect(find.text('No weigh-in found'), findsOneWidget);
    });

    testWidgets('pounds when the app is in pounds', (t) async {
      await pump(
        t,
        data: const HsWeighIns(byDay: {_today: 72.4}),
        imperial: true,
      );
      expect(find.text('160 lb'), findsOneWidget);
    });

    testWidgets('a first read that fails says so and can be retried', (
      t,
    ) async {
      var calls = 0;
      await pump(
        t,
        loader: (_) async => ++calls == 1
            ? throw StateError('locked')
            : const HsWeighIns(byDay: {_today: 72.4}),
      );
      await t.pump();
      expect(find.textContaining('Could not read'), findsOneWidget);
      await t.tap(find.byKey(kHsWeighIn));
      await t.pump();
      await t.pump();
      expect(find.text('72.4 kg'), findsOneWidget);
    });

    for (final scale in [1.0, 1.3]) {
      testWidgets('it fits at 320 wide x$scale', (t) async {
        await pump(
          t,
          data: const HsWeighIns(
            byDay: {'2026-11-10': 102.4, '2026-11-09': 101},
          ),
          scale: scale,
          width: 320,
        );
        expect(t.takeException(), isNull);
        expect(
          t.getSize(find.byKey(kHsWeighInLog)).height,
          greaterThanOrEqualTo(44),
        );
      });
    }
  });

  group('typing one in', () {
    Future<void> type(WidgetTester t, String text) async {
      await t.tap(find.byKey(kHsWeighInLog));
      await t.pumpAndSettle();
      await t.enterText(find.byType(EditableText), text);
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
    }

    testWidgets('it is saved for today, with its time, and read again', (
      t,
    ) async {
      var reads = 0;
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      final before = app.insightsRevision.value;
      final repo = await pump(
        t,
        app: app,
        loader: (_) async {
          reads++;
          return const HsWeighIns();
        },
      );
      final first = reads;
      await type(t, '72.3');
      expect(
        repo.days[_today]!['weight_kg'],
        const JournalMetricValue(72.3, atMinuteOfDay: 9 * 60 + 30),
      );
      expect(reads, first + 1);
      expect(app.insightsRevision.value, greaterThan(before));
    });

    testWidgets('opened before midnight, saved after: still that day', (
      t,
    ) async {
      var now = DateTime(2026, 11, 24, 23, 59);
      final repo = await pump(
        t,
        data: const HsWeighIns(byDay: {_today: 72}, typed: {_today: 72}),
        now: () => now,
      );
      await t.tap(find.byKey(kHsWeighInLog));
      await t.pumpAndSettle();
      now = DateTime(2026, 11, 25, 0, 1);
      await t.enterText(find.byType(EditableText), '72.3');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.days.keys, [_today]);
      expect(
        repo.days[_today]!['weight_kg'],
        const JournalMetricValue(72.3, atMinuteOfDay: 23 * 60 + 59),
      );
    });

    testWidgets("yesterday's figure is not in the box after midnight", (
      t,
    ) async {
      await pump(
        t,
        data: const HsWeighIns(byDay: {_today: 72}, typed: {_today: 72}),
        now: () => DateTime(2026, 11, 25, 0, 1),
      );
      await t.tap(find.byKey(kHsWeighInLog));
      await t.pumpAndSettle();
      expect(
        t.widget<EditableText>(find.byType(EditableText)).controller.text,
        '',
      );
    });

    for (final imperial in [false, true]) {
      testWidgets('saved untouched changes nothing, imperial $imperial', (
        t,
      ) async {
        final repo = await pump(
          t,
          data: const HsWeighIns(byDay: {_today: 72.4}, typed: {_today: 72.4}),
          imperial: imperial,
        );
        await t.tap(find.byKey(kHsWeighInLog));
        await t.pumpAndSettle();
        expect(
          t.widget<EditableText>(find.byType(EditableText)).controller.text,
          imperial ? '160' : '72.4',
        );
        await t.tap(find.text('Save'));
        await t.pumpAndSettle();
        expect(repo.days, isEmpty);
      });
    }

    testWidgets('typed in pounds, stored in kilograms', (t) async {
      final repo = await pump(t, data: const HsWeighIns(), imperial: true);
      await type(t, '160');
      expect(repo.days[_today]!['weight_kg']!.value, closeTo(72.57, .01));
    });

    testWidgets('a slip of the finger is refused in words', (t) async {
      final repo = await pump(t, data: const HsWeighIns());
      await type(t, '7.2');
      expect(repo.days, isEmpty);
      expect(find.textContaining('Not saved. Enter 20 kg'), findsOneWidget);
    });

    testWidgets('a save that fails says so', (t) async {
      final repo = await pump(t, data: const HsWeighIns());
      repo.broken = true;
      await type(t, '72');
      expect(find.text('Not saved. Try again.'), findsOneWidget);
    });

    testWidgets('clearing takes only the weight of the day away', (t) async {
      final repo = await pump(
        t,
        data: const HsWeighIns(byDay: {_today: 72}, typed: {_today: 72}),
      );
      repo.days[_today] = {
        'weight_kg': const JournalMetricValue(72),
        'mood': const JournalMetricValue(4),
      };
      await t.tap(find.byKey(kHsWeighInLog));
      await t.pumpAndSettle();
      await t.tap(find.text('Clear'));
      await t.pumpAndSettle();
      expect(repo.days[_today]!.keys, ['mood']);
    });
  });

  testWidgets('the card and its page make the trend from the same days', (
    t,
  ) async {
    // 181 days before: outside what the page draws, so no trend here either.
    await pump(
      t,
      data: const HsWeighIns(byDay: {'2026-05-27': 80, _today: 72}),
    );
    expect(find.text('Today'), findsOneWidget);
    expect(find.textContaining('trend'), findsNothing);
  });

  testWidgets('the card opens the trend over the same readings', (t) async {
    await pump(
      t,
      data: const HsWeighIns(byDay: {'2026-11-20': 73, _today: 72.4}),
    );
    await t.tap(find.text('72.4 kg'));
    await t.pumpAndSettle();
    expect(find.text('Seven-day trend'), findsOneWidget);
    expect(find.textContaining('2 days entered'), findsOneWidget);
  });

  group('the readings', () {
    late Directory tmp;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      tmp = await Directory.systemTemp.createTemp('hs_weigh_in_');
      LocalDb.dbName = 'hs_weigh_in_test.db';
      final dir = await databaseFactory.getDatabasesPath();
      await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    });
    tearDownAll(() async {
      await LocalDb.close();
      await tmp.delete(recursive: true);
    });
    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'local_profile_json': '{"weight_kg": 71.5}',
      });
      await (await LocalDb.instance).delete('journal_metric');
    });
    tearDown(() => HsOverlayHost.instance.value = null);

    void phone(Future<List<HsVital>> Function() read) {
      HsOverlayHost.instance.value = hostFor(
        FakeServer(),
        MemoryTokens(),
        bodySource: read,
      );
    }

    test('typed and phone readings make one series', () async {
      await LocalDb.putJournalMetrics('2026-11-20', {
        'weight_kg': const JournalMetricValue(73),
        'mood': const JournalMetricValue(4),
      });
      phone(
        () async => [
          _weight(72.4, DateTime(2026, 11, 24, 7)),
          HsVital(
            day: _today,
            metric: 'body_fat_pct',
            value: 18,
            computedAt: DateTime(2026, 11, 24, 7).toUtc(),
          ),
        ],
      );
      final d = await hsLoadWeighIns(_now);
      expect(d.byDay, {'2026-11-20': 73.0, _today: 72.4});
      expect(d.typed, {'2026-11-20': 73.0});
      expect(d.profileKg, 71.5);
    });

    test(
      'typed after the scale stands for the day; before it does not',
      () async {
        phone(() async => [_weight(72.4, DateTime(2026, 11, 24, 7))]);
        await LocalDb.putJournalMetrics(_today, {
          'weight_kg': const JournalMetricValue(72, atMinuteOfDay: 9 * 60 + 30),
        });
        expect((await hsLoadWeighIns(_now)).byDay[_today], 72);
        await LocalDb.putJournalMetrics(_today, {
          'weight_kg': const JournalMetricValue(72, atMinuteOfDay: 6 * 60),
        });
        expect((await hsLoadWeighIns(_now)).byDay[_today], 72.4);
      },
    );

    test('typed in the same minute as the scale: typed stands', () async {
      phone(() async => [_weight(72.4, DateTime(2026, 11, 24, 9, 30, 5))]);
      await LocalDb.putJournalMetrics(_today, {
        'weight_kg': const JournalMetricValue(72, atMinuteOfDay: 9 * 60 + 30),
      });
      final later = _now.add(const Duration(minutes: 5));
      expect((await hsLoadWeighIns(later)).byDay[_today], 72);
    });

    test('a reading once seen stays when the store stops giving it', () async {
      phone(() async => [_weight(72.4, DateTime(2026, 10, 26, 7))]);
      await hsLoadWeighIns(_now);
      // Out of the store's 30 days, then refused, then no host at all.
      phone(() async => const []);
      expect((await hsLoadWeighIns(_now)).byDay, {'2026-10-26': 72.4});
      phone(() async => throw StateError('locked'));
      expect((await hsLoadWeighIns(_now)).byDay, {'2026-10-26': 72.4});
      HsOverlayHost.instance.value = null;
      expect((await hsLoadWeighIns(_now)).byDay, {'2026-10-26': 72.4});
      // A newer one takes its place as the kept one.
      phone(() async => [_weight(72, DateTime(2026, 11, 20, 7))]);
      await hsLoadWeighIns(_now);
      phone(() async => const []);
      expect((await hsLoadWeighIns(_now)).byDay, {'2026-11-20': 72.0});
    });

    test('a reading deleted in the store goes', () async {
      final old = _weight(73, DateTime(2026, 11, 20, 7));
      phone(() async => [old, _weight(72.4, DateTime(2026, 11, 22, 7))]);
      await hsLoadWeighIns(_now);
      phone(() async => [old]);
      expect((await hsLoadWeighIns(_now)).byDay, {'2026-11-20': 73.0});
    });

    test("a guest's weighing is not the one kept", () async {
      phone(
        () async => [
          _weight(72.4, DateTime(2026, 11, 20, 7)),
          _weight(95, DateTime(2026, 11, 22, 7)),
        ],
      );
      await hsLoadWeighIns(_now);
      phone(() async => const []);
      expect((await hsLoadWeighIns(_now)).byDay, {'2026-11-20': 72.4});
    });

    test('a locked health store does not hide what was typed', () async {
      phone(() async => throw StateError('locked'));
      await LocalDb.putJournalMetrics('2026-01-02', {
        'weight_kg': const JournalMetricValue(73),
      });
      final d = await hsLoadWeighIns(_now);
      expect(d.byDay, {'2026-01-02': 73.0});
    });
  });
}
