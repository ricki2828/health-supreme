// The live activity screens. The restyle to Supreme may change colour, shape
// and edges only, so every state has two baselines:
//   goldens/<name>.txt  geometry (every text, icon, box and tap target).
//   goldens/<name>.png  pixels, this look's own.
// Only the .txt files were rendered on CI from main at 08ab27c9 (layout did not
// move). Later fixes moved some on purpose, so those come from this branch:
// flow (both sizes: pose text out of the breath ring) and, at text 1.3 only,
// strength, strength_rest, weight_dialog and set_dialog (bodyweight row wraps,
// rest ring grows, pose buttons stack on flow).
// CI compares and never rewrites them (this folder is outside the
// *_golden.dart glob that does). Synthetic data only.
import 'dart:io';
import 'dart:typed_data' show Uint8List;

import 'package:clock/clock.dart' as pc;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:openstrap_edge/gps/gps_source.dart' show GpsPermissionStatus;
import 'package:openstrap_edge/gps/route_models.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/live.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/bundled_fonts.dart';

const _mPerDeg = 111319.49;

/// 3000 m due east at 3 m/s, a fix every 5 s.
final _ghost = [
  for (var i = 0; i < 201; i++)
    RoutePoint(
      seq: i,
      tsMs: 1000000 + i * 5000,
      lat: 0,
      lng: 15.0 * i / _mPerDeg,
    ),
];

const _feed = LiveFeed(
  hr: 152,
  maxHr: 171,
  zone: 3,
  calories: 214,
  strain: 8.4,
  distanceKm: 3.24,
  steps: 3120,
  zoneMinutes: [4, 9, 12, 5, 1],
  zoneLowerBpm: [96, 115, 134, 153, 172],
  route: [Offset(0, .8), Offset(.3, .4), Offset(.6, .5), Offset(1, .1)],
  position: LatLng(0, 120 / _mPerDeg),
  gpsActive: true,
  bandConnected: true,
);

/// A band reading in zone [z] (1 to 5), same session numbers as [_feed].
LiveFeed _zoneFeed(int z) => LiveFeed(
  hr: [0, 98, 120, 142, 163, 180][z],
  maxHr: 181,
  zone: z,
  calories: 214,
  strain: 8.4,
  distanceKm: 3.24,
  steps: 3120,
  zoneMinutes: const [4, 9, 12, 5, 1],
  zoneMaxHr: 190,
  zoneLowerBpm: const [96, 115, 134, 153, 172],
  route: const [Offset(0, .8), Offset(.3, .4), Offset(.6, .5), Offset(1, .1)],
  position: LatLng(0, 120 / _mPerDeg),
  gpsActive: true,
  bandConnected: true,
);

/// Wall time the screens read (their zone hold): advanced by the pumps.
var _now = DateTime(2026, 10, 1, 8);

Activity get _run => activityByName('running')!;
Activity get _lift => activityByName('weight_training')!;
Activity _of(Arch arch) => allActivities.firstWhere(
  (a) => archOf(a) == arch && !thermalActivities.contains(a.name),
);

typedef _Case = ({
  Widget Function() screen,
  Map<String, Object?>? draft,
  Activity Function()? activity,
  Future<void> Function(WidgetTester)? act,
  double height,
});

_Case _case(
  Widget Function() screen, {
  Map<String, Object?>? draft,
  Activity Function()? activity,
  Future<void> Function(WidgetTester)? act,
  double height = 800,
}) => (
  screen: screen,
  draft: draft,
  activity: activity,
  act: act,
  height: height,
);

const _sets = <String, Object?>{
  'exercise_plan': ['bench_press', 'back_squat'],
  'exercise_index': 0,
  'sets': [
    {'k': 'bench_press', 'reps': 8, 'kg': 60.0, 'rpe': 7, 'at': 1000},
    {'k': 'bench_press', 'reps': 6, 'kg': 62.5, 'at': 2000},
  ],
};

