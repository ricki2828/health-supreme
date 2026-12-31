// Unit & widget tests for Daily Habit Score (0-100) Light Ledger UI and host
// contract alignment against the companion-server canonical sample fixture.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show SemanticsAction, SemanticsActionEvent;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/habit_score_card.dart';
import 'package:openstrap_edge/hs/habit_score_model.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/today_section.dart';
import 'package:openstrap_edge/ui2/theme.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../../packages/supreme_overlay/test/fixtures.dart';
import 'hs_fakes.dart';

Map<String, Object?> _loadSharedSample() {
  final raw = File('test/hs/fixtures/shared-habit-sample.json').readAsStringSync();
  return jsonDecode(raw) as Map<String, Object?>;
}

class _HabitFakeServer extends FakeServer {
  _HabitFakeServer(this.habitScoreJson);
  Map<String, Object?> habitScoreJson;
  final List<Map<String, Object?>> v2Posts = [];
  bool down = false, gone = false;
  int status = 200;
  bool Function(Map<String, Object?> edit) reject = (_) => false;
  Completer<void>? hold, holdGet;

  @override
  Future<OverlayReply> send(OverlayRequest r) async {
    sent.add(r);
    final path = r.path.replaceFirst(RegExp('^/'), '');
    if (r.method == 'GET' && path.startsWith('v1/overlay')) {
      if (down) throw const OverlayNetworkError();
      final reply = OverlayReply(200, jsonEncode({...overlayJson(), if (!gone) 'habit_score': habitScoreJson}));
      await holdGet?.future;
      return reply;
    }
    if (r.method == 'POST' && path == 'v1/overlay/habits/v2') {
      final body = jsonDecode(r.body!) as Map<String, Object?>;
      v2Posts.add(body);
      await hold?.future;
      if (down) throw const OverlayNetworkError();
      if (status != 200) return OverlayReply(status, '{}');
      final edits = (body['edits'] as List).cast<Map<String, Object?>>();
      for (final e in edits.where((e) => !reject(e))) {
        for (final day in [habitScoreJson['today'] as Map, habitScoreJson['yesterday'] as Map, ...(habitScoreJson['days'] as Map).values.cast<Map>()]) {
          if (day['day'] != e['day']) continue;
          final p = (day['pillars'] as Map)[e['pillar']] as Map;
          p['value'] = e['value'];
          p['edited_at'] = e['edited_at'];
        }
      }
      return OverlayReply(
        200,
        jsonEncode({
          'results': [for (final e in edits) {'op_id': e['op_id'], 'status': reject(e) ? 'rejected' : 'applied'}],
          'habit_score': habitScoreJson,
        }),
      );
    }
    return super.send(r);
  }
}

HsHabitScoreSnapshot _snapshotWith({
  required int? score,
  required String band,
  required String status,
  double? baseScore = 100.0,
  double alcoholMult = 1.0,
  String? alcoholVal = 'none',
}) {
  final sample = _loadSharedSample()['overlay_habit_score'] as Map<String, Object?>;
  final clone = jsonDecode(jsonEncode(sample)) as Map<String, Object?>;
  final today = clone['today'] as Map<String, Object?>;
  today['score'] = score;
  today['band'] = band;
  today['status'] = status;
  today['base_score'] = baseScore;
  today['alcohol_mult'] = alcoholMult;
  final pillars = today['pillars'] as Map<String, Object?>;
  final alc = pillars['alcohol'] as Map<String, Object?>;
  alc['value'] = alcoholVal;
  alc['multiplier'] = alcoholMult;
  (clone['days'] as Map)[today['day']] = today;   // the server sends today in both places
  return HsHabitScoreSnapshot.fromJson(clone)!;
}

