// The Today host re-reads: on new data, on resume, on a new day. Synthetic only.
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/today_progress.dart';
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
}