Widget _strength() => liveFor(
  _lift,
  weightKg: 75,
  host: ActivityHost(
    feed: () => _feed,
    history: {
      'bench_press': SetHistory(
        previous: LoggedSet(
          'bench_press',
          8,
          loadKg: 60,
          at: DateTime(2026, 1, 5),
        ),
        best: LoggedSet('bench_press', 5, loadKg: 70, at: DateTime(2026, 1, 2)),
      ),
    },
  ),
);

_Case _lifting([Future<void> Function(WidgetTester)? act]) =>
    _case(_strength, draft: _sets, activity: () => _lift, act: act);

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pump();
  await t.tap(f.first);
}

Widget _measuredArch(Arch arch) =>
    liveFor(_of(arch), weightKg: 75, host: ActivityHost(feed: () => _feed));

final _cases = <String, _Case>{
  // The two with no feed: what a session with nothing arriving looks like.
  'running': _case(() => liveFor(_run)),
  'weight_training': _case(() => liveFor(_lift)),
  'measured': _case(
    () => liveFor(
      _run,
      weightKg: 75,
      private: true,
      host: ActivityHost(feed: () => _feed),
    ),
  ),
  'no_route': _case(
    () => liveFor(
      _run,
      host: ActivityHost(
        feed: () =>
            LiveFeed(routeIssue: GpsPermissionStatus.denied, onFixRoute: () {}),
      ),
    ),
  ),
  'ghost': _case(
    () => liveFor(
      _run,
      weightKg: 75,
      ghostId: 'g',
      host: ActivityHost(feed: () => _feed, ghostRoute: (_) async => _ghost),
    ),
  ),
  'strength': _lifting(),
  'strength_rest': _lifting(
    (t) => _tap(
      t,
      find.byWidgetPredicate(
        (w) => w is Pressable && w.semanticLabel == 'Log set',
      ),
    ),
  ),
  'weight_dialog': _lifting((t) => _tap(t, find.text('Custom weight'))),
  // The exercise picker sheet, opened from the empty strength screen.
  'picker': _case(
    () => liveFor(_lift),
    act: (t) => _tap(
      t,
      find.byWidgetPredicate(
        (w) => w is Pressable && w.semanticLabel == 'Choose exercise',
      ),
    ),
  ),
  'set_dialog': _lifting((t) => _tap(t, find.text('RPE 7'))),
  'swim': _case(
    () => _measuredArch(Arch.laps),
    draft: {
      'lap_at': [41, 85, 128],
    },
    activity: () => _of(Arch.laps),
  ),
  'flow': _case(() => _measuredArch(Arch.flow)),
  'match': _case(
    () => _measuredArch(Arch.match),
    draft: {
      'score': [6, 4, 3, 6],
      'me': 2,
      'them': 1,
    },
    activity: () => _of(Arch.match),
  ),
  'interval': _case(() => _measuredArch(Arch.interval)),
  ..._zoneCases(),
};

/// Every one of these first lets the zone hold for 3 s and the fade finish, so
/// the screen is drawn in its colour.
Future<void> _held(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    _now = _now.add(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }
  await t.pump(const Duration(milliseconds: 400));
}

