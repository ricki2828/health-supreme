// Health Supreme's Sleep page: what it draws, where each old control went, and
// what a failed read, a day step and a past day do. Synthetic data only. No
// _test suffix: it runs from flag_off_check.dart, the look that ships.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/reset.dart' show hsForgetOverlay;
import 'package:openstrap_edge/hs/sleep_one.dart';
import 'package:openstrap_edge/hs_flags.dart';
import 'package:openstrap_edge/hs/trend_chart.dart' show HsTrendChart;
import 'package:openstrap_edge/hs/trend_page.dart' show HsTrendPage;
import 'package:openstrap_edge/hs/trend_rule.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/guides/guide_fix_sleep_times.dart';
import 'package:openstrap_edge/ui2/guides/guide_target.dart';
import 'package:openstrap_edge/sync/paired_device.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/profile/alarm.dart';
import 'package:openstrap_edge/ui2/screens/circadian_detail.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart'
    show ChartPoint, hm;
import 'package:openstrap_edge/ui2/screens/naps.dart';
import 'package:openstrap_edge/ui2/screens/sleep_detail.dart';
import 'package:openstrap_edge/ui2/screens/wellness_screen.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';
import '../support/kit_icon_finder.dart';

const _today = '2026-11-24';
const _yesterday = '2026-11-23';
const _older = '2026-11-22';

final _clock = Clock.fixed(DateTime(2026, 11, 24, 9));
final _onset = DateTime(2026, 11, 23, 23, 7).millisecondsSinceEpoch ~/ 1000;

/// The picture's night, in order: light, deep, light, REM, light, deep, a wake,
/// light, REM, a wake, light, REM (minutes).
const _segments = [
  ('light', 18),
  ('deep', 42),
  ('light', 50),
  ('rem', 22),
  ('light', 58),
  ('deep', 46),
  ('wake', 8),
  ('light', 56),
  ('rem', 34),
  ('wake', 12),
  ('light', 50),
  ('rem', 40),
];

List<Map<String, dynamic>> _hypno() {
  var t = _onset;
  final out = <Map<String, dynamic>>[];
  for (final (stage, min) in _segments) {
    out.add({'t': t, 'stage': stage});
    t += min * 60;
  }
  out.add({'t': t, 'stage': 'wake'});
  return out;
}

Map<String, dynamic> night({
  int tst = 416,
  String source = 'auto',
  Map<String, dynamic> extra = const {},
}) => {
  'duration_min': tst,
  'in_bed_min': 436,
  'awake_min': 20,
  'efficiency': .95,
  'onset_ts': _onset,
  'wake_ts': _onset + 436 * 60,
  'light_min': 232,
  'deep_min': 88,
  'rem_min': 96,
  'sleep_source': source,
  'hypnogram': _hypno(),
  ...extra,
};

/// [n] nights ending on [end], one a day, 400 to 440 minutes in a cycle of five
/// (so the usual is a known band); [last] replaces the final night.
List<ChartPoint> series(String end, int n, {double? last}) {
  final e = DateTime.parse(end);
  return [
    for (var k = n - 1; k >= 0; k--)
      (
        t:
            DateTime(e.year, e.month, e.day - k, 12).millisecondsSinceEpoch ~/
            1000,
        v: k == 0 && last != null ? last : 400.0 + (k % 5) * 10,
      ),
  ];
}

SleepData data(
  String day, {
  Map<String, dynamic>? n,
  int nights = 45,
  double? last,
  List<String> days = const [_today, _yesterday, _older],
  String latest = _today,
  bool provisional = false,
  String? heldOver,
  double? unobserved,
  Set<String> failed = const {},
}) => SleepData(
  day: day,
  latestDay: latest,
  days: days,
  night: n ?? night(),
  tstSeries: series(day, nights, last: last),
  provisional: provisional,
  heldOver: heldOver,
  unobservedMin: unobserved,
  sideFailed: failed,
);

/// A repository that serves [night] for any day and fails the charts named.
class SleepFakeRepo extends LocalRepository {
  SleepFakeRepo({required this.night, this.failCharts = const {}});
  Map<String, dynamic> Function(String day) night;
  Set<String> failCharts;
  int reads = 0;
  final readDays = <String>[];
  String todayDay = _today;
  @override
  Future<Map<String, dynamic>> getToday() async => {
    'status': {'today_day': todayDay},
  };
  @override
  Future<List<String>> availableDays() async => const [
    _today,
    _yesterday,
    _older,
  ];
  @override
  Future<Map<String, dynamic>> getDaySleepV2(String date) async {
    reads++;
    readDays.add(date);
    await hold?.call(date);
    return night(date);
  }

  /// Keeps the read of a night waiting.
  Future<void>? Function(String day)? hold;

  @override
  Future<Map<String, dynamic>> getDayTimeline(String date) async => const {};
  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<List<Map<String, dynamic>>> sleepWindows({
    int days = 60,
    String? before,
  }) async => const [];
  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async {
    if (failCharts.contains(metric)) throw StateError('chart $metric');
    if (metric != 'sleep') return {'points': <Map<String, dynamic>>[]};
    return {
      'points': [
        for (final c in series(_today, 45)) {'t': c.t, 'v': c.v},
      ],
    };
  }
}

/// An app whose corrections are held by the test and can be made to fail.
class _App extends AppState {
  _App() : super.forTesting() {
    paired = PairedDevice('band', null);
  }
  Future<void> Function()? onClear;
  @override
  Future<bool> sleepCorrectable(
    String date, {
    String sleepSource = 'auto',
    int? onsetSec,
  }) async => true;
  @override
  Future<bool> sleepRecordingsPruned(String date) async => false;
  @override
  Future<void> clearSleepOverride(String date) => onClear!();
  int rederives = 0;
  Future<bool> Function()? onRederive;
  @override
  Future<bool> reanalyzeNight(String day) {
    rederives++;
    return onRederive!();
  }
}

Map<String, dynamic> rejectedNight() => {
  'sleep_source': 'rejected',
  'has_sleep': false,
};

