// The live screen in the heart-rate zone's colour: the colour drawn for a
// reading, plain when the reading goes, the 3 s hold, one layout with or
// without a heart rate, and the controls that must not change. Synthetic data.
import 'package:clock/clock.dart' as pc;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs_zone_colors.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/live.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart' show Arch, archOf;
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';

Activity get _match => allActivities.firstWhere((a) => archOf(a) == Arch.match);

Finder _tap(String label) =>
    find.byWidgetPredicate((w) => w is Pressable && w.semanticLabel == label);

Color _bg(WidgetTester t) {
  final w = t.widget<AnimatedContainer>(
    find.byKey(const ValueKey('live-zone-bg')),
  );
  return (w.decoration! as BoxDecoration).color!;
}

void main() {
  late DateTime now;
  late LiveFeed feed;

  Future<void> advance(WidgetTester t, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    }
  }

  LiveFeed fed(int? hr, int? zone, {bool connected = true}) => LiveFeed(
    hr: hr,
    zone: zone,
    zoneMaxHr: 190,
    bandConnected: connected,
    zoneMinutes: const [1, 2, 3, 4, 5],
  );

  Future<void> open(
    WidgetTester t,
    double scale, {
    Widget? screen,
    bool disableAnimations = false,
    bool zoneLook = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.ensureLoaded();
    LiveDraft.clear();
    LiveShell.debugZoneLook = zoneLook;
    addTearDown(() => LiveShell.debugZoneLook = null);
    addTearDown(LiveDraft.clear);
    t.view.physicalSize = const Size(360 * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: disableAnimations,
          ),
          child: child!,
        ),
        home: screen ?? LiveMatch(_match, feed: () => feed, weightKg: 75),
      ),
    );
    await t.pump();
  }

  Future<void> run(WidgetTester t, Future<void> Function() body) =>
      pc.withClock(pc.Clock(() => now), body);

  setUp(() {
    // Weeks in the past, so no label reads the real date.
    now = DateTime(2026, 10, 1, 8);
    feed = fed(null, null);
  });

  testWidgets('the screen is the zone colour for a held reading', (t) async {
    await run(t, () async {
      for (var z = 1; z <= 5; z++) {
        feed = fed(100 + z * 10, z);
        await open(t, 1.0);
        final plain = _bg(t);
        await advance(t, 4);
        await t.pump(const Duration(milliseconds: 400));
        expect(_bg(t), kHsZoneColors[z - 1], reason: 'zone $z');
        expect(_bg(t), isNot(plain));
        await t.pumpWidget(const SizedBox());
      }
    });
  });

  testWidgets('a reading that goes stale gives the plain screen at once', (
    t,
  ) async {
    await run(t, () async {
      feed = fed(150, 4);
      await open(t, 1.0);
      final plain = _bg(t);
      await advance(t, 4);
      expect(_bg(t), kHsZoneColors[3]);
      feed = fed(null, null); // the app hands null once a beat is too old
      await advance(t, 1);
      expect(_bg(t), plain, reason: 'not the last zone colour');
      expect(find.text('–'), findsOneWidget);
      expect(find.textContaining('NO HEART RATE'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('3 second hold: 2 s changes nothing, 3 s does', (t) async {
    await run(t, () async {
      feed = fed(120, 2);
      await open(t, 1.0);
      await advance(t, 4);
      expect(_bg(t), kHsZoneColors[1]);
      feed = fed(150, 4);
      await advance(t, 2);
      feed = fed(120, 2); // back inside 2 s
      await advance(t, 3);
      expect(_bg(t), kHsZoneColors[1], reason: 'zone 4 was touched for 2 s');
      feed = fed(150, 4);
      await advance(t, 1); // candidate starts
      await advance(t, 2);
      expect(_bg(t), kHsZoneColors[1], reason: '2 s of zone 4');
      await advance(t, 2);
      expect(_bg(t), kHsZoneColors[3], reason: 'held');
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('the number and the rail follow at once, the colour waits', (
    t,
  ) async {
    await run(t, () async {
      feed = fed(120, 2);
      await open(t, 1.0);
      await advance(t, 4);
      feed = fed(165, 4);
      await advance(t, 1);
      expect(find.text('165'), findsOneWidget);
      expect(_bg(t), kHsZoneColors[1]);
      expect(find.textContaining('ZONE 4'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('same positions with and without a heart rate x$scale', (
      t,
    ) async {
      await run(t, () async {
        feed = fed(150, 4);
        await open(t, scale);
        await advance(t, 4);
        Map<String, Offset> where() => {
          for (final l in [
            'Pause',
            'Finish session',
            'YOU point',
            'OPPONENT point',
            'YOU up',
            'YOU down',
            'OPPONENT up',
            'End set',
          ])
            l: t.getTopLeft(_tap(l).first),
          'total': t.getTopLeft(
            find.textContaining(RegExp(r'^\d\d:\d\d$')).first,
          ),
        };
        final live = where();
        feed = fed(null, null);
        await advance(t, 1);
        final dropped = where();
        for (final k in dropped.keys) {
          expect(dropped[k], live[k], reason: '$k moved');
        }
        // Coming back changes nothing either.
        feed = fed(150, 4);
        await advance(t, 1);
        final back = where();
        for (final k in back.keys) {
          expect(back[k], live[k], reason: '$k moved on return');
        }
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    });
  }

  for (final scale in [1.0, 1.3]) {
    testWidgets('percent keeps 12 px from the total, over an hour x$scale', (
      t,
    ) async {
      await run(t, () async {
        feed = fed(180, 5);
        await open(t, scale);
        await advance(t, 2);
        t.state<LiveShellState>(find.byType(LiveShell)).clock.value = 3727;
        await t.pump();
        final pct = t.getRect(find.text('95%'));
        final total = t.getRect(
          find.textContaining(RegExp(r'^\d+:\d\d')).first,
        );
        expect(
          total.left - pct.right,
          greaterThanOrEqualTo(12),
          reason: 'pct $pct total $total',
        );
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    });

    testWidgets('interval figures share one top and stay apart x$scale', (
      t,
    ) async {
      await run(t, () async {
        feed = fed(150, 4);
        final a = allActivities.firstWhere((a) => archOf(a) == Arch.interval);
        await open(
          t,
          scale,
          screen: LiveInterval(a, feed: () => feed, weightKg: 75),
        );
        await advance(t, 2);
        final r = [
          for (final x in ['214', '8.4', '3120']) t.getRect(find.text(x)),
        ];
        expect(r[1].top, r[0].top);
        expect(r[2].top, r[0].top);
        expect(find.text('kcal · est'), findsOneWidget);
        expect(t.getSize(find.text('kcal · est')).height, lessThan(30 * scale));
        for (var i = 0; i < 2; i++) {
          expect(
            r[i + 1].left - r[i].right,
            greaterThanOrEqualTo(12),
            reason: 'figures $i and ${i + 1}',
          );
        }
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    });
  }

  for (final scale in [1.0, 1.3]) {
    testWidgets('score, buttons and PAUSE never move, any reading, any total x$scale',
        (t) async {
      await run(t, () async {
        feed = fed(null, null);
        await open(t, scale);
        await advance(t, 1);
        const labels = [
          'Pause', 'Finish session', 'YOU point', 'OPPONENT point',
          'YOU up', 'YOU down', 'OPPONENT up', 'OPPONENT down', 'End set',
        ];
        Map<String, double> tops() => {
              for (final l in labels) l: t.getTopLeft(_tap(l).first).dy,
            };
        Map<String, double>? first;
        for (final reading in [null, 98, 163, 188, 55]) {
          for (final total in [7, 3727]) {
            feed = reading == null
                ? fed(null, null)
                : fed(reading, reading < 100 ? 1 : 4);
            await advance(t, 1);
            t.state<LiveShellState>(find.byType(LiveShell)).clock.value = total;
            await t.pump();
            final now = tops();
            first ??= now;
            for (final k in now.keys) {
              expect(now[k], first[k],
                  reason: '$k moved at hr $reading total $total');
            }
          }
        }
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    });
  }

  testWidgets('pause, score and stop work as before', (t) async {
    await run(t, () async {
      feed = fed(150, 4);
      await open(t, 1.0);
      await advance(t, 1);
      expect(_tap('Pause'), findsOneWidget);
      expect(find.text('PAUSE'), findsOneWidget);
      await t.tap(_tap('Pause'));
      await t.pump();
      expect(_tap('Resume'), findsOneWidget);
      expect(find.text('RESUME'), findsOneWidget);
      await t.tap(_tap('Resume'));
      await t.pump();
      expect(_tap('Pause'), findsOneWidget);
      // Score: the number and the plus both add one; minus takes one off.
      await t.tap(_tap('YOU up').first);
      await t.pump();
      await t.tap(_tap('YOU point').first);
      await t.pump();
      expect(find.text('2'), findsWidgets);
      await t.tap(_tap('YOU down').first);
      await t.pump();
      expect(find.text('1'), findsWidgets);
      // Stop is there, labelled as before, and live.
      final stop = t.widget<Pressable>(_tap('Finish session'));
      expect(stop.onTap, isNotNull);
      expect(find.text('STOP'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('screen reader: the heart block is one stop, spoken as words', (
    t,
  ) async {
    final h = t.ensureSemantics();
    await run(t, () async {
      feed = fed(163, 4);
      await open(t, 1.0);
      await advance(t, 1);
      expect(
        find.bySemanticsLabel(RegExp(r'Heart rate 163\. Zone 4')),
        findsWidgets,
      );
      await t.pumpWidget(const SizedBox());
    });
    h.dispose();
  });

  testWidgets('reduced motion: no cross-fade', (t) async {
    await run(t, () async {
      feed = fed(150, 4);
      await open(t, 1.0, disableAnimations: true);
      final w = t.widget<AnimatedContainer>(
        find.byKey(const ValueKey('live-zone-bg')),
      );
      expect(w.duration, Duration.zero);
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('flag off: today\'s screen, no zone background', (t) async {
    await run(t, () async {
      feed = fed(150, 4);
      await open(t, 1.0, zoneLook: false);
      await advance(t, 4);
      expect(find.byKey(const ValueKey('live-zone-bg')), findsNothing);
      expect(find.text('PAUSE'), findsNothing);
      expect(_tap('Pause'), findsOneWidget);
      expect(_tap('Finish session'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });
}