Map<String, _Case> _zoneCases() {
  Widget on(Arch arch, LiveFeed f) =>
      liveFor(_of(arch), weightKg: 75, host: ActivityHost(feed: () => f));
  const score = {
    'score': [6, 4, 3, 6],
    'me': 2,
    'them': 1,
  };
  _Case match(LiveFeed f, {bool paused = false}) => _case(
    () => on(Arch.match, f),
    draft: paused ? score : null,
    activity: () => _of(Arch.match),
    act: _held,
  );
  return {
    // The five zones on one sport, plain buttons running.
    for (var z = 1; z <= 5; z++) 'zone${z}_match': match(_zoneFeed(z)),
    // No heart rate: the same layout on the light screen.
    'plain_match': _case(
      () => on(Arch.match, const LiveFeed(bandConnected: true)),
      activity: () => _of(Arch.match),
      act: _held,
    ),
    'paused_match': match(_zoneFeed(4), paused: true),
    // A short phone: everything whole at 360 x 640.
    'short_match': _case(
      () => on(Arch.match, _zoneFeed(4)),
      draft: score,
      activity: () => _of(Arch.match),
      act: _held,
      height: 640,
    ),
    'zone5_interval': _case(() => on(Arch.interval, _zoneFeed(5)), act: _held),
    'zone5_swim': _case(
      () => on(Arch.laps, _zoneFeed(5)),
      draft: const {
        'lap_at': [41, 85, 128],
      },
      activity: () => _of(Arch.laps),
      act: _held,
    ),
    'zone4_interval': _case(() => on(Arch.interval, _zoneFeed(4)), act: _held),
    'plain_interval': _case(
      () => on(Arch.interval, const LiveFeed(bandConnected: false)),
      act: _held,
    ),
    'zone3_measured': _case(
      () => liveFor(
        _run,
        weightKg: 75,
        host: ActivityHost(feed: () => _zoneFeed(3)),
      ),
      act: _held,
    ),
    // Private session: the lock in the header.
    'locked_measured': _case(
      () => liveFor(
        _run,
        weightKg: 75,
        private: true,
        host: ActivityHost(feed: () => _zoneFeed(5)),
      ),
      act: _held,
    ),
    'zone2_swim': _case(
      () => on(Arch.laps, _zoneFeed(2)),
      draft: const {
        'lap_at': [41, 85, 128],
      },
      activity: () => _of(Arch.laps),
      act: _held,
    ),
  };
}

/// One line per thing with a place on screen. No colours, radii or shadows.
String _geometry(WidgetTester t) {
  final out = <String>[];
  String at(RenderBox b) {
    final o = b.localToGlobal(Offset.zero);
    return [
      o.dx,
      o.dy,
      b.size.width,
      b.size.height,
    ].map((v) => v.toStringAsFixed(1)).join(',');
  }

  void walk(RenderObject r) {
    if (r is RenderBox && r.hasSize) {
      if (r is RenderParagraph) {
        final s = r.text.style;
        final text = r.text.toPlainText().replaceAllMapped(
          RegExp(r'[^\x20-\x7e]'),
          (m) => '<${m[0]!.runes.first.toRadixString(16)}>',
        );
        out.add('text ${at(r)} ${s?.fontSize} ${s?.fontWeight?.value} "$text"');
      } else if (r is RenderDecoratedBox) {
        out.add('box ${at(r)}');
      } else if (r is RenderCustomPaint) {
        out.add('paint ${at(r)}');
      }
    }
    r.visitChildren(walk);
  }

  walk(t.binding.renderViews.first);
  for (final e in find.byType(Pressable).evaluate()) {
    final w = e.widget as Pressable;
    out.add(
      'tap ${at(e.renderObject! as RenderBox)} '
      '${w.onTap == null ? 'off' : 'on'} ${w.semanticLabel ?? ''}',
    );
  }
  return '${out.join('\n')}\n';
}

/// Puts one case on a 360 x 800 phone and lets it settle.
Future<void> _open(WidgetTester t, _Case c, double scale) async {
  SharedPreferences.setMockInitialValues({});
  await Prefs.ensureLoaded();
  LiveDraft.clear();
  t.view.physicalSize = Size(360 * 2, c.height * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  addTearDown(LiveDraft.clear);
  if (c.draft != null) {
    final d = LiveDraft.begin(c.activity!());
    c.draft!.forEach(d.put);
    d.setPaused(true);
  }
  _now = DateTime(2026, 10, 1, 8);
  await pc.withClock(
    pc.Clock(() => _now),
    () => t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: c.screen(),
      ),
    ),
  );
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      _now = _now.add(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  await settle();
  if (c.act != null) {
    await c.act!(t);
    await settle();
  }
}

Finder _painted<T extends CustomPainter>() =>
    find.byWidgetPredicate((w) => w is CustomPaint && w.painter is T);