void main() {
  test('parses canonical server-generated shared-habit-sample.json (07:00 SGT)', () {
    final sample = _loadSharedSample();
    final snap = HsHabitScoreSnapshot.fromJson(sample['overlay_habit_score']);
    expect(snap, isNotNull);
    expect(snap!.formulaV, 1);
    expect(snap.todayDay, '2030-01-05');
    expect(snap.yesterdayDay, '2030-01-04');
    expect(snap.rolloverHour, 4);
    expect(snap.greenMin, 75);
    expect(snap.amberMin, 50);
    expect(snap.editableDays, ['2030-01-02', '2030-01-03', '2030-01-04', '2030-01-05']);

    expect(snap.today.score, 85);
    expect(snap.today.band, HsHabitBand.green);
    expect(snap.today.status, 'provisional');
    expect(snap.today.alcoholMult, 0.85);
    expect(snap.today.pillar(HsHabitPillarKind.alcohol).value, 'few');
    expect(snap.today.pillar(HsHabitPillarKind.alcohol).source, 'deck');
    expect(snap.today.pillar(HsHabitPillarKind.sleepNight).isAuto, isTrue);
    expect(snap.today.pillar(HsHabitPillarKind.sleepNight).detail, contains('7h24'));
    expect(snap.today.pillar(HsHabitPillarKind.exercise).isAuto, isTrue);
    expect(snap.today.pillar(HsHabitPillarKind.exercise).detail, contains('Tempo run'));

    expect(snap.yesterday.score, 85);
    expect(snap.yesterday.status, 'final');
    expect(snap.history.length, 30);
    expect(snap.last14Days.length, 14);
    expect(snap.avg7d, isNotNull);
  });

  testWidgets('renders Green, Amber, Red (heavy alcohol), Provisional, and Unlogged states', (tester) async {
    for (final (label, snap, wantText, wantPill) in [
      ('green-live', _snapshotWith(score: 85, band: 'green', status: 'provisional', alcoholMult: 0.85, alcoholVal: 'few'), '~85', 'GREEN · LIVE'),
      ('amber-final', _snapshotWith(score: 67, band: 'amber', status: 'final', baseScore: 79, alcoholMult: 0.85, alcoholVal: 'few'), '67', 'AMBER · MIXED'),
      ('red-heavy', _snapshotWith(score: 30, band: 'red', status: 'final', baseScore: 100, alcoholMult: 0.30, alcoholVal: 'lot'), '30', 'RED · HIGH DRAG'),
      ('unlogged', _snapshotWith(score: null, band: 'none', status: 'unlogged', baseScore: null, alcoholMult: 1.0, alcoholVal: null), '—', 'NOT LOGGED'),
    ]) {
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: HsHabitScoreCard(snapshot: snap, selectedDay: snap.todayDay),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const ValueKey('hs-habit-score-number'))).data, wantText, reason: label);
      expect(find.text(wantPill), findsOneWidget, reason: label);
      expect(tester.takeException(), isNull, reason: label);
    }
  });

  testWidgets('Why sheet displays 5-pillar breakdown, heavy alcohol drag callout, and 30d trend', (tester) async {
    final redSnap = _snapshotWith(score: 30, band: 'red', status: 'final', baseScore: 100, alcoholMult: 0.30, alcoholVal: 'lot');
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: HsHabitScoreCard(snapshot: redSnap, selectedDay: redSnap.todayDay),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('hs-habit-why-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('hs-habit-why-sheet')), findsOneWidget);
    expect(find.text('WHY THIS NUMBER'), findsOneWidget);
    expect(find.text('30-DAY TREND'), findsOneWidget);
    expect(find.textContaining('5+ drinks suppresses restorative HRV sleep'), findsOneWidget);
    expect(find.text('Added Sugar'), findsOneWidget);
    expect(find.text('Alcohol Multiplier'), findsOneWidget);
  });

  testWidgets('360dp narrow viewport, 1.4x text scale, and Reduce Motion have zero overflow', (tester) async {
    tester.view.physicalSize = const Size(360 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final sample = _loadSharedSample();
    final snap = HsHabitScoreSnapshot.fromJson(sample['overlay_habit_score'])!;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          textScaler: const TextScaler.linear(1.4),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: HsHabitTodayBundle(
            snapshot: snap,
            onTapPillar: (_, _, _) {},
            onCleanDay: (_) {},
            onResetDay: (_) {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hs-habit-score-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('hs-habit-checkin-card')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a screen reader can press every button; the Why sheet fits at three times the text size', (tester) async {
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(360 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final snap = _snapshotWith(score: 30, band: 'red', status: 'final', alcoholMult: 0.30, alcoholVal: 'lot');
    final pressed = <String>[];
    Future<void> show(double scale) => tester.pumpWidget(MaterialApp(
          theme: buildTheme(Brightness.light),
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
          home: Scaffold(
            body: SingleChildScrollView(
              child: HsHabitTodayBundle(snapshot: snap, onTapPillar: (d, p, v) => pressed.add('$d ${p.wire} $v')),
            ),
          ),
        ));
    await show(1);
    for (final k in ['hs-habit-chip-sugar-little', 'hs-habit-tab-yesterday', 'hs-habit-dot-2030-01-03']) {
      final node = tester.getSemantics(find.byKey(ValueKey(k)));
      if (k.contains('sugar')) expect(node.label, 'Added Sugar: A little');
      if (k.contains('dot')) expect(node.label, matches(RegExp(r', score \d+, (green|amber|red)$')));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue, reason: k);
      tester.binding.performSemanticsAction(SemanticsActionEvent(type: SemanticsAction.tap, viewId: tester.view.viewId, nodeId: node.id));
      await tester.pumpAndSettle();
    }
    expect(pressed, ['2030-01-05 sugar little']);
    expect(find.textContaining('CHECK-IN · 3 JAN'), findsOneWidget);
    await show(3);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('hs-habit-why-button')));
    await tester.tap(find.byKey(const ValueKey('hs-habit-why-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hs-habit-why-sheet')), findsOneWidget);
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  testWidgets('Sleep: Auto with the hours is a choice of its own, an own answer is marked, a locked night has nothing to press', (tester) async {
    const chip = 'hs-habit-chip-sleep_night-';
    final pressed = <String?>[];
    Future<void> show(Map<String, Object?> night) {
      final clone = jsonDecode(jsonEncode(_loadSharedSample()['overlay_habit_score'])) as Map<String, Object?>;
      final today = clone['today'] as Map<String, Object?>;
      ((today['pillars'] as Map)['sleep_night'] as Map).addAll(<String, Object?>{'can_set': true, ...night});
      (clone['days'] as Map)[today['day']] = today;
      return tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: HsHabitTodayBundle(snapshot: HsHabitScoreSnapshot.fromJson(clone)!, onTapPillar: (_, _, v) => pressed.add(v)),
          ),
        ),
      ));
    }

    Future<void> tap(String v) async {
      await tester.ensureVisible(find.byKey(ValueKey('$chip$v')));
      await tester.tap(find.byKey(ValueKey('$chip$v')));
      await tester.pump();
    }

    await show({});
    expect(find.text('Auto 7h24', findRichText: true), findsOneWidget);
    await tap('auto'); // automatic already: nothing to send
    await tap('poor');
    expect(pressed, ['poor']);

    await show({'value': 'poor', 'mode': 'override', 'points': 0});
    expect(find.text('Set by you · strap says 7h24'), findsOneWidget);
    await tap('auto');
    await tap('poor'); // the same answer again takes it back too
    await tap('okay');
    expect(pressed, ['poor', null, null, 'okay']);

    await show({'can_set': false});
    expect(find.byKey(const ValueKey('${chip}auto')), findsOneWidget);
    expect(find.byKey(const ValueKey('${chip}great')), findsNothing);
    await tap('auto');
    expect(pressed, hasLength(4));
    expect(tester.widget<InkWell>(find.descendant(of: find.byKey(const ValueKey('${chip}auto')), matching: find.byType(InkWell))).onTap, isNull);

    await show({'value': 'okay', 'mode': 'manual', 'auto_sleep_min': null, 'points': 17, 'can_set': true});
    expect(find.byKey(const ValueKey('${chip}auto')), findsNothing);
    expect(find.byKey(const ValueKey('${chip}great')), findsOneWidget);
    expect(find.text('Set by you · no strap night'), findsOneWidget);
  });

  test('Sleep right after a press: the words of the old answer go, and a night that counts is left alone', () {
    HsHabitPillarState night(Map<String, Object?> j) => HsHabitPillarState.fromJson({'auto_sleep_min': 444, 'points': 28, ...j});
    const kind = HsHabitPillarKind.sleepNight, at = '2030-01-05T00:00:00Z';
    final back = night({'value': 'poor', 'mode': 'override', 'detail': 'Poor (override)'}).pressed(kind, null, at);
    expect((back.value, back.mode, back.detail, back.measuredSleep), (null, 'auto', null, '7h24'));
    final locked = night({'mode': 'auto', 'can_set': false});
    expect(locked.pressed(kind, 'great', at), same(locked));
  });

  testWidgets('back on TODAY by hand still means today after 04:00', (tester) async {
    final snap = _snapshotWith(score: 85, band: 'green', status: 'provisional');
    final pressed = <String>[];
    Future<void> show(HsHabitScoreSnapshot s) => tester.pumpWidget(MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(child: HsHabitTodayBundle(snapshot: s, onTapPillar: (d, _, _) => pressed.add(d))),
          ),
        ));
    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    await show(snap);
    await tap('hs-habit-tab-yesterday');
    await tap('hs-habit-tab-today');
    await show(snap.afterDays(1));
    await tap('hs-habit-chip-sugar-little');
    expect(pressed, ['2030-01-06']);
  });

  testWidgets('TodaySection wires host.habitScore taps to POST /v1/overlay/habits/v2', (tester) async {
    final sample = _loadSharedSample();
    final server = _HabitFakeServer(sample['overlay_habit_score'] as Map<String, Object?>);
    final host = hostFor(server, MemoryTokens('tok'));
    await tester.runAsync(host.load);

    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: HsTodaySection(host: host, checkinOnly: true, sleepWarning: false),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('hs-habit-score-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('hs-habit-checkin-card')), findsOneWidget);

    // Tap Sugar -> 'little'
    await tester.ensureVisible(find.byKey(const ValueKey('hs-habit-chip-sugar-little')));
    await tester.tap(find.byKey(const ValueKey('hs-habit-chip-sugar-little')));
    await tester.pumpAndSettle();
    expect(server.v2Posts, isNotEmpty);
    final edits = server.v2Posts.last['edits'] as List<Object?>;
    final first = edits.first as Map<String, Object?>;
    expect(first['day'], '2030-01-05');
    expect(first['pillar'], 'sugar');
    expect(first['value'], 'little');

    // Switch to Yesterday and tap Clean Day preset
    await tester.ensureVisible(find.byKey(const ValueKey('hs-habit-tab-yesterday')));
    await tester.tap(find.byKey(const ValueKey('hs-habit-tab-yesterday')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('hs-habit-clean-day')));
    await tester.tap(find.byKey(const ValueKey('hs-habit-clean-day')));
    await tester.pumpAndSettle();
    final clean = (server.v2Posts.last['edits'] as List).cast<Map<String, Object?>>();
    expect({for (final e in clean) e['pillar']: e['value']}, {'alcohol': 'none', 'nutrition': 'clean', 'sugar': 'none'});
    expect(clean.map((e) => e['day']).toSet(), {'2030-01-04'});
  });

  testWidgets('Legacy server without habit_score keeps legacy CheckinCard untouched', (tester) async {
    final host = hostFor(FakeServer(), MemoryTokens('tok'));
    await tester.runAsync(host.load);
    expect(host.habitScore, isNull);

    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: HsTodaySection(host: host, checkinOnly: true, sleepWarning: false),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hs-habit-score-card')), findsNothing);
    expect(find.byKey(const ValueKey('overlay-checkin-card')), findsOneWidget);
  });

  group('presses', () {
    final gen = DateTime.parse((_loadSharedSample()['overlay_habit_score'] as Map)['generated_at'] as String);
    late Directory dir;
    late DateTime clock;
    late _HabitFakeServer server;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('habits');
      clock = gen.toLocal();
      server = _HabitFakeServer(_loadSharedSample()['overlay_habit_score'] as Map<String, Object?>);
    });
    tearDown(() => dir.deleteSync(recursive: true));
    HsOverlayHost host() =>
        HsOverlayHost(transport: server, tokens: MemoryTokens('tok'), dataDir: dir, now: () => clock);
    const sugar = HsHabitPillarKind.sugar, alcohol = HsHabitPillarKind.alcohol;
    String? shown(HsOverlayHost h, [HsHabitPillarKind p = sugar]) => h.habitScore!.today.pillar(p).value;
    Map<String, Object?> edit(int post, [int i = 0]) => (server.v2Posts[post]['edits'] as List)[i] as Map<String, Object?>;

    test('without a connection a press stays, survives a restart and goes out once as the same press', () async {
      final a = host();
      await a.load();
      server.down = true;
      expect(await a.logHabitV2('2030-01-05', sugar, 'lot'), isFalse);
      expect(shown(a), 'lot');
      expect(a.habitNote, contains('Waiting'));
      final first = edit(0);

      final b = host();
      server.down = false;
      await b.load();
      expect(edit(1), first);
      expect(server.v2Posts, hasLength(2));
      expect(b.habitQueue.isEmpty, isTrue);
      expect(shown(b), 'lot');
      expect(b.habitNote, isNull);
      expect(File('${dir.path}/habit_queue.json').existsSync(), isFalse);
    });

    test('presses during a send go out after it, only the last per habit', () async {
      final h = host();
      await h.load();
      server.hold = Completer();
      final sends = [h.logHabitV2('2030-01-05', sugar, 'little')];
      for (var i = 0; i < 200 && server.v2Posts.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));   // it is written to the disk first
      }
      sends.add(h.logHabitV2('2030-01-05', sugar, 'lot'));
      sends.add(h.logHabitV2('2030-01-05', alcohol, 'mod'));
      sends.add(h.logHabitV2('2030-01-05', sugar, 'none'));
      expect(shown(h), 'none');
      server.hold!.complete();
      server.hold = null;
      await Future.wait(sends);
      expect(server.v2Posts, hasLength(2));
      expect({for (final e in server.v2Posts[1]['edits'] as List) (e as Map)['pillar']: e['value']}, {'sugar': 'none', 'alcohol': 'mod'});
      expect((shown(h), shown(h, alcohol)), ('none', 'mod'));
      expect(h.habitScoreSaving, isFalse);
    });

    test('refused: the old answer comes back and the card says so; no more tries', () async {
      final h = host();
      await h.load();
      final before = shown(h);
      for (final refuse in [() => server.status = 422, () { server.status = 200; server.reject = (_) => true; }]) {
        refuse();
        expect(await h.logHabitV2('2030-01-05', sugar, 'lot'), isFalse);
        expect(shown(h), before);
        expect(h.habitNote, contains('Not saved'));
        expect(h.habitQueue.isEmpty, isTrue);
      }
      server.reject = (_) => false;
      expect(await h.logHabitV2('2030-01-05', sugar, 'lot'), isTrue);
      expect(h.habitNote, isNull);
    });

    test('a 404 on habits leaves the other queued health data alone', () async {
      final h = host();
      await h.load();
      await h.uploads.addActivity({'op_id': 'keep'});
      server.status = 404;
      await h.logHabitV2('2030-01-05', sugar, 'lot');
      expect(h.uploads.length, 1);
      expect(h.linked, isTrue);
    });

    test('an answer from before the press does not undo it', () async {
      final h = host();
      await h.load();
      final old = jsonDecode(jsonEncode(server.habitScoreJson)) as Map<String, Object?>;
      server.habitScoreJson['generated_at'] = gen.add(const Duration(seconds: 5)).toIso8601String();
      await h.logHabitV2('2030-01-05', sugar, 'lot');
      server.habitScoreJson = old;
      await h.resume();
      expect(shown(h), 'lot');
    });

    test('answer from one minute before 04:00: two minutes later a press goes to the new day', () async {
      final four = DateTime(clock.year, clock.month, clock.day + 1, 4);
      server.habitScoreJson['generated_at'] = four.subtract(const Duration(minutes: 1)).toUtc().toIso8601String();
      clock = four.subtract(const Duration(minutes: 1));
      final h = host();
      await h.load();
      expect(h.habitScore!.todayDay, '2030-01-05');
      server.down = true;
      clock = four.add(const Duration(minutes: 1));
      expect(h.habitScore!.todayDay, '2030-01-06');
      await h.logHabitV2(h.habitScore!.todayDay, sugar, 'little');
      expect(edit(0)['day'], '2030-01-06');
      expect(shown(h), 'little');
      expect(h.habitScore!.yesterday.day, '2030-01-05');
    });

    test('days without an answer: blank days, no averages or streak that are not known', () {
      final s = HsHabitScoreSnapshot.fromJson(_loadSharedSample()['overlay_habit_score'])!.afterDays(2);
      expect(s.editableDays, ['2030-01-04', '2030-01-05', '2030-01-06', '2030-01-07']);
      expect((s.today.isUnlogged, s.yesterday.isUnlogged, s.days['2030-01-05']!.score), (true, true, 85));
      expect(s.last14Days.last.day, '2030-01-07');
      expect((s.avg7d, s.avg30d, s.greenStreak), (null, null, null));
    });

    test('a clock set back between two presses, and a restart: still later, and a new id', () async {
      final a = host();
      await a.load();
      server.down = true;
      await a.logHabitV2('2030-01-05', sugar, 'little');
      clock = clock.subtract(const Duration(minutes: 5));
      await a.logHabitV2('2030-01-05', sugar, 'lot');
      final b = host();
      await b.load();
      await b.logHabitV2('2030-01-05', sugar, 'none');
      final all = [for (final p in server.v2Posts) ((p['edits'] as List).single as Map)];
      DateTime at(String v) => DateTime.parse(all.lastWhere((e) => e['value'] == v)['edited_at'] as String);
      expect(at('lot').isAfter(at('little')), isTrue);
      expect(at('none').isAfter(at('lot')), isTrue);
      expect({for (final e in all) e['op_id']}, hasLength(3));
    });

    test('a phone clock that runs behind still makes the press the latest', () async {
      final h = host();
      await h.load();
      final later = gen.add(const Duration(hours: 1));
      for (final d in [server.habitScoreJson['today'], (server.habitScoreJson['days'] as Map)['2030-01-05']]) {
        (((d as Map)['pillars'] as Map)['sugar'] as Map)['edited_at'] = later.toIso8601String();
      }
      await h.resume();
      await h.logHabitV2('2030-01-05', sugar, 'lot');
      expect(DateTime.parse(edit(0)['edited_at'] as String).isAfter(later), isTrue);
    });

    Future<void> until(bool Function() ready) async {
      for (var i = 0; i < 400 && !ready(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(ready(), isTrue);
    }

    test('a reply that left before a press does not bring the old answer back', () async {
      final h = host();
      await h.load();
      final hold = server.holdGet = Completer();
      final n = server.sent.length;
      final reading = h.resume();
      await until(() => server.sent.length > n);
      expect(await h.logHabitV2('2030-01-05', sugar, 'lot'), isTrue);   // the same second by the server's clock
      hold.complete();
      server.holdGet = null;
      await reading;
      expect(shown(h), 'lot');
    });

    test('back the next morning without a connection: the screen is told it is a new day', () async {
      final h = host();
      await h.load();
      server.down = true;
      clock = clock.add(const Duration(hours: 24));
      String? seen;
      h.addListener(() => seen ??= h.habitScore?.todayDay);
      await h.resume();
      expect(seen, '2030-01-06');
    });

    test('three presses without a connection are one try, not three', () async {
      final h = host();
      await h.load();
      server.down = true;
      final hold = server.hold = Completer();
      final sends = [h.logHabitV2('2030-01-05', sugar, 'lot')];
      await until(() => server.v2Posts.isNotEmpty);
      sends.add(h.logHabitV2('2030-01-05', alcohol, 'mod'));
      sends.add(h.logHabitV2('2030-01-05', sugar, 'little'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      hold.complete();
      expect(await Future.wait(sends), [false, false, false]);
      expect(server.v2Posts, hasLength(1));
      expect(h.habitNote, contains('Waiting'));
    });

    test('nothing is sent once the server copy is being deleted, and the last send is over by then', () async {
      final h = host();
      await h.load();
      final hold = server.hold = Completer();
      final press = h.logHabitV2('2030-01-05', sugar, 'lot');
      await until(() => server.v2Posts.isNotEmpty);
      bool deleted() => server.sent.any((r) => r.method == 'DELETE');
      final off = h.deleteFromServer();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(deleted(), isFalse, reason: 'a press is still on its way');
      final second = h.logHabitV2('2030-01-05', alcohol, 'mod');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      hold.complete();
      await Future.wait([press, second]);
      await off;
      expect(deleted(), isTrue);
      expect(server.v2Posts, hasLength(1));
    });

    test('unlinked during a send: not said to be saved, and nothing is left over', () async {
      final h = host();
      await h.load();
      final hold = server.hold = Completer();
      final press = h.logHabitV2('2030-01-05', sugar, 'lot');
      await until(() => server.v2Posts.isNotEmpty);
      server.status = 401;
      hold.complete();
      expect(await press, isFalse);
      expect((h.linked, h.habitQueue.isEmpty, h.habitNote, h.habitScoreSaving), (false, true, null, false));
    });

    test('a server that lost the score takes waiting presses along, without a try', () async {
      final h = host();
      await h.load();
      server.down = true;
      await h.logHabitV2('2030-01-05', sugar, 'lot');
      server
        ..down = false
        ..gone = true;
      await h.resume();
      expect((h.habitScore, h.habitQueue.isEmpty, h.habitNote), (null, true, null));
      expect(server.v2Posts, hasLength(1));
    });

    // In New York the clocks change on both days; elsewhere they are plain days.
    test('04:00 is 04:00 on the clock on the wall when the clocks change', () async {
      for (final (from, to, day) in [
        (DateTime(2026, 3, 8, 3, 30), DateTime(2026, 3, 8, 4, 30), '2030-01-06'),
        (DateTime(2026, 11, 1, 0, 30), DateTime(2026, 11, 1, 3, 30), '2030-01-05'),
      ]) {
        server.habitScoreJson['generated_at'] = from.toUtc().toIso8601String();
        clock = from;
        final h = host();
        await h.load();
        clock = to;
        expect(h.habitScore!.todayDay, day, reason: '$to');
        for (final f in dir.listSync()) {
          f.deleteSync(recursive: true);
        }
      }
    });

    test('reset sends five clears; a server that no longer has the score brings the old card back', () async {
      final h = host();
      await h.load();
      await h.resetHabitDay('2030-01-05');
      expect(server.v2Posts.single['edits'], hasLength(5));
      expect((server.v2Posts.single['edits'] as List).every((e) => (e as Map)['value'] == null && e.containsKey('value')), isTrue);
      server.gone = true;
      await h.resume();
      expect(h.habitScore, isNull);
      expect(File('${dir.path}/habit_score.json').existsSync(), isFalse);
    });
  });
}
