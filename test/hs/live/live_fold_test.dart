// The bottom of the live screens: on an interval the zone you are in is always
// on screen above Pause and Stop, and on a strength session no card is cut to
// a sliver above Log set. Every phone height and text size, not one picture.
import 'package:clock/clock.dart' as pc;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs_zone_colors.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/live.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart'
    show Arch, LoggedSet, archOf;
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/bundled_fonts.dart';

const _heights = [640.0, 700.0, 740.0, 800.0, 850.0, 915.0];

Finder _key(String k) => find.byKey(ValueKey(k));
Finder _tap(String label) =>
    find.byWidgetPredicate((w) => w is Pressable && w.semanticLabel == label);

void main() {
  setUpAll(loadFonts);

  var now = DateTime(2026, 10, 1, 8);
  setUp(() => now = DateTime(2026, 10, 1, 8));

  Future<void> run(WidgetTester t, Future<void> Function() body) =>
      pc.withClock(pc.Clock(() => now), body);

  Future<void> hold(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      now = now.add(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    }
  }

  Future<void> open(
    WidgetTester t,
    Widget screen, {
    required double height,
    double scale = 1,
    double width = 360,
    Locale? locale,
  }) async {
    t.view.physicalSize = Size(width * 2, height * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    LiveShell.debugZoneLook = true;
    addTearDown(() => LiveShell.debugZoneLook = null);
    await t.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: screen,
      ),
    );
    await t.pump();
  }

  group('interval', () {
    final a = allActivities.firstWhere((a) => archOf(a) == Arch.interval);
    LiveFeed feed(int? z, List<double> minutes) => LiveFeed(
      hr: z == null ? null : 90 + z * 18,
      zone: z,
      zoneMaxHr: 190,
      calories: 214,
      strain: 8.4,
      steps: 3120,
      zoneMinutes: minutes,
      zoneLowerBpm: const [96, 115, 134, 153, 172],
      bandConnected: true,
    );

    for (final scale in [1.0, 1.3]) {
      for (final height in _heights) {
        testWidgets('the live zone is on screen at $height x$scale', (t) async {
          await run(t, () async {
            for (final minutes in const [
              [4.0, 9.0, 12.0, 5.0, 1.0],
              // Just entered: no minutes in it yet, or in any.
              [90.0, 0.0, 0.0, 0.0, 0.0],
              [0.0, 0.0, 0.0, 0.0, 0.0],
            ]) {
              for (var z = 1; z <= 5; z++) {
                final f = feed(z, minutes);
                await open(
                  t,
                  LiveInterval(a, feed: () => f, weightKg: 75),
                  height: height,
                  scale: scale,
                );
                await hold(t);
                final why = 'zone $z, $minutes';
                final m = minutes[z - 1].round();
                final buttons = t.getRect(_tap('Pause')).top;
                final words = t.getRect(find.text('Zone $z · $m min'));
                final seg = t.getRect(_key('live-zone-seg-$z'));
                expect(words.bottom, lessThan(buttons), reason: why);
                expect(seg.bottom, lessThan(buttons), reason: why);
                expect(seg.width, greaterThan(9), reason: why);
                for (var n = 1; n <= 5; n++) {
                  if (n == z) continue;
                  expect(
                    t.getRect(_key('live-zone-seg-$n')).height,
                    lessThan(seg.height),
                    reason: why,
                  );
                }
                // The five rows are whole on screen or all below the edge.
                final edge = t.getRect(_key('live-zone-strip')).top;
                final rows = t.getRect(
                  find.byType(ZoneRows, skipOffstage: false),
                );
                expect(
                  rows.bottom <= edge + .5 || rows.top >= edge - .5,
                  isTrue,
                  reason: '$why: rows $rows cut at $edge',
                );
                expect(t.takeException(), isNull, reason: why);
                await t.pumpWidget(const SizedBox());
              }
            }
          });
        });
      }
    }

    for (final (w, h) in [(640.0, 320.0), (800.0, 360.0), (915.0, 412.0)]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('on its side, $w x $h x$scale, the buttons and the zone '
            'are there', (t) async {
          await run(t, () async {
            final f = feed(4, const [4, 9, 12, 5, 1]);
            await open(
              t,
              LiveInterval(a, feed: () => f),
              width: w,
              height: h,
              scale: scale,
            );
            await hold(t);
            expect(t.takeException(), isNull);
            expect(t.getRect(_tap('Pause')).bottom, lessThanOrEqualTo(h));
            final zone = find.textContaining(
              RegExp('zone 4', caseSensitive: false),
            );
            expect(
              t.getRect(zone.first).bottom,
              lessThan(t.getRect(_tap('Pause')).top),
            );
            await t.pumpWidget(const SizedBox());
          });
        });
      }
    }

    testWidgets('no reading: no zone is named, and the card says why', (
      t,
    ) async {
      await run(t, () async {
        final f = feed(null, const [4, 9, 12, 5, 1]);
        await open(t, LiveInterval(a, feed: () => f), height: 800);
        await hold(t);
        for (var n = 1; n <= 5; n++) {
          expect(t.getSize(_key('live-zone-seg-$n')).height, 8);
          final box = t.widget<Container>(_key('live-zone-seg-$n')).decoration!;
          expect((box as BoxDecoration).color, kHsZoneColors[n - 1]);
        }
        expect(find.textContaining(RegExp(r'Zone \d · ')), findsNothing);
        expect(find.text('No heart rate yet'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      });
    });

    testWidgets('it follows the reading while the session is paused', (
      t,
    ) async {
      await run(t, () async {
        SharedPreferences.setMockInitialValues({});
        await Prefs.ensureLoaded();
        LiveDraft.begin(a).setPaused(true);
        addTearDown(LiveDraft.clear);
        var f = feed(4, const [4, 9, 12, 5, 1]);
        await open(t, LiveInterval(a, feed: () => f), height: 800);
        await hold(t);
        expect(find.text('Zone 4 · 5 min'), findsOneWidget);
        f = feed(2, const [4, 9, 12, 5, 1]);
        await hold(t);
        expect(find.text('Zone 2 · 9 min'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      });
    });

    for (final scale in [1.0, 1.3]) {
      testWidgets('header uses two structured lines and rail is inset 8dp x$scale', (
        t,
      ) async {
        await run(t, () async {
          final f = feed(4, const [4, 9, 12, 5, 1]);
          await open(
            t,
            LiveInterval(a, feed: () => f, weightKg: 75),
            height: 800,
            scale: scale,
          );
          await hold(t);
          final name = find.text('JUMP ROPE');
          final split = find.text('45s work · 30s rest');
          expect(name, findsOneWidget);
          expect(split, findsOneWidget);
          final nameRect = t.getRect(name);
          final splitRect = t.getRect(split);
          expect(nameRect.bottom, lessThanOrEqualTo(splitRect.top));
          // Each structured subtitle line stays on one single line (no wrap).
          expect(nameRect.height, lessThan(14 * scale * 1.6));
          expect(splitRect.height, lessThan(14 * scale * 1.6));

          // _ZoneRail is inset 8dp from the right edge with uniform rounded corners.
          final rail = t.getRect(_key('zone-rail-4-filled'));
          expect(360.0 - rail.right, closeTo(S.x2, 0.5));
          final box =
              t.widget<Container>(_key('zone-rail-4-filled')).decoration!
                  as BoxDecoration;
          expect(box.borderRadius, R.rSm);
          await t.pumpWidget(const SizedBox());
        });
      });
    }

    for (final tag in ['de', 'fr', 'es', 'ru', 'th', 'hi', 'zh']) {
      testWidgets('$tag fits at 320 wide x1.3', (t) async {
        await run(t, () async {
          final f = feed(4, const [4, 9, 12, 125, 1]);
          await open(
            t,
            LiveInterval(a, feed: () => f),
            height: 640,
            width: 320,
            scale: 1.3,
            locale: Locale(tag),
          );
          await hold(t);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        });
      });
    }
  });

  group('strength', () {
    final a = activityByName('weight_training')!;
    Future<void> lift(
      WidgetTester t,
      int sets, {
      required double height,
      required double scale,
      double width = 360,
    }) async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.ensureLoaded();
      LiveDraft.clear();
      addTearDown(LiveDraft.clear);
      LiveDraft.begin(a)
        ..put('exercise_plan', ['bench_press'])
        ..put('exercise_index', 0)
        ..put('sets', [
          for (var i = 0; i < sets; i++)
            {'k': 'bench_press', 'reps': 8, 'kg': 60.0, 'at': 1000 + i},
        ])
        ..setPaused(true);
      await open(
        t,
        liveFor(
          a,
          weightKg: 75,
          host: ActivityHost(
            history: {
              'bench_press': SetHistory(
                previous: LoggedSet(
                  'bench_press',
                  8,
                  loadKg: 60,
                  at: DateTime(2026, 1, 5),
                ),
              ),
            },
          ),
        ),
        height: height,
        width: width,
        scale: scale,
      );
    }

    for (final scale in [1.0, 1.3]) {
      for (final height in _heights) {
        testWidgets('no sliver above Log set at $height x$scale', (t) async {
          await run(t, () async {
            for (final sets in [0, 1, 2, 5]) {
              await lift(t, sets, height: height, scale: scale);
              final why = '$sets sets';
              final edge = t.getRect(_key('live-dock')).top;
              // Cards are the set list, the references and the heart rate.
              for (final e
                  in find.byType(Surface, skipOffstage: false).evaluate()) {
                final box = e.renderObject! as RenderBox;
                final r = box.localToGlobal(Offset.zero) & box.size;
                final cut = r.top < edge - .5 && r.bottom > edge + .5;
                if (cut) {
                  expect(
                    edge - r.top,
                    greaterThan(40 * scale),
                    reason: '$why: $r cut at $edge',
                  );
                }
              }
              expect(t.takeException(), isNull, reason: why);
              await t.pumpWidget(const SizedBox());
            }
          });
        });
      }
    }

    for (final scale in [1.0, 1.3]) {
      testWidgets('on its side x$scale the buttons are there', (t) async {
        await run(t, () async {
          await lift(t, 1, height: 360, width: 800, scale: scale);
          expect(t.takeException(), isNull);
          expect(t.getRect(_tap('Resume')).bottom, lessThanOrEqualTo(360));
          await t.pumpWidget(const SizedBox());
        });
      });
    }

    testWidgets('reps come before weight, on solid ink buttons', (t) async {
      await run(t, () async {
        await lift(t, 1, height: 800, scale: 1);
        expect(
          t.getRect(find.text('REPS')).top,
          lessThan(t.getRect(find.text('WEIGHT')).top),
        );
        final p = P.of(t.element(find.text('REPS')));
        for (final label in ['REPS', 'WEIGHT']) {
          final button = _tap(
            lookupAppLocalizations(
              const Locale('en'),
            ).activityLiveIncrease(label),
          );
          final box = t.widget<Container>(
            find.descendant(of: button, matching: find.byType(Container)).first,
          );
          expect((box.decoration! as BoxDecoration).color, p.ink);
        }
        await t.pumpWidget(const SizedBox());
      });
    });

    testWidgets('the logged sets are one scroll down', (t) async {
      await run(t, () async {
        await lift(t, 2, height: 800, scale: 1);
        await t.drag(find.byType(ListView).first, const Offset(0, -500));
        await t.pump();
        final edge = t.getRect(_key('live-dock')).top;
        expect(t.getRect(find.text('THIS EXERCISE')).bottom, lessThan(edge));
        await t.pumpWidget(const SizedBox());
      });
    });
  });
}
