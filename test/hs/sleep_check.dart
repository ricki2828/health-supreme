// Health Supreme's Sleep page: what it draws, where each old control went, and
// what a failed read, a day step and a past day do. Synthetic data only. No
// _test suffix: it runs from flag_off_check.dart, the look that ships.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/sleep_one.dart';
import 'package:openstrap_edge/hs/trend_chart.dart' show HsTrendChart;
import 'package:openstrap_edge/hs/trend_page.dart' show HsTrendPage;
import 'package:openstrap_edge/hs/trend_rule.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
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
import 'package:provider/provider.dart';

import '../support/bundled_fonts.dart';

const _today = '2026-11-24';
const _yesterday = '2026-11-23';
const _older = '2026-11-22';

final _clock = Clock.fixed(DateTime(2026, 11, 24, 9));
final _onset = DateTime(2026, 11, 23, 23, 7).millisecondsSinceEpoch ~/ 1000;

/// The picture's night, in order: light, deep, light, REM, light, deep, a wake,
/// light, REM, a wake, light, REM (minutes).
const _segments = [
  ('light', 18), ('deep', 42), ('light', 50), ('rem', 22), ('light', 58),
  ('deep', 46), ('wake', 8), ('light', 56), ('rem', 34), ('wake', 12),
  ('light', 50), ('rem', 40),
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
}) => SleepData(
  day: day,
  latestDay: latest,
  days: days,
  night: n ?? night(),
  tstSeries: series(day, nights, last: last),
  provisional: provisional,
  heldOver: heldOver,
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
      expect(
        hsStripRuns(data(_today).stages).map((r) => r.stage).toList(),
        [
          SleepStage.light, SleepStage.deep, SleepStage.light, SleepStage.rem,
          SleepStage.light, SleepStage.deep, SleepStage.awake, SleepStage.light,
          SleepStage.rem, SleepStage.awake, SleepStage.light, SleepStage.rem,
        ],
      );
    });
    sem.dispose();
  });

  testWidgets('a night with totals and no timeline: blocks, and it says so', (
    t,
  ) async {
    final sem = t.ensureSemantics();
    await withClock(_clock, () async {
      final n = night()..remove('hypnogram');
      await _pump(t, HsSleepPage(data: data(_today, n: n), embedded: true));
      expect(_key('hs-sleep-strip'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('not the order of the night')),
          findsOneWidget);
    });
    sem.dispose();
  });

  testWidgets('a day with no night has no More about this night door', (
    t,
  ) async {
    await withClock(_clock, () async {
      await _pump(
        t,
        HsSleepPage(
            data: data(_today, n: {'sleep_source': 'rejected'}), embedded: true),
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
      final track = t.getSize(find.descendant(
        of: _key('hs-sleep-stages'),
        matching: find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == const Color(0xFFECEAE2)),
      ).first).width;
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
        expect(w / track, closeTo(r.minutes / total, .01), reason: '${r.stage}');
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
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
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
}
