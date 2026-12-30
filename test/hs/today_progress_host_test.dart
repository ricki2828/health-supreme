// The Today host re-reads: on new data, on resume, on a new day. Synthetic only.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/hs/today_usual_view.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:provider/provider.dart';

class _App extends Fake implements AppState {
  @override
  final ValueNotifier<int> insightsRevision = ValueNotifier(0);
}

void main() {
  var reads = 0;
  Future<HsProgressSeries?> load() async {
    reads++;
    // First read: nothing for today yet. Later reads: recovery has landed.
    return HsProgressSeries(
      recovery: [...List<double?>.filled(39, 70), reads == 1 ? null : 90],
    );
  }

  Widget tree(_App app) => InheritedProvider<AppState>.value(
    value: app,
    child: MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: Scaffold(
        body: ListView(children: [HsTodayProgressHost(loader: load)]),
      ),
    ),
  );

  setUp(() => reads = 0);

  testWidgets('a revision bump re-reads', (t) async {
    final app = _App();
    await t.pumpWidget(tree(app));
    await t.pumpAndSettle();
    expect(find.textContaining('1 of 3 parts'), findsNothing);
    app.insightsRevision.value++;
    await t.pumpAndSettle();
    expect(find.textContaining('1 of 3 parts'), findsOneWidget);
  });

  testWidgets('coming back to the app re-reads', (t) async {
    await t.pumpWidget(tree(_App()));
    await t.pumpAndSettle();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(find.textContaining('1 of 3 parts'), findsOneWidget);
  });

  testWidgets('a new day re-reads instead of relabelling old data', (t) async {
    var now = DateTime(2026, 12, 9, 23, 59);
    await withClock(Clock(() => now), () async {
      final app = _App();
      await t.pumpWidget(tree(app));
      await t.pumpAndSettle();
      now = DateTime(2026, 12, 10, 0, 1);
      await t.pumpWidget(tree(app));
      await t.pumpAndSettle();
      expect(reads, 2);
    });
  });

  testWidgets('the time goes when it has come, with the screen left open', (
    t,
  ) async {
    var now = DateTime(2026, 12, 9, 7, 20);
    await withClock(Clock(() => now), () async {
      await t.pumpWidget(
        InheritedProvider<AppState>.value(
          value: _App(),
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                children: [
                  HsTodayProgressHost(
                    loader: load,
                    home: HsHomeToday(
                      night: HsNight.settling,
                      settlesAt: DateTime(2026, 12, 9, 7, 30),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('final from'), findsOneWidget);
      now = DateTime(2026, 12, 9, 7, 31);
      await t.pump(const Duration(minutes: 11));
      expect(find.textContaining('final from'), findsNothing);
      expect(
        find.textContaining('final after the next strap sync'),
        findsOneWidget,
      );
    });
  });

  testWidgets('a measure that fails after midnight does not carry yesterday', (
    t,
  ) async {
    var now = DateTime(2026, 11, 23, 23, 50);
    List<double?> flat(double v, double last) => [
      ...List<double?>.filled(39, v),
      last,
    ];
    var n = 0;
    Future<HsProgressSeries?> twice() async {
      n++;
      return HsProgressSeries(
        recovery: n == 1 ? flat(70, 88) : const [],
        strain: flat(8, 8),
        rhr: flat(55, 55),
        hrv: flat(57, 57),
        sleepMin: flat(430, 430),
        failed: n == 1 ? const {} : const {'readiness'},
      );
    }

    Widget host(_App app) => InheritedProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(children: [HsTodayProgressHost(loader: twice)]),
        ),
      ),
    );
    await withClock(Clock(() => now), () async {
      final app = _App();
      await t.pumpWidget(host(app));
      await t.pumpAndSettle();
      expect(find.text('88'), findsWidgets);
      now = DateTime(2026, 11, 24, 0, 10);
      await t.pumpWidget(host(app));
      await t.pumpAndSettle();
      expect(n, 2);
      // Yesterday's 88 is not today's recovery.
      expect(find.text('88'), findsNothing);
    });
  });

  group('the rings come back when the usual grid has nothing', () {
    Widget hostWith({
      Future<HsProgressSeries?> Function()? loader,
      HsProgressSeries? series,
      required List<bool> seen,
    }) => InheritedProvider<AppState>.value(
      value: _App(),
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: ListView(
            children: [
              HsTodayProgressHost(
                loader: loader,
                series: series,
                onFallback: seen.add,
              ),
            ],
          ),
        ),
      ),
    );

    testWidgets('a read that is still going asks for nothing', (t) async {
      final seen = <bool>[];
      final never = Completer<HsProgressSeries?>();
      await t.pumpWidget(hostWith(loader: () => never.future, seen: seen));
      await t.pump();
      // Told "no" at once (nothing to show yet), never "yes".
      expect(seen, [false]);
    });

    testWidgets('a null read asks for them', (t) async {
      final seen = <bool>[];
      await t.pumpWidget(hostWith(loader: () async => null, seen: seen));
      await t.pumpAndSettle();
      expect(seen, [false, true]);
    });

    testWidgets('a read that throws asks for them', (t) async {
      final seen = <bool>[];
      await t.pumpWidget(
        hostWith(loader: () async => throw StateError('x'), seen: seen),
      );
      await t.pumpAndSettle();
      expect(seen, [false, true]);
    });

    testWidgets('every key failed: the tiles stay and say so', (t) async {
      final seen = <bool>[];
      await t.pumpWidget(
        hostWith(
          series: const HsProgressSeries(
            failed: {'readiness', 'strain', 'resting_hr', 'hrv', 'sleep'},
          ),
          seen: seen,
        ),
      );
      await t.pumpAndSettle();
      // Injected, so already read: the first answer is the answer.
      expect(seen, [false]);
      // The tiles are there, each saying it could not be read.
      expect(find.text("Couldn't read"), findsNWidgets(4));
    });

    testWidgets('a read with readings does not', (t) async {
      final seen = <bool>[];
      await t.pumpWidget(
        hostWith(
          series: HsProgressSeries(recovery: List<double?>.filled(40, 70)),
          seen: seen,
        ),
      );
      await t.pumpAndSettle();
      expect(seen, [false]);
    });

    testWidgets('fail, past day, back, success: the new Today says no', (
      t,
    ) async {
      final seen = <bool>[];
      await t.pumpWidget(hostWith(loader: () async => null, seen: seen));
      await t.pumpAndSettle();
      expect(seen.last, isTrue);
      // A past day: the host is gone and Home keeps its stale answer.
      await t.pumpWidget(const SizedBox());
      // Today again, now with readings: the first answer is told even though
      // it is "no", which is what clears the stale one.
      final back = <bool>[];
      await t.pumpWidget(
        hostWith(
          series: HsProgressSeries(recovery: List<double?>.filled(40, 70)),
          seen: back,
        ),
      );
      await t.pumpAndSettle();
      expect(back, [false]);
    });
  });
}
