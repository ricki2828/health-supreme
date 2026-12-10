// Today's Progress card: honesty and motion. Synthetic series only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/hs/progress_view.dart';
import 'package:openstrap_edge/hs/today_progress.dart';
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
    expect(v.rows.map((r) => r.id), ['recovery', 'load', 'health']);
    expect(v.rows[1].sub, '100% of your usual week');
    expect(v.grid.every((g) => g.count == 7), isTrue);
    expect(v.weekdays.last, 'W'); // 9 Dec 2026 is a Wednesday
    expect(v.sentence.first.text, startsWith('Recovery is good'));
  });

  test('a new install has a dash, not a zero, and says how many parts', () {
    final v = hsProgressViewOf(
      HsProgressSeries(recovery: flat(10, 70), strain: flat(10, 10)),
      DateTime(2026, 12, 9),
    );
    expect(v.progress.score, isNull);
    expect(v.rows[1].score, isNull);
    expect(v.rows[1].sub, contains('14 days'));
    expect(v.sentence.map((s) => s.text).join(), contains('1 of 3 parts'));
  });

  testWidgets('dash shows an en dash and no delta chip', (t) async {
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
    expect(find.text('–'), findsWidgets);
    expect(find.byIcon(Icons.keyboard_arrow_up_rounded), findsNothing);
    expect(find.text('1 OF 3 PARTS'), findsOneWidget);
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

  // Nothing recorded for the last five days: no number for today, one before.
  List<double?> stale(double v) => [...flat(35, v), ...List.filled(5, null)];
  final old = HsProgressSeries(
    recovery: stale(70),
    strain: stale(10),
    rhr: stale(55),
    hrv: stale(60),
    sleepMin: stale(480),
    rhrBand: const UsualRange(50, 60),
    hrvBand: const UsualRange(50, 70),
  );

  testWidgets('no number today: the last real one, with its age', (t) async {
    await t.pumpWidget(
      host(
        HsTodayProgress(view: hsProgressViewOf(old, DateTime(2026, 12, 9))),
        still: true,
      ),
    );
    expect(find.text('88'), findsOneWidget);
    expect(find.text('5 DAYS AGO · 3 OF 3 PARTS'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Progress 88 out of 100, 5 days ago')),
      findsOneWidget,
    );
    // Never as today's: no delta, and today's parts stay empty.
    expect(find.byIcon(Icons.keyboard_arrow_up_rounded), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
    expect(find.text('WHAT MAKES THE –'), findsOneWidget);
  });
}
