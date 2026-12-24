import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/today_progress.dart';
import 'package:openstrap_edge/hs/today_week.dart' show kTileSparkDays;
import 'package:openstrap_edge/hs/trend_rule.dart';
import 'package:openstrap_edge/hs/today_usual.dart';
import 'package:openstrap_edge/hs/today_usual_view.dart';
import 'package:openstrap_edge/hs/progress_inputs.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';
import 'today_usual_fixture.dart';

Widget _host(Widget w, {double scale = 1.0}) => MaterialApp(
  theme: buildTheme(Brightness.light),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(
      c,
    ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
    child: child!,
  ),
  home: Scaffold(body: ListView(children: [w])),
);

void main() {
  final today = DateTime(2026, 11, 24);

  testWidgets('every tile says where the week sits, in words', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    // Real files: outside the test's own clock, or it never finishes.
    await t.runAsync(loadFonts);
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: goodMorning(), today: today)),
    );
    // "in usual," and its range are two texts, so a wrap falls between them.
    expect(
      find.textContaining(RegExp(r'^(in|above|below) usual,$')),
      findsNWidgets(4),
    );
    expect(find.textContaining('Week: '), findsNothing);
    // The number that verdict is about, on every tile and in the spoken label.
    expect(find.textContaining('7-day average '), findsNWidgets(4));
    final spoken = t.ensureSemantics();
    expect(
      find.bySemanticsLabel(RegExp(r'7-day average .*, week: ')),
      findsNWidgets(4),
    );
    spoken.dispose();
    // One line on a 360 phone, but for sleep, whose hours may drop below.
    for (final e in find.textContaining('7-day average ').evaluate()) {
      final words = (e.widget as Text).data!;
      if (words.contains('h')) continue;
      final box = t.getSize(find.text(words).first);
      expect(box.height, lessThan(20), reason: words);
    }
    expect(find.textContaining(RegExp(r'^\d.*–')), findsNWidgets(4));
  });

  testWidgets('a young history says what it needs, never a band', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: earlyDays(), today: today)),
    );
    expect(find.text('Week: building usual'), findsNWidgets(4));
    expect(find.text('Usual after 21 nights, 10 so far'), findsNWidgets(4));
  });

  testWidgets('no reading is a dash and no verdict, at 1.3 without overflow', (
    t,
  ) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final s = HsProgressSeries(
      recovery: List<double?>.filled(40, null)
        ..[10] = 60
        ..[39] = 62,
      hrv: List<double?>.filled(40, null)..[10] = 60,
    );
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: s, today: today), scale: 1.3),
    );
    expect(find.text('—'), findsWidgets);
    expect(find.text('Week: not enough nights'), findsWidgets);
    expect(find.textContaining('7-day average'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('good morning at 1.3: no overflow', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: goodMorning(), today: today), scale: 1.3),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('a failed read says so once, between words, at 1.3', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final g = goodMorning();
    // Only HRV failed: its tile says so once; the others read as usual.
    final s = HsProgressSeries(
      recovery: g.recovery,
      strain: g.strain,
      rhr: g.rhr,
      sleepMin: g.sleepMin,
      failed: const {'hrv'},
    );
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: s, today: today), scale: 1.3),
    );
    expect(t.takeException(), isNull);
    expect(find.text("Couldn't read"), findsOneWidget);
    expect(find.textContaining("couldn't be read"), findsNothing);
  });

  testWidgets('every read failed: the four tiles stay and each says so once', (
    t,
  ) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final fallback = <bool>[];
    const s = HsProgressSeries(
      failed: {'readiness', 'sleep', 'hrv', 'resting_hr', 'strain'},
    );
    await t.pumpWidget(
      _host(
        HsTodayProgressHost(series: s, today: today, onFallback: fallback.add),
        scale: 1.3,
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text("Couldn't read"), findsNWidgets(4));
    // A failure never sends Today to the old glance.
    expect(fallback, [false]);
  });

  testWidgets('no range is cut at the tile edge at 1.3', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: goodMorning(), today: today), scale: 1.3),
    );
    expect(t.takeException(), isNull);
    final ranges = find.textContaining(RegExp(r'^\d.*–'));
    expect(ranges, findsNWidgets(4));
    for (final e in ranges.evaluate()) {
      final box = e.renderObject! as RenderBox;
      final right = box.localToGlobal(Offset(box.size.width, 0)).dx;
      expect(right, lessThanOrEqualTo(360.0));
    }
  });

  testWidgets('a past day shows no Progress hero', (t) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final s = goodMorning();
    await t.pumpWidget(
      _host(HsTodayProgressHost(series: s, today: today, back: 3)),
    );
    await t.pump();
    // No Progress hero on a past day.
    expect(find.text('PROGRESS'), findsNothing);
  });

  testWidgets('a new day answers the week afresh, even with an empty one', (
    t,
  ) async {
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final told = <HsStrainWeek?>[];
    Widget host(int back, HsProgressSeries s) => _host(
      HsTodayProgressHost(
        series: s,
        today: today,
        back: back,
        onWeek: told.add,
      ),
    );
    // No strain at all: the first answer is "no week", and it is still told.
    const empty = HsProgressSeries(recovery: [60, 61]);
    await t.pumpWidget(host(0, empty));
    await t.pump();
    // The week is still told: a week with nothing in it ("—"), not silence.
    expect(told, hasLength(1));
    expect(told.single?.weekText, '—');
    await t.pumpWidget(host(1, empty));
    await t.pump();
    expect(told, hasLength(2));
  });

  test(
    'one failed key keeps what that tile had; the others take the new read',
    () {
      final old = goodMorning();
      final fresh = HsProgressSeries(
        recovery: const [],
        hrv: [for (var i = 0; i < 40; i++) 50.0],
        failed: const {'readiness'},
      );
      final kept = fresh.keepingFailed(old);
      expect(kept.recovery, old.recovery);
      expect(kept.failed, isEmpty);
      expect(kept.hrv, fresh.hrv);
      // Nothing older to keep: still failed, still empty.
      final none = fresh.keepingFailed(const HsProgressSeries());
      expect(none.failed, {'readiness'});
      expect(none.recovery, isEmpty);
    },
  );

  test(
    'a past day reads its own 40 days; today reads the same 40 as before',
    () {
      final s = HsProgressSeries(
        recovery: [for (var i = 0; i < 100; i++) i.toDouble()],
      );
      expect(s.lastDays(kHsScoreDays).recovery, hasLength(40));
      expect(s.lastDays(40).recovery.last, 99);
      final past = s.endingBack(5).lastDays(40);
      expect(past.recovery.last, 94);
      expect(past.recovery, hasLength(40));
      // The score sent to the server reads 40 days, however many Today fetches.
      expect(kHsScoreDays, 40);
    },
  );

  testWidgets('the screen reader hears the week once, never the stored band', (
    t,
  ) async {
    final h = t.ensureSemantics();
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      _host(HsTodayUsualGrid(series: goodMorning(), today: today)),
    );
    final label = t.getSemantics(find.text('RECOVERY')).label;
    expect(label, contains('week:'));
    expect(label, isNot(contains('than usual')));
    expect(label, isNot(contains('no reading today')));
    h.dispose();
  });

  group('a day is read from the whole history, as the trend page reads it', () {
    // 200 days with gaps; today has a reading.
    List<double?> long(double mid) => usualWave(
      200,
      mid,
      6,
      // A ten-day hole far back, and the two days before today missing.
      gaps: {for (var g = 90; g < 100; g++) g, 1, 2},
      last: mid + 1,
    );
    final series = HsProgressSeries(
      recovery: long(64),
      strain: long(9),
      rhr: long(55),
      hrv: long(56),
      sleepMin: long(440),
    );
    const keyOf = {
      HsUsualKey.recovery: 'readiness',
      HsUsualKey.sleep: 'sleep',
      HsUsualKey.hrv: 'hrv',
      HsUsualKey.rhr: 'resting_hr',
    };
    List<double?> listOf(HsUsualKey k) => switch (k) {
      HsUsualKey.recovery => series.recovery,
      HsUsualKey.sleep => series.sleepMin,
      HsUsualKey.hrv => series.hrv,
      HsUsualKey.rhr => series.rhr,
    };

    test(
      'every tile, at every day back, equals the rule on the full series',
      () {
        for (final back in [0, 1, 6, 30, 80, 105, 150]) {
          final day = DateTime(2026, 11, 24 - back);
          final view = hsUsualViewOf(series.endingBack(back), day);
          for (final t in view.tiles) {
            final full = listOf(t.key);
            final r = trendReadingAt(
              full,
              full.length - 1 - back,
              step: trendStepFor(keyOf[t.key]!),
            );
            final w = t.week!;
            expect(w.line7.last, r.headline, reason: '${t.key} back $back');
            expect(w.bandLo.last, r.usual?.lo, reason: '${t.key} back $back');
            expect(w.bandHi.last, r.usual?.hi, reason: '${t.key} back $back');
            expect(
              w.line,
              r.headline == null
                  ? 'Week: not enough nights'
                  : r.usual == null
                  ? 'Week: building usual'
                  : switch (r.side!) {
                      TrendSide.inside => 'Week: in usual',
                      TrendSide.above => 'Week: above usual',
                      TrendSide.below => 'Week: below usual',
                    },
              reason: '${t.key} back $back',
            );
            // The sparkline's band runs across all 28 days where the rule has one.
            expect(w.bandLo, hasLength(kTileSparkDays));
          }
        }
      },
    );

    testWidgets(
      'the DRAWN tile of a past day has that day\'s number and week',
      (t) async {
        t.view.physicalSize = const Size(360 * 2, 1600 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        const back = 3;
        await t.pumpWidget(
          _host(HsTodayProgressHost(series: series, today: today, back: back)),
        );
        await t.pump(const Duration(milliseconds: 800));
        final hrvAt = series.hrv[series.hrv.length - 1 - back]!;
        expect(find.text(hrvAt.round().toString()), findsWidgets);
        final r = trendReadingAt(
          series.hrv,
          series.hrv.length - 1 - back,
          step: trendStepFor('hrv'),
        );
        expect(r.headline, isNotNull);
        final line = switch (r.side!) {
          TrendSide.inside => 'in usual,',
          TrendSide.above => 'above usual,',
          TrendSide.below => 'below usual,',
        };
        expect(find.text(line), findsWidgets);
        // And not today's number, which differs.
        final hrvToday = series.hrv.last!;
        if (hrvToday.round() != hrvAt.round()) {
          expect(find.text(hrvToday.round().toString()), findsNothing);
        }
      },
    );
  });

  test('across midnight a failed key does not carry yesterday as today', () {
    final old = goodMorning();
    for (final failedKey in ['hrv', 'strain']) {
      final fresh = HsProgressSeries(
        recovery: old.recovery,
        sleepMin: old.sleepMin,
        rhr: old.rhr,
        strain: failedKey == 'strain' ? const [] : old.strain,
        hrv: failedKey == 'hrv' ? const [] : old.hrv,
        failed: {failedKey},
      );
      final kept = fresh.keepingFailed(old, daysPassed: 1);
      final list = failedKey == 'hrv' ? kept.hrv : kept.strain;
      final was = failedKey == 'hrv' ? old.hrv : old.strain;
      expect(list, hasLength(was.length + 1));
      expect(list.last, isNull, reason: failedKey);
      expect(list[list.length - 2], was.last, reason: failedKey);
      // The tile for that key has no reading today, only yesterday's history.
      final view = hsUsualViewOf(kept, today);
      if (failedKey == 'hrv') {
        expect(
          view.tiles.firstWhere((t) => t.key == HsUsualKey.hrv).value,
          isNull,
        );
      } else {
        expect(view.week.todayText, isNull);
      }
    }
  });

  test('an older read with no reading in it does not hide a failed one', () {
    const fresh = HsProgressSeries(failed: {'hrv'});
    final kept = fresh.keepingFailed(
      HsProgressSeries(hrv: List<double?>.filled(40, null)),
    );
    expect(kept.failed, {'hrv'});
    // And the tile says so, in place of a dash.
    expect(
      hsUsualViewOf(
        kept,
        today,
      ).tiles.firstWhere((t) => t.key == HsUsualKey.hrv).building,
      contains("ouldn't"),
    );
  });

  testWidgets('past midnight a past day still reads its own day', (t) async {
    var now = DateTime(2026, 11, 24, 23, 50);
    final s = HsProgressSeries(
      recovery: [for (var i = 0; i < 40; i++) 50.0 + i],
      hrv: [for (var i = 0; i < 40; i++) 40.0 + i],
    );
    var reads = 0;
    await withClock(Clock(() => now), () async {
      Widget host(int back) => _host(
        HsTodayProgressHost(
          back: back,
          loader: () async {
            reads++;
            if (now.day == 25) throw StateError('read');
            return s;
          },
        ),
      );
      double? hrv() => t
          .widget<HsTodayUsualGrid>(find.byType(HsTodayUsualGrid))
          .series
          .hrv
          .last;
      await t.pumpWidget(host(1));
      await t.pump();
      await t.pump();
      expect(hrv(), 78); // Monday 23 Nov
      // The day turns, the new read fails: the same Monday is two days back.
      now = DateTime(2026, 11, 25, 0, 5);
      await t.pumpWidget(host(2));
      await t.pump();
      await t.pump();
      expect(reads, greaterThan(1));
      expect(hrv(), 78);
      expect(
        t.widget<HsTodayUsualGrid>(find.byType(HsTodayUsualGrid)).today,
        DateTime(2026, 11, 23),
      );
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('at very large text each tile has the whole width', (t) async {
    t.view.physicalSize = const Size(360 * 2, 3000 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    for (final (scale, stacked) in [(1.3, false), (2.0, true)]) {
      await t.pumpWidget(
        _host(
          HsTodayUsualGrid(series: goodMorning(), today: today),
          scale: scale,
        ),
      );
      await t.pump(const Duration(seconds: 1));
      final recovery = t.getTopLeft(find.text('RECOVERY'));
      final sleep = t.getTopLeft(find.text('SLEEP'));
      expect(recovery.dx == sleep.dx, stacked, reason: '$scale');
      expect(t.takeException(), isNull, reason: '$scale');
    }
  });
}