Finder _words(String k, RegExp re) => find.descendant(
  of: _key(k),
  matching: find.byWidgetPredicate(
    (w) => w is RichText && re.hasMatch(w.text.toPlainText()),
  ),
);

class _Seen extends NavigatorObserver {
  final routes = <Route<dynamic>>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previous) =>
      routes.add(route);
}

Future<_Seen> _pump(
  WidgetTester t,
  Widget page, {
  double scale = 1,
  AppState? app,
}) async {
  t.view.physicalSize = const Size(360 * 2, 3200 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final a = app ?? (AppState.forTesting()..paired = PairedDevice('band', null));
  if (app == null) addTearDown(a.dispose);
  final seen = _Seen();
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: a),
        ChangeNotifierProvider<ThemeController>.value(
          value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
        ),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        navigatorObservers: [seen],
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: Scaffold(body: page),
      ),
    ),
  );
  await _settle(t);
  return seen;
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 20));
  }
}

/// Taps, checks that ONE page was pushed, hands it back and takes it away
/// before it is built (a frame between taps, or the navigator ignores them).
Future<Widget> _open(WidgetTester t, _Seen seen, Finder f) async {
  await t.ensureVisible(f);
  await t.pump();
  final before = seen.routes.length;
  await t.tap(f);
  expect(seen.routes.length, before + 1, reason: 'the tap on $f opened a page');
  final ctx = t.element(find.byType(HsSleepPage));
  final wrapper = (seen.routes.last as MaterialPageRoute<dynamic>).builder(ctx);
  // ignore: avoid_dynamic_calls
  final page = (wrapper as dynamic).builder(ctx) as Widget;
  t.state<NavigatorState>(find.byType(Navigator)).removeRoute(seen.routes.last);
  await _settle(t);
  return page;
}

String _flat(String s) => s.replaceAll(' ', ' ');

