// The live screen in the heart-rate zone's colour: the colour drawn for a
// reading, plain when the reading goes, the 3 s hold, one layout with or
// without a heart rate, and the controls that must not change. Synthetic data.
import 'package:clock/clock.dart' as pc;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    double width = 360,
    Locale? locale,
  }) async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.ensureLoaded();
    LiveDraft.clear();
    LiveShell.debugZoneLook = zoneLook;
    addTearDown(() => LiveShell.debugZoneLook = null);
    addTearDown(LiveDraft.clear);
    t.view.physicalSize = Size(width * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: locale,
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
            find.textContaining(RegExp(r'^\d{1,2}:\d\d$')).first,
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

    testWidgets('interval figures share one centre line and stay apart x$scale', (
      t,
    ) async {
      await run(t, () async {
        feed = LiveFeed(
          hr: 150,
          zone: 4,
          zoneMaxHr: 190,
          bandConnected: true,
          zoneMinutes: const [1, 2, 3, 4, 5],
          calories: 214,
          strain: 8.4,
          steps: 3120,
        );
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
        // A figure too long for its cell is drawn smaller, about the same
        // middle.
        expect(r[1].center.dy, closeTo(r[0].center.dy, .5));
        expect(r[2].center.dy, closeTo(r[0].center.dy, .5));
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
    testWidgets(
      'score, buttons and PAUSE never move, any reading, any total x$scale',
      (t) async {
        await run(t, () async {
          feed = fed(null, null);
          await open(t, scale);
          await advance(t, 1);
          const labels = [
            'Pause',
            'Finish session',
            'YOU point',
            'OPPONENT point',
            'YOU up',
            'YOU down',
            'OPPONENT up',
            'OPPONENT down',
            'End set',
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
              t.state<LiveShellState>(find.byType(LiveShell)).clock.value =
                  total;
              await t.pump();
              final now = tops();
              first ??= now;
              for (final k in now.keys) {
                expect(
                  now[k],
                  first[k],
                  reason: '$k moved at hr $reading total $total',
                );
              }
            }
          }
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        });
      },
    );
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
      // The labelled pair is on every live screen, zone look or not.
      expect(find.text('PAUSE'), findsOneWidget);
      expect(find.text('STOP'), findsOneWidget);
      expect(_tap('Pause'), findsOneWidget);
      expect(_tap('Finish session'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  Finder railFilled(int n) => find.byKey(ValueKey('zone-rail-$n-filled'));

  testWidgets('the rail fills the live zone, and nothing without one', (
    t,
  ) async {
    await run(t, () async {
      feed = fed(150, 4);
      await open(t, 1.0);
      await advance(t, 1);
      expect(railFilled(4), findsOneWidget);
      for (final n in [1, 2, 3, 5]) {
        expect(railFilled(n), findsNothing, reason: 'step $n');
      }
      feed = fed(120, 2); // follows at once, before the colour does
      await advance(t, 1);
      expect(railFilled(2), findsOneWidget);
      expect(railFilled(4), findsNothing);
      feed = fed(null, null);
      await advance(t, 1);
      for (var n = 1; n <= 5; n++) {
        expect(railFilled(n), findsNothing);
      }
      expect(find.byKey(const ValueKey('zone-rail-3')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('no zones known: a heart rate shows, the screen stays plain', (
    t,
  ) async {
    await run(t, () async {
      feed = fed(null, null);
      await open(t, 1.0);
      final plain = _bg(t);
      feed = fed(150, null); // a reading, but no zone table
      await advance(t, 6);
      expect(_bg(t), plain);
      expect(find.text('150'), findsOneWidget);
      for (var n = 1; n <= 5; n++) {
        expect(railFilled(n), findsNothing);
      }
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('flow stays calm: no zone colour, no rail', (t) async {
    await run(t, () async {
      feed = fed(165, 5);
      final a = allActivities.firstWhere((a) => archOf(a) == Arch.flow);
      await open(t, 1.0, screen: LiveFlow(a, feed: () => feed, weightKg: 75));
      await advance(t, 6);
      expect(find.byKey(const ValueKey('live-zone-bg')), findsNothing);
      expect(railFilled(5), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets(
    'a zone change inside the 30 s gap is spoken once it has passed',
    (t) async {
      final said = <String>[];
      t.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        (m) async {
          final data = (m as Map)['data'];
          if (data is Map && data['message'] is String) {
            said.add(data['message'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              null,
            ),
      );
      await run(t, () async {
        feed = fed(120, 2);
        await open(t, 1.0);
        await advance(t, 5);
        expect(said, hasLength(1), reason: 'zone 2 held: spoken');
        expect(said.single, contains('2'));
        feed = fed(180, 5);
        await advance(t, 10); // held at about 4 s: inside the 30 s gap
        expect(said, hasLength(1), reason: 'not spoken inside the gap');
        await advance(t, 30);
        expect(said, hasLength(2), reason: 'spoken once the gap has passed');
        expect(said.last, contains('5'));
        await advance(t, 20);
        expect(said, hasLength(2), reason: 'and not again');
        await t.pumpWidget(const SizedBox());
      });
    },
  );

  testWidgets('swim: the chosen pool length is a fill with its own ink', (
    t,
  ) async {
    await run(t, () async {
      feed = fed(150, 4);
      final a = allActivities.firstWhere((a) => archOf(a) == Arch.laps);
      await open(t, 1.0, screen: LiveSwim(a, feed: () => feed, weightKg: 75));
      await advance(t, 5);
      Container chip(String len) => t.widget<Container>(
        find
            .ancestor(of: find.text(len), matching: find.byType(Container))
            .first,
      );
      final chosen = chip('25 m'); // the default pool
      final other = chip('50 m');
      expect((chosen.decoration! as BoxDecoration).color, kHsZoneInk);
      expect(t.widget<Text>(find.text('25 m')).style!.color, kHsZoneWhite);
      expect((other.decoration! as BoxDecoration).color, isNot(kHsZoneInk));
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('paused: number, words, rail and colour follow the reading', (
    t,
  ) async {
    await run(t, () async {
      feed = fed(null, null);
      await open(t, 1.0);
      await advance(t, 1);
      final plain = _bg(t);
      expect(find.text('No heart rate yet'), findsOneWidget);
      feed = fed(163, 4);
      await advance(t, 4);
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(_tap('Pause'));
      await t.pump();
      expect(_tap('Resume'), findsOneWidget);
      for (final (hr, z) in [
        (163, 4),
        (160, 4),
        (95, 1),
        (null, null),
        (178, 5),
      ]) {
        feed = fed(hr, z);
        await advance(t, 4);
        await t.pump(const Duration(milliseconds: 400));
        final why = 'paused, reading $hr';
        if (hr == null) {
          expect(find.text('–'), findsWidgets, reason: why);
          expect(find.textContaining('NO HEART RATE'), findsOneWidget);
          expect(find.text('No heart rate yet'), findsOneWidget, reason: why);
          expect(_bg(t), plain, reason: why);
          for (var n = 1; n <= 5; n++) {
            expect(railFilled(n), findsNothing, reason: why);
          }
        } else {
          expect(find.text('$hr'), findsOneWidget, reason: why);
          expect(find.textContaining('ZONE $z'), findsOneWidget, reason: why);
          expect(railFilled(z!), findsOneWidget, reason: why);
          expect(_bg(t), kHsZoneColors[z - 1], reason: why);
          expect(find.text('No heart rate yet'), findsNothing, reason: why);
        }
      }
      await t.pumpWidget(const SizedBox());
    });
  });

  for (final (tag, width) in [('en', 320.0), ('de', 360.0), ('en', 360.0)]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('TOTAL is one line, $tag $width wide x$scale', (t) async {
        await run(t, () async {
          feed = fed(150, 4);
          await open(t, scale, width: width, locale: Locale(tag));
          await advance(t, 2);
          final f = find.text(tag == 'de' ? 'GESAMT' : 'TOTAL');
          expect(f, findsOneWidget);
          expect(t.getSize(f).height, lessThan(14 * scale * 1.5));
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        });
      });
    }
  }

  for (final scale in [1.0, 1.3]) {
    testWidgets('the heart rate is never smaller at larger text x$scale', (
      t,
    ) async {
      await run(t, () async {
        feed = fed(163, 4); // not 188: the hidden sizing row holds that one
        await open(t, 1.0);
        await advance(t, 2);
        final f = find.text('163');
        final base = t.getBottomRight(f).dy - t.getTopLeft(f).dy;
        await t.pumpWidget(const SizedBox());
        await open(t, scale);
        await advance(t, 2);
        final big = t.getBottomRight(f).dy - t.getTopLeft(f).dy;
        expect(big, greaterThanOrEqualTo(base - 0.5), reason: 'x$scale');
        await t.pumpWidget(const SizedBox());
      });
    });

    testWidgets('320 wide: every zone screen is whole x$scale', (t) async {
      await run(t, () async {
        for (final arch in [Arch.match, Arch.interval, Arch.laps, Arch.route]) {
          feed = fed(188, 5);
          final a = allActivities.firstWhere((a) => archOf(a) == arch);
          final screen = switch (arch) {
            Arch.match => LiveMatch(a, feed: () => feed, weightKg: 75),
            Arch.interval => LiveInterval(a, feed: () => feed, weightKg: 75),
            Arch.laps => LiveSwim(a, feed: () => feed, weightKg: 75),
            _ => LiveMeasured(a, feed: () => feed, weightKg: 75),
          };
          await open(t, scale, screen: screen, width: 320);
          await advance(t, 5);
          expect(t.takeException(), isNull, reason: '$arch at $scale');
          await t.pumpWidget(const SizedBox());
        }
      });
    });
  }

  for (final tag in ['fr', 'ru', 'es', 'en']) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('$tag x$scale: nothing moves with the reading', (t) async {
        await run(t, () async {
          feed = fed(null, null);
          await open(t, scale, locale: Locale(tag));
          await advance(t, 1);
          // Everything that answers a tap, by position. A plain card is a
          // Pressable with no onTap: the "No heart rate yet" one below the
          // buttons goes away when a reading arrives.
          List<double> tops() => [
            for (final e in find.byType(Pressable).evaluate())
              if ((e.widget as Pressable).onTap != null)
                (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
          ];
          expect(tops().length, greaterThan(2));
          List<double>? first;
          for (final r in [null, 98, 163, 188]) {
            feed = r == null ? fed(null, null) : fed(r, r < 100 ? 1 : 5);
            await advance(t, 1);
            final now = tops();
            first ??= now;
            expect(now, first, reason: 'at $r in $tag');
          }
          expect(t.takeException(), isNull, reason: tag);
          await t.pumpWidget(const SizedBox());
        });
      });
    }
  }

  for (final scale in [1.0, 1.3]) {
    testWidgets('the figures row keeps its height as they grow x$scale', (
      t,
    ) async {
      Future<double> height(List<String> v) async {
        await t.pumpWidget(
          MaterialApp(
            theme: buildTheme(Brightness.light),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              // Scrolls, as the screen does: the row takes its own height.
              child: SingleChildScrollView(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    key: const ValueKey('row'),
                    width: 280,
                    child: Builder(
                      builder: (c) => statRow(P.of(c), [
                        for (final x in v) (x, 'average pace'),
                      ], large: true),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        return t.getSize(find.byKey(const ValueKey('row'))).height;
      }

      final short = await height(['1', '2', '3']);
      expect(short, inInclusiveRange(40, 120));
      expect(await height(['10:00:00', '1:10:00', '1,000']), short);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('the interval countdown can be read by a screen reader', (
    t,
  ) async {
    final handle = t.ensureSemantics();
    await run(t, () async {
      final a = allActivities.firstWhere((a) => archOf(a) == Arch.interval);
      await open(
        t,
        1.0,
        screen: LiveInterval(a, feed: () => fed(163, 4), weightKg: 75),
      );
      await advance(t, 1);
      expect(find.bySemanticsLabel(RegExp(r'^\d+:\d\d$', multiLine: true)), findsWidgets);
      await t.pumpWidget(const SizedBox());
    });
    handle.dispose();
  });
}