/// Compares as usual, and keeps the image it was given next to the failures
/// when it differs or has no baseline, so a deliberate change can be looked at
/// and committed from the CI artifact.
class _KeepActual extends LocalFileComparator {
  _KeepActual(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    var ok = false;
    try {
      ok =
          File.fromUri(basedir.resolve(golden.path)).existsSync() &&
          await super.compare(imageBytes, golden);
    } finally {
      if (!ok) {
        final name = golden.pathSegments.last.replaceAll('.png', '');
        final out = File.fromUri(
          basedir.resolve('failures/${name}_actual.png'),
        );
        out.parent.createSync(recursive: true);
        out.writeAsBytesSync(imageBytes);
      }
    }
    return ok;
  }
}

void main() {
  setUpAll(() async {
    await loadFonts();
    goldenFileComparator = _KeepActual(
      (goldenFileComparator as LocalFileComparator).basedir.resolve(
        'live_golden.dart',
      ),
    );
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('pose name and hold are clear of the breath ring x$scale', (
      t,
    ) async {
      await _open(t, _cases['flow']!, scale);
      final ring = t.getRect(_painted<BreathRing>());
      for (final f in [find.text('Mountain'), find.textContaining('Hold')]) {
        expect(ring.overlaps(t.getRect(f)), isFalse, reason: '$f in $ring');
      }
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Previous stays one word on one line x$scale', (t) async {
      await _open(t, _cases['flow']!, scale);
      final word = find.textContaining(
        RegExp(r'^previous$', caseSensitive: false),
      );
      expect(t.getSize(word).height, lessThan(24 * scale * 1.5));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('logged line sits inside the rest ring x$scale', (t) async {
      await _open(t, _cases['strength_rest']!, scale);
      final ring = t.getRect(_painted<Ring>());
      final line = t.getRect(find.textContaining('logged'));
      for (final corner in [line.bottomLeft, line.bottomRight]) {
        expect(
          (corner - ring.center).distance,
          lessThan(ring.width / 2 - 8),
          reason: '$line in $ring',
        );
      }
      await t.pumpWidget(const SizedBox());
    });
  }

  // An activity's colour is data: Supreme must not swap it for lavender, even
  // when it is one of the generic green, blue or indigo accents.
  testWidgets('match keeps the activity colour', (t) async {
    final match = allActivities.firstWhere(
      (a) =>
          archOf(a) == Arch.match &&
          (a.color == C.green || a.color == C.blue || a.color == C.indigo),
    );
    await t.pumpWidget(
      MaterialApp(theme: buildTheme(Brightness.light), home: liveFor(match)),
    );
    await t.pump();
    final p = P.of(t.element(find.byType(LiveShell)));
    final box = t.widget<Container>(
      find
          .descendant(
            of: find.byType(BigButton),
            matching: find.byType(Container),
          )
          .first,
    );
    expect((box.decoration! as BoxDecoration).color, p.wash(match.color));
    await t.pumpWidget(const SizedBox());
  });

  for (final scale in [1.0, 1.3]) {
    for (final entry in _cases.entries) {
      final name = 'live_${entry.key}${scale == 1.0 ? '' : '_x13'}';
      final c = entry.value;
      testWidgets(name, (t) async {
        await _open(t, c, scale);
        expect(t.takeException(), isNull, reason: '$name: layout error');

        final file = File.fromUri(
          (goldenFileComparator as LocalFileComparator).basedir.resolve(
            'goldens/$name.txt',
          ),
        );
        final now = _geometry(t);
        // Both comparisons run before either failure is raised, so a deliberate
        // change leaves its picture AND its geometry in the CI artifact.
        Object? problem;
        if (autoUpdateGoldenFiles) {
          file.parent.createSync(recursive: true);
          file.writeAsStringSync(now);
        } else {
          final want = file.existsSync() ? file.readAsStringSync() : '';
          if (want != now) {
            final out = File.fromUri(
              file.parent.uri.resolve('../failures/$name.txt'),
            );
            out.parent.createSync(recursive: true);
            out.writeAsStringSync(now);
            problem = '$name: layout moved from the committed baseline';
          }
        }
        try {
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        } catch (e) {
          problem ??= e;
        }
        if (problem != null) fail('$problem');
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