bool _drawn(String needle) {
  final n = _flat(needle);
  final found = <String>[];
  void visit(Element e) {
    final w = e.widget;
    if (w is RichText) found.add(_flat(w.text.toPlainText()));
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement!.visitChildren(visit);
  return found.any((s) => s.contains(n));
}

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  setUpAll(loadFonts);

  testWidgets('last night: the figure, the verdict, the times, the share', (
    t,
  ) async {
    final sem = t.ensureSemantics();
    await withClock(_clock, () async {
      await _pump(t, HsSleepPage(data: data(_today), embedded: true));
      expect(_drawn('LAST NIGHT'), isTrue);
      expect(_drawn(hm(416)), isTrue, reason: 'the asleep time is the figure');
      expect(find.text('A USUAL NIGHT'), findsOneWidget);
      expect(_drawn('23:07 to 06:23.'), isTrue);
      expect(_drawn('Asleep 95% of the time in bed.'), isTrue);
      // The band is the trend rule's, read at this night.
      final band = trendUsualOf([
        for (var k = 7; k <= 34; k++) 400.0 + (k % 5) * 10,
      ])!;
      expect(
        _drawn('Your usual night is ${hm(band.lo)} to ${hm(band.hi)}.'),
        isTrue,
      );
      // Spoken once, as one label; the strip is not read.
      expect(
        find.bySemanticsLabel(
          RegExp('Last night, ${RegExp.escape(hm(416))} asleep'),
        ),
        findsOneWidget,
      );
      expect(_key('hs-sleep-strip'), findsOneWidget);
      // The strip is the night in its real order, one run per change.
      expect(hsStripRuns(data(_today).stages).map((r) => r.stage).toList(), [
        SleepStage.light,
        SleepStage.deep,
        SleepStage.light,
        SleepStage.rem,
        SleepStage.light,
        SleepStage.deep,
        SleepStage.awake,
        SleepStage.light,
        SleepStage.rem,
        SleepStage.awake,
        SleepStage.light,
        SleepStage.rem,
      ]);
    });
    sem.dispose();
  });

  testWidgets('a night with totals and no timeline: no strip, the bars stay', (
    t,
  ) async {
    await withClock(_clock, () async {
      final n = night()..remove('hypnogram');
      await _pump(t, HsSleepPage(data: data(_today, n: n), embedded: true));
      expect(_key('hs-sleep-strip'), findsNothing);
      expect(_key('hs-sleep-stages'), findsOneWidget);
      expect(_key('hs-sleep-bar-deep'), findsOneWidget);
    });
  });

  testWidgets('a day with no night has no More about this night door', (
    t,
  ) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(
          data: data(_today, n: {'sleep_source': 'rejected'}),
          embedded: true,
        ),
      );
      expect(_key('hs-sleep-door-more'), findsNothing);
      expect(_key('hs-sleep-door-clock'), findsOneWidget);
    });
  });

  testWidgets('one night against the usual: shorter, longer, building', (
    t,
  ) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(
          data: data(_today, n: night(tst: 300), last: 300),
          embedded: true,
        ),
      );
      expect(find.text('SHORTER THAN USUAL'), findsOneWidget);
      expect(find.text('A USUAL NIGHT'), findsNothing);
      expect(_drawn('under your usual night'), isTrue);
      await _pump(
        t,
        HsSleepPage(
          data: data(_today, n: night(tst: 560), last: 560),
          embedded: true,
        ),
      );
      expect(find.text('LONGER THAN USUAL'), findsOneWidget);
      expect(_drawn('over your usual night'), isTrue);
      // Five nights: no band, and it says what it needs.
      await _pump(
        t,
        HsSleepPage(data: data(_today, nights: 5), embedded: true),
      );
      expect(find.text('BUILDING YOUR USUAL'), findsOneWidget);
      expect(
        _drawn('Your usual night appears after 21 nights. 5 so far.'),
        isTrue,
      );
      expect(find.text('A USUAL NIGHT'), findsNothing);
    });
  });

  test('the view uses the trend rule for the band and for the verdict', () {
    final s = series(_today, 45);
    final v = HsSleepView(s, _today, 416);
    final slots = v.full;
    final r = trendReadingAt(slots, slots.length - 1, step: 1);
    expect(v.usual!.lo, r.usual!.lo);
    expect(v.usual!.hi, r.usual!.hi);
    expect(v.side, trendVerdictOf(416, r.usual!, step: 1).side);
    // A past day ends its chart on that day, with that day's usual.
    final past = HsSleepView(series(_older, 45), _older, 410);
    expect(past.raw.length, kSleepChartNights);
    expect(past.raw.last, 400.0);
  });

  testWidgets('stages: four rows, the range for each and a short caveat', (
    t,
  ) async {
    await withClock(_clock, () async {
      await _pump(t, HsSleepPage(data: data(_today), embedded: true));
      final rows = sleepStageRows(night());
      expect(rows.map((r) => r.stage), [
        SleepStage.deep,
        SleepStage.light,
        SleepStage.rem,
        SleepStage.awake,
      ]);
      for (final r in rows) {
        expect(r.text, isNotEmpty);
        expect(r.minutes, greaterThan(0));
        expect(find.text(r.text), findsOneWidget, reason: '${r.stage}');
      }
      expect(find.text('Deep'), findsOneWidget);
      expect(find.text('Awake'), findsOneWidget);
      expect(find.textContaining('each is a range'), findsOneWidget);
      // The bars are shares of the night and add up to all of it.
      final fractions = [
        for (final f in t.widgetList<FractionallySizedBox>(
          find.descendant(
            of: _key('hs-sleep-stages'),
            matching: find.byType(FractionallySizedBox),
          ),
        ))
          f.widthFactor!,
      ];
      expect(fractions.length, 4);
      expect(fractions.fold<double>(0, (a, b) => a + b), closeTo(1, 1e-9));
      // Drawn, not only asked for: each fill is that share of its track, in the
      // stage's own colour, on one scale.
      final track = t
          .getSize(
            find
                .descendant(
                  of: _key('hs-sleep-stages'),
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is ColoredBox && w.color == const Color(0xFFECEAE2),
                  ),
                )
                .first,
          )
          .width;
      final want = {
        SleepStage.deep: const Color(0xFF1B3FA0),
        SleepStage.light: const Color(0xFF7FA4F2),
        SleepStage.rem: const Color(0xFF6D3FE0),
        SleepStage.awake: const Color(0xFFE86A1C),
      };
      final total = rows.fold<double>(0, (a, r) => a + r.minutes);
      for (final r in rows) {
        final f = _key('hs-sleep-bar-${r.stage.name}');
        final w = t.getSize(f).width;
        expect(w, greaterThan(1), reason: '${r.stage} bar is drawn');
        expect(
          w / track,
          closeTo(r.minutes / total, .01),
          reason: '${r.stage}',
        );
        expect(t.widget<ColoredBox>(f).color, want[r.stage]);
      }
    });
  });

  testWidgets(
    'last 14 nights: the chart ends on the day, See trend opens sleep',
    (t) async {
      final sem = t.ensureSemantics();
      await withClock(_clock, () async {
        final seen = await _pump(
          t,
          HsSleepPage(data: data(_today, last: 433), embedded: true),
        );
        final chart = t.widget<HsTrendChart>(_key('hs-sleep-chart'));
        expect(chart.raw.length, 14);
        expect(chart.raw.last, 433.0);
        expect(
          find.bySemanticsLabel(
            RegExp(
              'Last 14 nights of sleep, 14 recorded, the latest ${RegExp.escape(hm(433))}',
            ),
          ),
          findsOneWidget,
        );
        final page = await _open(t, seen, _key('hs-sleep-trend'));
        expect(page, isA<HsTrendPage>());
        expect((page as HsTrendPage).metricKey, 'sleep');
      });
      sem.dispose();
    },
  );

  testWidgets('FIX TIMES and NAPS open the same pages for this night', (
    t,
  ) async {
    await withClock(_clock, () async {
      final seen = await _pump(
        t,
        HsSleepPage(data: data(_yesterday), embedded: true),
      );
      final fix = await _open(t, seen, _key('hs-sleep-fix'));
      expect(fix, isA<SleepDetail>());
      expect((fix as SleepDetail).view, SleepView.fix);
      expect(fix.day, _yesterday);
      final naps = await _open(t, seen, _key('hs-sleep-naps'));
      expect(naps, isA<NapsScreen>());
      expect((naps as NapsScreen).day, _yesterday);
    });
  });

  testWidgets('every old tab control has a door, and each opens its page', (
    t,
  ) async {
    await withClock(_clock, () async {
      final seen = await _pump(
        t,
        HsSleepPage(data: data(_today), embedded: true),
      );
      expect(
        await _open(t, seen, _key('hs-sleep-door-plan')),
        isA<HsSleepPlanPage>(),
      );
      expect(
        await _open(t, seen, _key('hs-sleep-door-alarm')),
        isA<AlarmScreen>(),
      );
      expect(
        await _open(t, seen, _key('hs-sleep-door-clock')),
        isA<CircadianDetail>(),
      );
      final more = await _open(t, seen, _key('hs-sleep-door-more'));
      expect(more, isA<SleepDetail>());
      expect((more as SleepDetail).view, SleepView.full);
      expect(more.day, _today);
      expect(more.footer, isNotEmpty, reason: 'the sleep signal rides along');
    });
  });

  testWidgets('the sleep plan page holds the plan', (t) async {
    await _pump(t, const HsSleepPlanPage());
    expect(
      find.byWidgetPredicate((w) => w is WellnessScreen && w.sleepPlanOnly),
      findsOneWidget,
    );
  });

  testWidgets('no band, no Alarm door; a past night has no plan door', (
    t,
  ) async {
    await withClock(_clock, () async {
      final app = AppState.forTesting()..paired = null;
      addTearDown(app.dispose);
      await _pump(t, HsSleepPage(data: data(_older), embedded: true), app: app);
      expect(_key('hs-sleep-door-alarm'), findsNothing);
      expect(_key('hs-sleep-door-plan'), findsNothing);
      expect(_key('hs-sleep-door-clock'), findsOneWidget);
      expect(_key('hs-sleep-door-more'), findsOneWidget);
    });
  });

  testWidgets('a past day: its date, its night, no leftovers', (t) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(
          data: data(_older, n: night(tst: 300), last: 300),
          embedded: true,
        ),
      );
      expect(_drawn('NIGHT OF'), isTrue);
      expect(_drawn('LAST NIGHT'), isFalse);
      expect(_drawn(hm(300)), isTrue);
      expect(t.widget<HsTrendChart>(_key('hs-sleep-chart')).raw.last, 300.0);
    });
  });

  testWidgets('SleepDetail(day:) is this page under the shipped look', (
    t,
  ) async {
    await withClock(_clock, () async {
      await _pump(t, const SleepDetail(day: _yesterday));
      expect(find.byType(HsSleepPage), findsOneWidget);
      expect(t.widget<HsSleepPage>(find.byType(HsSleepPage)).day, _yesterday);
    });
  });

  testWidgets('stepping a day clears the night, then draws that day only', (
    t,
  ) async {
    await withClock(_clock, () async {
      final wants = <String?>[];
      final held = Completer<SleepData>();
      Future<SleepData> loader(String? want) {
        wants.add(want);
        if (want == _yesterday) return held.future;
        return Future.value(data(_today));
      }

      await _pump(t, HsSleepPage(loader: loader, embedded: true));
      expect(find.text('A USUAL NIGHT'), findsOneWidget);
      await t.tap(_key('hs-sleep-day-back'));
      await _settle(t);
      expect(wants.last, _yesterday);
      expect(
        find.text('A USUAL NIGHT'),
        findsNothing,
        reason: 'the night just left is not drawn under the new date',
      );
      expect(_key('hs-sleep-hero'), findsNothing);
      expect(find.byType(LoadingCards), findsOneWidget);
      held.complete(data(_yesterday, n: night(tst: 300), last: 300));
      await _settle(t);
      expect(_drawn('NIGHT OF'), isTrue);
      expect(_drawn(hm(300)), isTrue);
      expect(find.text('SHORTER THAN USUAL'), findsOneWidget);
    });
  });

  testWidgets('a failed read is not "no sleep", and Try again reads again', (
    t,
  ) async {
    await withClock(_clock, () async {
      var calls = 0;
      Future<SleepData> loader(String? w) async {
        if (++calls == 1) throw StateError('db busy');
        return data(_today);
      }

      await _pump(t, HsSleepPage(loader: loader, embedded: true));
      expect(find.text('No night to show'), findsNothing);
      expect(_key('hs-sleep-hero'), findsNothing);
      final retry = find.textContaining(
        RegExp('try again', caseSensitive: false),
      );
      expect(retry, findsWidgets);
      await t.tap(retry.first);
      await _settle(t);
      expect(calls, 2);
      expect(_key('hs-sleep-hero'), findsOneWidget);
    });
  });

  testWidgets('one failed re-read keeps the night, says so, and retries', (
    t,
  ) async {
    await withClock(_clock, () async {
      var fail = false;
      var calls = 0;
      Future<SleepData> loader(String? w) async {
        calls++;
        if (fail) throw StateError('db busy');
        return data(_today);
      }

      final app = AppState.forTesting()..paired = PairedDevice('band', null);
      addTearDown(app.dispose);
      await _pump(t, HsSleepPage(loader: loader, embedded: true), app: app);
      expect(_key('hs-sleep-hero'), findsOneWidget);
      fail = true;
      app.insightsRevision.value += 1;
      await _settle(t);
      expect(_key('hs-sleep-hero'), findsOneWidget, reason: 'the night stays');
      expect(find.text('A USUAL NIGHT'), findsOneWidget);
      expect(_key('hs-sleep-refresh-failed'), findsOneWidget);
      fail = false;
      final before = calls;
      await t.tap(
        find.descendant(
          of: _key('hs-sleep-refresh-failed'),
          matching: find.byType(TextButton),
        ),
      );
      await _settle(t);
      expect(calls, before + 1);
      expect(_key('hs-sleep-refresh-failed'), findsNothing);
    });
  });

  testWidgets('the state words: still arriving, held over, your own times', (
    t,
  ) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(data: data(_today, provisional: true), embedded: true),
      );
      expect(_drawn('still being worked out'), isTrue);
      await _pump(
        t,
        HsSleepPage(
          data: data(_yesterday, latest: _yesterday, heldOver: _yesterday),
          embedded: true,
        ),
      );
      expect(_drawn('Last scored night'), isTrue);
      await _pump(
        t,
        HsSleepPage(
          data: data(_today, n: night(source: 'manual')),
          embedded: true,
        ),
      );
      expect(_drawn('You set this window'), isTrue);
    });
  });

  testWidgets('no night: the reason in its own words, never a zero', (t) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(
          data: data(_today, n: {'sleep_source': 'rejected'}),
          embedded: true,
        ),
      );
      expect(find.text('Marked as not sleep'), findsOneWidget);
      expect(_key('hs-sleep-hero'), findsNothing);
      expect(_key('hs-sleep-fix'), findsOneWidget);
      expect(_key('hs-sleep-naps'), findsOneWidget);
      await _pump(
        t,
        HsSleepPage(
          data: data(
            _today,
            n: {
              'sleep_source': 'manual',
              'has_sleep': false,
              'absence_reason': 'off_wrist',
            },
          ),
          embedded: true,
        ),
      );
      expect(find.textContaining('Your times are saved'), findsOneWidget);
      // A day with only a nap says so.
      await _pump(
        t,
        HsSleepPage(
          data: data(
            _today,
            n: {
              'periods': [
                {'is_main': false, 'duration_min': 45},
              ],
            },
          ),
          embedded: true,
        ),
      );
      expect(find.text('No night to show'), findsOneWidget);
      expect(_drawn('Naps this day: ${hm(45)} asleep.'), isTrue);
    });
  });

  testWidgets('whole at 1.3: nothing overflows, every control is there', (
    t,
  ) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(
          data: data(_today, n: night(tst: 300), last: 300),
          embedded: true,
        ),
        scale: 1.3,
      );
      expect(t.takeException(), isNull);
      for (final k in [
        'hs-sleep-hero',
        'hs-sleep-stages',
        'hs-sleep-chart',
        'hs-sleep-fix',
        'hs-sleep-naps',
        'hs-sleep-door-more',
      ]) {
        expect(_key(k), findsOneWidget, reason: k);
      }
      expect(find.text('SHORTER THAN USUAL'), findsOneWidget);
    });
  });

  // ── review round 1 ──

  Future<(_App, SleepFakeRepo)> pumpRejected(
    WidgetTester t, {
    Completer<void>? gate,
  }) async {
    final repo = SleepFakeRepo(night: (d) => rejectedNight());
    final app = _App()..repo = repo;
    addTearDown(app.dispose);
    app.onClear = () => gate!.future;
    await _pump(t, const HsSleepPage(embedded: true), app: app);
    return (app, repo);
  }

  testWidgets('a correction that throws after Back is told on the Sleep page', (
    t,
  ) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      final gate = Completer<void>();
      await pumpRejected(t, gate: gate);
      expect(
        _words('hs-sleep-fix', RegExp('undo', caseSensitive: false)),
        findsOneWidget,
        reason: 'a night marked not sleep offers UNDO',
      );
      await t.tap(_key('hs-sleep-fix'));
      await _settle(t);
      // Back while "Re-analysing the night" is running.
      Navigator.of(t.element(find.byType(HsSleepPage, skipOffstage: false))).pop();
      await _settle(t);
      expect(_key('hs-sleep-correction-failed'), findsNothing);
      gate.completeError(StateError('write failed'));
      await _settle(t);
      expect(_key('hs-sleep-correction-failed'), findsOneWidget);
      expect(_drawn(kSleepNotSaved), isTrue);
      expect(_drawn('write failed'), isFalse, reason: 'no raw error text');
      // Nothing was saved: re-analysing would "work" and hide that.
      expect(find.text('Try again'), findsNothing);
      await t.tap(_key('hs-sleep-correction-retry'));
      await _settle(t);
      expect(_key('hs-sleep-correction-failed'), findsNothing);
    });
    sleepCorrectionFailures.clearAll();
  });

  testWidgets(
    'a correction that was not applied (run busy) is told after Back',
    (t) async {
      sleepCorrectionFailures.clearAll();
      await withClock(_clock, () async {
        final gate = Completer<void>();
        await pumpRejected(t, gate: gate);
        await t.tap(_key('hs-sleep-fix'));
        await _settle(t);
        Navigator.of(t.element(find.byType(HsSleepPage, skipOffstage: false))).pop();
        await _settle(t);
        // The write returns; the forced re-derive was skipped, so the night is
        // still the rejected one.
        gate.complete();
        await _settle(t);
        expect(_key('hs-sleep-correction-failed'), findsOneWidget);
        expect(_drawn('the night was not worked out again'), isTrue);
      });
      sleepCorrectionFailures.clearAll();
    },
  );

  testWidgets('Try again re-analyses once at a time, says if it fails again', (
    t,
  ) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      final repo = SleepFakeRepo(night: (d) => rejectedNight());
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      final run = Completer<bool>();
      app.onRederive = () => run.future;
      sleepCorrectionFailures.set(_today, kSleepNotReworked);
      await _pump(t, const HsSleepPage(embedded: true), app: app);
      expect(_drawn(kSleepNotReworked),
          isTrue);
      expect(_drawn('Re-analyze everything'), isFalse);
      await t.tap(_key('hs-sleep-correction-retry'));
      await t.pump();
      expect(app.rederives, 1);
      expect(_key('hs-sleep-correction-retry'), findsNothing,
          reason: 'no second run while one is going');
      expect(_key('hs-sleep-correction-working'), findsOneWidget);
      run.complete(false);
      await _settle(t);
      expect(_key('hs-sleep-correction-failed'), findsOneWidget,
          reason: 'it failed again and says so');
      expect(_key('hs-sleep-correction-retry'), findsOneWidget);
      app.onRederive = () async => true;
      await t.tap(_key('hs-sleep-correction-retry'));
      await _settle(t);
      expect(app.rederives, 2);
      expect(_key('hs-sleep-correction-failed'), findsNothing);
    });
    sleepCorrectionFailures.clearAll();
  });

  testWidgets('a failure with the Sleep page gone is shown when it opens', (
    t,
  ) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      sleepCorrectionFailures.set(_today, 'Earlier failure');
      final repo = SleepFakeRepo(night: (d) => rejectedNight());
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      await _pump(t, const HsSleepPage(embedded: true), app: app);
      expect(_key('hs-sleep-correction-failed'), findsOneWidget);
      expect(_drawn('Earlier failure'), isTrue);
    });
    sleepCorrectionFailures.clearAll();
  });

  testWidgets('the fix page for real: Undo on a rejected night, failure said', (
    t,
  ) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      final gate = Completer<void>();
      final repo = SleepFakeRepo(night: (d) => rejectedNight());
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      app.onClear = () => gate.future;
      await _pump(
        t,
        const SleepDetail(day: _today, view: SleepView.fix),
        app: app,
      );
      final undo = find.textContaining('Undo');
      expect(undo, findsOneWidget);
      await t.tap(undo);
      await _settle(t);
      expect(_drawn('Re-analysing the night'), isTrue);
      gate.completeError(StateError('no luck'));
      await _settle(t);
      expect(_drawn('That correction has not been applied'), isTrue);
      expect(_drawn('no luck'), isTrue);
    });
    sleepCorrectionFailures.clearAll();
  });

  testWidgets('the fix page for real: the buttons of a night', (t) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        SleepDetail(data: data(_today), day: _today, view: SleepView.fix),
      );
      expect(_drawn('FIX TIMES'), isTrue);
      expect(find.text('Not sleep'), findsOneWidget);
      expect(find.text('Set the times myself'), findsOneWidget);
      expect(find.text('Back to automatic'), findsNothing);
      await _pump(
        t,
        SleepDetail(
          key: const ValueKey('manual'),
          data: data(_today, n: night(source: 'manual')),
          day: _today,
          view: SleepView.fix,
        ),
      );
      expect(find.text('Change the times'), findsOneWidget);
      expect(find.text('Back to automatic'), findsOneWidget);
      expect(find.text('Set the times myself'), findsNothing);
    });
  });

  testWidgets('a night with a length but no times: the fix page says why', (
    t,
  ) async {
    await withClock(_clock, () async {
      final n = night()
        ..remove('onset_ts')
        ..remove('wake_ts');
      await _pump(
        t,
        SleepDetail(
          data: data(_today, n: n),
          day: _today,
          view: SleepView.fix,
        ),
      );
      expect(_key('hs-fix-no-times'), findsOneWidget);
      expect(find.text('Set the times myself'), findsOneWidget);
    });
  });

  testWidgets('a past night does not carry the newest night\'s signal', (
    t,
  ) async {
    await withClock(_clock, () async {
      Future<void> body(String day) async {
        await _pump(
          t,
          SleepDetail(
            key: ValueKey(day),
            data: data(day),
            day: day,
            view: SleepView.full,
            footer: [Container(key: const ValueKey('hs-test-signal'))],
          ),
        );
      }

      await body(_today);
      expect(_key('hs-test-signal'), findsOneWidget);
      await body(_older);
      expect(_key('hs-test-signal'), findsNothing);
    });
  });

  testWidgets('a failed trend read is said, never "no nights"', (t) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(data: data(_today, failed: {'sleep'}), embedded: true),
      );
      expect(_key('hs-sleep-hero'), findsOneWidget, reason: 'the night stays');
      expect(_key('hs-sleep-chart-failed'), findsOneWidget);
      expect(_key('hs-sleep-chart'), findsNothing);
      expect(find.text('USUAL NOT READ'), findsOneWidget);
      expect(find.text('BUILDING YOUR USUAL'), findsNothing);
      expect(_drawn('Not enough nights'), isFalse);
    });
  });

  testWidgets('through the repository: one failed side read keeps the night', (
    t,
  ) async {
    await withClock(_clock, () async {
      final repo = SleepFakeRepo(
        night: (d) => night(),
        failCharts: {'sleep', 'unobserved_min'},
      );
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      await _pump(t, const HsSleepPage(embedded: true), app: app);
      expect(_key('hs-sleep-hero'), findsOneWidget);
      expect(_key('hs-sleep-chart-failed'), findsOneWidget);
      expect(
        _drawn('of the time'),
        isFalse,
        reason: 'no share when the unwatched time could not be read',
      );
      expect(find.text('No night to show'), findsNothing);
    });
  });

  testWidgets('part of the bed time unwatched: "of the time we watched"', (
    t,
  ) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(data: data(_today, unobserved: 30), embedded: true),
      );
      expect(_drawn('Asleep 95% of the time we watched.'), isTrue);
      expect(_drawn('in bed.'), isFalse);
    });
  });

  testWidgets('other sleep in the day: the Plus line', (t) async {
    await withClock(_clock, () async {
      final n = night(
        extra: {
          'total_asleep_min': 470,
          'periods': [
            {'is_main': false, 'duration_min': 54},
          ],
        },
      );
      await _pump(t, HsSleepPage(data: data(_today, n: n), embedded: true));
      expect(
        _drawn('Plus ${hm(54)} of other sleep, ${hm(470)} in all'),
        isTrue,
      );
    });
  });

  testWidgets('a missed night offers I WAS ASLEEP, not an undo icon', (
    t,
  ) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(
          data: data(_today, n: {'sleep_source': 'auto', 'has_sleep': false}),
          embedded: true,
        ),
      );
      expect(
        _words('hs-sleep-fix', RegExp('i was asleep', caseSensitive: false)),
        findsOneWidget,
      );
      expect(findGlyph(LucideIcons.undo2), findsNothing);
    });
  });

  testWidgets('resume re-reads the night', (t) async {
    await withClock(_clock, () async {
      var calls = 0;
      Future<SleepData> loader(String? w) async {
        calls++;
        return data(_today);
      }

      await _pump(t, HsSleepPage(loader: loader, embedded: true));
      final before = calls;
      WidgetsBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      await _settle(t);
      expect(calls, before + 1);
    });
  });

  testWidgets('a rebuild after midnight re-reads the night', (t) async {
    var now = DateTime(2026, 11, 24, 23, 59);
    await withClock(Clock(() => now), () async {
      var calls = 0;
      Future<SleepData> loader(String? w) async {
        calls++;
        return data(_today);
      }

      await _pump(t, HsSleepPage(loader: loader, embedded: true));
      final before = calls;
      now = DateTime(2026, 11, 25, 0, 1);
      // Anything that rebuilds the page: a note for another night.
      sleepCorrectionFailures.set('2026-01-01', kSleepNotSaved);
      addTearDown(sleepCorrectionFailures.clearAll);
      await _settle(t);
      expect(calls, greaterThan(before));
    });
  });

  testWidgets('the day turning, with nothing else happening, re-reads', (
    t,
  ) async {
    var now = DateTime(2026, 11, 24, 23, 59, 58);
    await withClock(Clock(() => now), () async {
      var calls = 0;
      Future<SleepData> loader(String? w) async {
        calls++;
        return data(_today);
      }

      await _pump(t, HsSleepPage(loader: loader, embedded: true));
      final before = calls;
      now = DateTime(2026, 11, 25, 0, 0, 1);
      await t.pump(const Duration(seconds: 5));
      await t.pump(const Duration(seconds: 1));
      expect(calls, greaterThan(before));
    });
  });

  testWidgets('midnight is waited for afresh after the phone slept', (t) async {
    var now = DateTime(2026, 11, 24, 20);
    await withClock(Clock(() => now), () async {
      var calls = 0;
      Future<SleepData> loader(String? w) async {
        calls++;
        return data(_today);
      }

      await _pump(t, HsSleepPage(loader: loader, embedded: true));
      // Asleep until just before midnight: its timers did not move.
      now = DateTime(2026, 11, 24, 23, 59, 58);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _settle(t);
      final before = calls;
      now = DateTime(2026, 11, 25, 0, 0, 1);
      await t.pump(const Duration(seconds: 5));
      await t.pump(const Duration(seconds: 1));
      expect(calls, greaterThan(before));
    });
  });

  testWidgets('a slow older read landing after a newer one is dropped', (
    t,
  ) async {
    await withClock(_clock, () async {
      final slow = Completer<SleepData>();
      var calls = 0;
      Future<SleepData> loader(String? w) {
        calls++;
        if (calls == 1) return slow.future;
        return Future.value(data(_today, n: night(tst: 300), last: 300));
      }

      final app = AppState.forTesting()..paired = PairedDevice('band', null);
      addTearDown(app.dispose);
      await _pump(t, HsSleepPage(loader: loader, embedded: true), app: app);
      app.insightsRevision.value += 1;
      await _settle(t);
      expect(_drawn(hm(300)), isTrue);
      slow.complete(data(_today, n: night(tst: 480), last: 480));
      await _settle(t);
      expect(_drawn(hm(300)), isTrue, reason: 'the newer read stays');
      expect(_drawn(hm(480)), isFalse);
    });
  });

  testWidgets('closing FIX TIMES or NAPS reads the night again', (t) async {
    await withClock(_clock, () async {
      var calls = 0;
      Future<SleepData> loader(String? w) async {
        calls++;
        return data(_today);
      }

      final seen = await _pump(t, HsSleepPage(loader: loader, embedded: true));
      var before = calls;
      await _open(t, seen, _key('hs-sleep-fix'));
      expect(calls, greaterThan(before), reason: 'after FIX TIMES');
      before = calls;
      await _open(t, seen, _key('hs-sleep-naps'));
      expect(calls, greaterThan(before), reason: 'after NAPS');
    });
  });

  testWidgets('the guide for fixing times starts at FIX TIMES on this look', (
    t,
  ) async {
    expect(kHsDarkOnly, isTrue);
    final g = fixSleepTimesGuide;
    final steps = g.variants.first.steps;
    expect(steps.first.id, 'open-fix-times');
    await withClock(_clock, () async {
      await _pump(t, HsSleepPage(data: data(_today), embedded: true));
      var ctx = t.element(find.byType(HsSleepPage));
      var l = AppLocalizations.of(ctx)!;
      expect(steps[0].target.resolve(ctx, l), isA<TargetFound>());
      await _pump(
        t,
        SleepDetail(data: data(_today), day: _today, view: SleepView.fix),
      );
      ctx = t.element(find.byType(SleepDetail));
      l = AppLocalizations.of(ctx)!;
      expect(steps[1].target.resolve(ctx, l), isA<TargetFound>());
    });
  });

  // ── review round 2 ──

  testWidgets('two quick corrections: the first one\'s late failure is ignored', (
    t,
  ) async {
    sleepCorrectionFailures.clearAll();
    final first = sleepCorrectionFailures.begin(_today);
    final second = sleepCorrectionFailures.begin(_today);
    sleepCorrectionFailures.took(_today, second);
    sleepCorrectionFailures.fail(_today, first, kSleepNotReworked);
    expect(sleepCorrectionFailures.value, isEmpty);
    // And the other way: a late success of the first does not clear the
    // newest one's failure.
    sleepCorrectionFailures.fail(_today, second, kSleepNotSaved);
    sleepCorrectionFailures.took(_today, first);
    expect(sleepCorrectionFailures.value[_today], kSleepNotSaved);
    sleepCorrectionFailures.clearAll();
  });

  testWidgets('a correction that took clears an earlier warning for the night', (
    t,
  ) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      final gate = Completer<void>();
      final repo = SleepFakeRepo(night: (d) => rejectedNight());
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      app.onClear = () => gate.future;
      sleepCorrectionFailures.set(_today, kSleepNotReworked);
      await _pump(t, const SleepDetail(day: _today, view: SleepView.fix),
          app: app);
      await t.tap(find.textContaining('Undo'));
      await _settle(t);
      // The re-derive worked: the night is no longer rejected.
      repo.night = (d) => night();
      gate.complete();
      await _settle(t);
      expect(sleepCorrectionFailures.value, isEmpty);
    });
    sleepCorrectionFailures.clearAll();
  });

  test('only a warning a re-analysis can answer waits for one', () {
    sleepCorrectionFailures.clearAll();
    sleepCorrectionFailures.set(_today, kSleepNotReworked);
    sleepCorrectionFailures.set(_yesterday, kSleepNotSaved);
    expect(sleepCorrectionFailures.waiting.keys, [_today]);
    sleepCorrectionFailures.clearAll();
  });

  test('a correction from before a reset cannot answer for one after it', () {
    sleepCorrectionFailures.clearAll();
    final old = sleepCorrectionFailures.begin(_today);
    sleepCorrectionFailures.clearAll();
    final now = sleepCorrectionFailures.begin(_today);
    sleepCorrectionFailures.fail(_today, now, kSleepNotReworked);
    sleepCorrectionFailures.took(_today, old);
    expect(sleepCorrectionFailures.value, {_today: kSleepNotReworked});
    sleepCorrectionFailures.clearAll();
  });

  testWidgets('reset clears the store', (t) async {
    SharedPreferences.setMockInitialValues({});
    sleepCorrectionFailures.set(_today, kSleepNotReworked);
    // Not awaited: the store is cleared first, and the rest of the wipe asks
    // the platform, which never answers here.
    unawaited(hsForgetOverlay().catchError((Object _) {}));
    await t.pump();
    expect(sleepCorrectionFailures.value, isEmpty);
  });

  testWidgets('latest night moves while the fix page is open: the tab follows', (
    t,
  ) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      var latest = _today;
      final wants = <String?>[];
      Future<SleepData> loader(String? w) async {
        wants.add(w);
        final day = w ?? latest;
        return data(day, latest: latest);
      }

      final seen = await _pump(t, HsSleepPage(loader: loader, embedded: true));
      expect(find.text('A USUAL NIGHT'), findsOneWidget);
      latest = _yesterday;
      await _open(t, seen, _key('hs-sleep-fix'));
      expect(wants.last, isNull, reason: 'the pin is gone once it closed');
      // The newest night is now yesterday's; the pinned today's would read
      // LAST NIGHT.
      expect(_drawn('NIGHT OF'), isTrue);
      expect(_drawn('LAST NIGHT'), isFalse);
    });
  });

  testWidgets('one failed reload after Back: the next good read lets go', (
    t,
  ) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      var latest = _today;
      var fail = false;
      final wants = <String?>[];
      Future<SleepData> loader(String? w) async {
        wants.add(w);
        if (fail) throw StateError('db busy');
        return data(w ?? latest, latest: latest);
      }

      final seen = await _pump(t, HsSleepPage(loader: loader, embedded: true));
      latest = _yesterday;
      fail = true;
      await _open(t, seen, _key('hs-sleep-fix'));
      expect(_key('hs-sleep-refresh-failed'), findsOneWidget);
      fail = false;
      await t.tap(find.descendant(
        of: _key('hs-sleep-refresh-failed'),
        matching: find.byType(TextButton),
      ));
      await _settle(t);
      expect(wants.last, isNull);
      expect(_drawn('NIGHT OF'), isTrue);
      expect(_drawn('LAST NIGHT'), isFalse);
    });
  });

  testWidgets('a correction made after stepping to another day is still told', (
    t,
  ) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      final gate = Completer<void>();
      final repo = SleepFakeRepo(night: (d) => d == _today ? rejectedNight() : night());
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      app.onClear = () => gate.future;
      await _pump(t, const SleepDetail(day: _today, view: SleepView.fix),
          app: app);
      await t.tap(find.textContaining('Undo'));
      await _settle(t);
      // Step to the day before while it runs, then it finishes unapplied.
      await t.tap(find.byWidgetPredicate(
        (w) =>
            isGlyph(w, LucideIcons.chevronLeft) && glyphSize(w) == 20,
      ));
      await _settle(t);
      gate.complete();
      await _settle(t);
      expect(sleepCorrectionFailures.value[_today], kSleepNotReworked);
    });
    sleepCorrectionFailures.clearAll();
  });

  final stepBack = find.byWidgetPredicate(
    (w) => isGlyph(w, LucideIcons.chevronLeft) && glyphSize(w) == 20,
  );

  testWidgets('stepping away during the read after a correction that worked: '
      'no false warning', (t) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      var undone = false;
      final repo = SleepFakeRepo(
        night: (d) => d == _today && !undone ? rejectedNight() : night(),
      );
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      final edited = Completer<void>();
      final other = Completer<void>();
      app.onClear = () async {
        undone = true;
        repo.hold = (d) => d == _today ? edited.future : other.future;
      };
      await _pump(t, const SleepDetail(day: _today, view: SleepView.fix),
          app: app);
      await t.tap(find.textContaining('Undo'));
      await _settle(t);
      await t.tap(stepBack);
      await _settle(t);
      edited.complete();
      await _settle(t);
      expect(sleepCorrectionFailures.value, isEmpty);
      other.complete();
      await _settle(t);
      expect(sleepCorrectionFailures.value, isEmpty);
    });
    sleepCorrectionFailures.clearAll();
  });

  testWidgets('a correction that was not saved is never shown under another '
      'night', (t) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      final gate = Completer<void>();
      final repo = SleepFakeRepo(
        night: (d) => d == _today ? rejectedNight() : night(),
      );
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      app.onClear = () => gate.future;
      await _pump(t, const SleepDetail(day: _today, view: SleepView.fix),
          app: app);
      await t.tap(find.textContaining('Undo'));
      await _settle(t);
      await t.tap(stepBack);
      await _settle(t);
      gate.completeError(StateError('disk'));
      await _settle(t);
      expect(find.text('That correction has not been applied'), findsNothing);
      expect(sleepCorrectionFailures.value, {_today: kSleepNotSaved});
    });
    sleepCorrectionFailures.clearAll();
  });

  testWidgets('the edited day stays pinned after a correction', (t) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      final gate = Completer<void>();
      final repo = SleepFakeRepo(night: (d) => rejectedNight());
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      app.onClear = () => gate.future;
      await _pump(t, const SleepDetail(view: SleepView.fix), app: app);
      await t.tap(find.textContaining('Undo'));
      await _settle(t);
      // The correction moves "last night" to the day before.
      repo.todayDay = _yesterday;
      gate.complete();
      await _settle(t);
      expect(repo.readDays.last, _today,
          reason: 'the night that was edited is the one read again');
    });
    sleepCorrectionFailures.clearAll();
  });

  testWidgets('Try again closes: the result still reaches the store', (t) async {
    sleepCorrectionFailures.clearAll();
    await withClock(_clock, () async {
      final repo = SleepFakeRepo(night: (d) => rejectedNight());
      final app = _App()..repo = repo;
      addTearDown(app.dispose);
      final run = Completer<bool>();
      app.onRederive = () => run.future;
      sleepCorrectionFailures.set(_today, kSleepNotReworked);
      await _pump(t, const HsSleepPage(embedded: true), app: app);
      await t.tap(_key('hs-sleep-correction-retry'));
      await t.pump();
      await t.pumpWidget(const SizedBox());
      run.complete(true);
      await t.pump();
      expect(sleepCorrectionFailures.value, isEmpty);
    });
    sleepCorrectionFailures.clearAll();
  });

  testWidgets('the guide points at UNDO on a rejected night', (t) async {
    final steps = fixSleepTimesGuide.variants.first.steps;
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(data: data(_today, n: rejectedNight()), embedded: true),
      );
      final ctx = t.element(find.byType(HsSleepPage));
      expect(steps[0].target.resolve(ctx, AppLocalizations.of(ctx)!),
          isA<TargetFound>());
    });
  });
}
