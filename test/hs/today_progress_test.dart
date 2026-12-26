// Today's Progress card: honesty and motion. Synthetic series only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/progress_view.dart';
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/hs/today_usual_view.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:openstrap_edge/ui2/trend.dart' show UsualRange;

List<double?> flat(int n, double v) => List<double?>.filled(n, v);

Widget host(Widget w, {bool still = false}) => MaterialApp(
  theme: buildTheme(Brightness.light),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(c).copyWith(disableAnimations: still),
    child: child!,
  ),
  home: Scaffold(body: ListView(children: [w])),
);

void main() {
  final full = HsProgressSeries(
    recovery: flat(40, 70),
    strain: flat(40, 10),
    rhr: flat(40, 55),
    hrv: flat(40, 60),
    sleepMin: flat(40, 480),
    rhrBand: const UsualRange(50, 60),
    hrvBand: const UsualRange(50, 70),
  );

  test('view: three parts, computed words, no invented numbers', () {
    final v = hsProgressViewOf(full, DateTime(2026, 12, 9));
    expect(v.progress.parts, 3);
    expect(v.loadSub, '100% of your usual week');
    expect(v.line, startsWith('Recovery is good'));
  });

  test('a new install has a dash, not a zero, and says how many parts', () {
    final v = hsProgressViewOf(
      HsProgressSeries(recovery: flat(10, 70), strain: flat(10, 10)),
      DateTime(2026, 12, 9),
    );
    expect(v.progress.score, isNull);
    expect(v.line, '1 of 3 parts so far. Load needs 14 days of history.');
  });

  testWidgets('dash shows an em dash and no delta chip', (t) async {
    await t.pumpWidget(
      host(
        HsTodayProgress(
          view: hsProgressViewOf(
            HsProgressSeries(recovery: flat(10, 70)),
            DateTime(2026, 12, 9),
          ),
        ),
        still: true,
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('—'), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_up_rounded), findsNothing);
    expect(find.textContaining('1 of 3 parts so far.'), findsOneWidget);
  });

  testWidgets(
    'reduce motion shows the final score at once and runs no ticker',
    (t) async {
      await t.pumpWidget(
        host(
          HsTodayProgress(view: hsProgressViewOf(full, DateTime(2026, 12, 9))),
          still: true,
        ),
      );
      expect(
        find.text(
          '${hsProgressViewOf(full, DateTime(2026, 12, 9)).progress.score}',
        ),
        findsWidgets,
      );
      expect(t.binding.transientCallbackCount, 0);
    },
  );

  testWidgets('with motion the count-up ends on the real score', (t) async {
    final v = hsProgressViewOf(full, DateTime(2026, 12, 9));
    await t.pumpWidget(host(HsTodayProgress(view: v)));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 1600));
    expect(find.text('${v.progress.score}'), findsWidgets);
  });

  testWidgets('one number and one line: no grid, no part rows', (t) async {
    await t.pumpWidget(
      host(
        HsTodayProgress(view: hsProgressViewOf(full, DateTime(2026, 12, 9))),
        still: true,
      ),
    );
    expect(
      find.text('Recovery is good. Load is on track, 100% of your usual week.'),
      findsOneWidget,
    );
    expect(find.textContaining('WHAT MAKES'), findsNothing);
    expect(find.textContaining('PARTS'), findsNothing);
    expect(find.text('Sleep'), findsNothing);
  });

  testWidgets('no change over the week draws no delta chip', (t) async {
    final v = hsProgressViewOf(full, DateTime(2026, 12, 9));
    expect(v.delta, 0);
    await t.pumpWidget(host(HsTodayProgress(view: v), still: true));
    expect(find.byIcon(Icons.keyboard_arrow_up_rounded), findsNothing);
  });

  testWidgets('Load and Health sit behind a tap', (t) async {
    await t.pumpWidget(
      host(
        HsTodayProgress(view: hsProgressViewOf(full, DateTime(2026, 12, 9))),
        still: true,
      ),
    );
    const health = 'HRV in usual · resting HR in usual · 8.0 h sleep';
    expect(find.text(health), findsNothing);
    await t.tap(find.byKey(const ValueKey('hs-progress-parts')));
    await t.pumpAndSettle();
    expect(find.text('LOAD'), findsOneWidget);
    expect(find.text('HEALTH'), findsOneWidget);
    expect(find.text('100% of your usual week'), findsOneWidget);
    expect(find.text(health), findsOneWidget);
  });

  testWidgets('while the night settles: no recovery verdict and no change', (
    t,
  ) async {
    final s = HsProgressSeries(
      recovery: [...flat(39, 70), 20],
      strain: flat(40, 10),
      rhr: flat(40, 55),
      hrv: flat(40, 60),
      sleepMin: flat(40, 480),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(50, 70),
    );
    final v = hsProgressViewOf(s, DateTime(2026, 12, 9));
    expect(v.delta, isNot(0));
    await t.pumpWidget(
      host(
        HsTodayProgress(
          view: v,
          night: HsHomeToday(
            night: HsNight.settling,
            settlesAt: DateTime(2026, 12, 9, 7, 30),
            now: DateTime(2026, 12, 9, 6, 45),
          ),
        ),
        still: true,
      ),
    );
    expect(find.textContaining('Recovery is'), findsNothing);
    expect(find.textContaining('vs last week'), findsNothing);
    expect(
      find.text(
        'Overnight figures still settling. '
        'Load is on track, 100% of your usual week.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Still settling · final from'), findsOneWidget);
    expect(find.text('Tue ${v.yesterday}'), findsOneWidget);
  });

  testWidgets('while recovery is held back, the number says so', (t) async {
    // As the app stores it: today's recovery is not there before the night is
    // final, so the score is Load and Health alone.
    final s = HsProgressSeries(
      recovery: [...flat(39, 40), null],
      strain: flat(40, 10),
      rhr: flat(40, 55),
      hrv: flat(40, 60),
      sleepMin: flat(40, 480),
      rhrBand: const UsualRange(50, 60),
      hrvBand: const UsualRange(50, 70),
    );
    final v = hsProgressViewOf(s, DateTime(2026, 12, 9));
    expect(v.progress.score, isNotNull);
    expect(v.yesterday, isNull, reason: 'made from three parts, not two');
    await t.pumpWidget(
      host(
        HsTodayProgress(
          view: v,
          night: const HsHomeToday(night: HsNight.settling),
        ),
        still: true,
      ),
    );
    expect(
      find.text(
        'Overnight figures still settling. Recovery is not in this number '
        'yet. Load is on track, 100% of your usual week. 2 of 3 parts.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining(RegExp(r'^Tue ')), findsNothing);
  });

  testWidgets('with no nights, Health says so as the tiles do', (t) async {
    await t.pumpWidget(
      host(
        HsTodayProgress(
          view: hsProgressViewOf(
            HsProgressSeries(recovery: flat(40, 70), strain: flat(40, 10)),
            DateTime(2026, 12, 9),
          ),
        ),
        still: true,
      ),
    );
    await t.tap(find.byKey(const ValueKey('hs-progress-parts')));
    await t.pumpAndSettle();
    expect(
      find.text('HRV not enough nights · resting HR not enough nights'),
      findsOneWidget,
    );
  });

  // A daily score: an earlier day's number is never shown as today's.
  test('no number today is a dash, whatever earlier days had', () {
    List<double?> stale(double v) => [...flat(35, v), ...List.filled(5, null)];
    final view = hsProgressViewOf(
      HsProgressSeries(
        recovery: stale(70),
        strain: stale(10),
        sleepMin: stale(480),
      ),
      DateTime(2026, 12, 9),
    );
    expect(view.progress.score, isNull);
    expect(view.delta, isNull);
  });

  test('after a gap Load asks for recent days, not for history', () {
    List<double?> stale(double v) => [...flat(35, v), ...List.filled(5, null)];
    final v = hsProgressViewOf(
      HsProgressSeries(
        strain: stale(10),
        rhr: stale(55),
        hrv: stale(60),
        rhrBand: const UsualRange(50, 60),
        hrvBand: const UsualRange(50, 70),
      ),
      DateTime(2026, 12, 9),
    );
    expect(v.loadSub, 'Needs 4 days in the last 7');
  });
}
