import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/activities.dart';
import 'package:openstrap_edge/hs/activity_screen.dart';
import 'package:openstrap_edge/hs/fixed_days.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs/sports.dart';
import 'package:openstrap_edge/hs/suggest_policy.dart';
import 'package:openstrap_edge/hs/suggestion_cards.dart';
import 'package:openstrap_edge/hs/timeline.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../../packages/supreme_overlay/test/fixtures.dart';
import 'coach_fakes.dart';
import 'hs_fakes.dart';

/// Monday 23 November, seen from Tuesday 08:30.
final Map<String, Object?> kMonday = {...kCoachDay, 'missed': <String>[]};
const kMondaySlot = 'fx-legs-20261123';

void main() {
  late CoachServer server;
  late CoachRows rows;
  late HsOverlayHost host;
  late HsActivities model;

  Future<void> start({
    Map<String, Object?>? day,
    bool coach = true,
    DateTime Function()? now,
    Future<List<HsPlaced>> Function()? waiting,
  }) async {
    server = CoachServer()
      ..coach = coach
      ..fixed = [day ?? kMonday]
      ..slots = [slot(kMondaySlot, '2026-11-23', 'fixed', 'Gym', '60 min')];
    rows = CoachRows();
    host = hostFor(server, MemoryTokens('tok'));
    await host.load();
    model = HsActivities(host: host, strap: rows, waiting: waiting, now: now ?? () => kNow);
    await model.load();
  }

  Map<String, dynamic> session(String type, DateTime at, {int minutes = 60}) => {
        'source': 'auto', 'id': 'suggestion:x', 'status': 'done', 'type': type, 'strain': 8.5, 'avg_hr': 131,
        'start_ts': at.millisecondsSinceEpoch ~/ 1000,
        'end_ts': at.add(Duration(minutes: minutes)).millisecondsSinceEpoch ~/ 1000,
      };

  Future<void> show(WidgetTester t, Widget child) async {
    t.view.physicalSize = const Size(412 * 2, 1400 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: child));
    await t.pumpAndSettle();
  }

  Widget section() => Scaffold(body: ListView(children: [HsCoachDays(host: host, model: model)]));

  group('when it is asked', () {
    test('the band saw nothing: asked', () async {
      await start();
      expect([for (final s in model.openSlots) s.slotId], [kMondaySlot]);
    });

    test('answered "No": not asked', () async {
      await start(day: kCoachDay);
      expect(model.openSlots, isEmpty);
    });

    for (final (what, type, hour, asked) in [
      ('that sport, another time of the day', 'weight_training', 18, false),
      ('an effort nobody named, at that time', 'other', 7, false),
      ('an effort at another time', 'other', 15, true),
      ('a walk at that time', 'walking', 7, true),
      ('an effort that ran into the hour before', 'other', 5, true),
    ]) {
      test('$what: ${asked ? 'asked' : 'not asked'}', () async {
        await start();
        rows.rows.add(session(type, DateTime(2026, 11, 23, hour)));
        await model.load();
        expect(model.openSlots, hasLength(asked ? 1 : 0));
      });
    }

    test('not before it can have happened', () async {
      for (final (minute, asked) in [(59, false), (60, true)]) {
        await start(now: () => DateTime(2026, 11, 23, 7, minute));
        expect(model.openSlots, hasLength(asked ? 1 : 0), reason: '$minute min in');
      }
    });

    List<HsPlaced> effort(DateTime at, int minutes) => hsPlace([
          HsBoutFacts(
            id: 'a', start: at, end: at.add(Duration(minutes: minutes)), covered: .97, elevated: .9,
            avgBpm: 142, restingBpm: 55, maxBpm: 188, trace: [for (var i = 0; i < minutes; i++) 120.0 + i % 9],
          ),
        ], kNow);

    test('not while the effort itself still asks what it was', () async {
      for (final (hour, asked) in [(8, false), (12, true)]) {
        await start(waiting: () async => effort(DateTime(2026, 11, 23, hour, 10), 85));
        expect(model.openSlots, hasLength(asked ? 1 : 0), reason: 'effort at $hour:10');
      }
      await start(waiting: () async => throw StateError('locked'));
      expect(model.openSlots, isEmpty, reason: 'cannot say the band saw nothing');
    });

    test('a read overtaken by a newer one, or a failed one, asks nothing meanwhile', () async {
      final gates = <Completer<List<HsPlaced>>>[];
      await start();
      model = HsActivities(host: host, strap: rows, now: () => kNow, waiting: () {
        gates.add(Completer());
        return gates.last.future;
      });
      final first = model.load();
      await pumpEventQueue();
      final second = model.load();
      await pumpEventQueue();
      gates[0].complete(const []);
      await first;
      expect(model.loading, isTrue);
      expect(model.openSlots, isEmpty);
      gates[1].complete(effort(DateTime(2026, 11, 23, 8, 10), 85));
      await second;
      expect(model.loading, isFalse);
      expect(model.openSlots, isEmpty);

      await start();
      server.noList = true;
      await model.load();
      expect(model.loadFailed, isTrue);
      server.noList = false;
      final again = model.load();
      expect(model.loadFailed, isTrue, reason: 'not read yet');
      await again;
      expect(model.loadFailed, isFalse);
    });

    test('loaded before the switch was known: asks only after the next read', () async {
      await start(coach: false, waiting: () async => effort(DateTime(2026, 11, 23, 8, 10), 85));
      server.coach = true;
      await host.resume();
      expect(host.sports.on, isTrue);
      expect(model.openSlots, isEmpty);
      await model.load();
      expect(model.openSlots, isEmpty);
    });

    test('a read from before the day asks nothing the next morning', () async {
      var clock = DateTime(2026, 11, 23, 5, 30);
      await start(now: () => clock);
      expect(model.openSlots, isEmpty);
      clock = kNow;
      expect(model.openSlots, isEmpty, reason: 'nobody has looked since');
      await model.load();
      expect(model.openSlots, hasLength(1));
    });

    test('a reload that cannot read the band asks nothing, before and after it ends', () async {
      await start(day: {...kMonday, 'kind': 'swim', 'legs': null});
      rows.rows.add(session('swimming', DateTime(2026, 11, 23, 18)));
      await model.load();
      expect(model.openSlots, isEmpty);
      rows.fail = true;
      final gate = server.hold = Completer<void>();
      final again = model.load();
      await pumpEventQueue();
      expect(model.openSlots, isEmpty, reason: 'still what the last read found');
      gate.complete();
      await again;
      expect(model.loadFailed, isTrue);
      expect(model.openSlots, isEmpty);
    });

    test('a delete that failed is still said when another read ends later', () async {
      await start();
      server.noDelete = true;
      final gate = server.hold = Completer<void>();
      final at = DateTime(2026, 11, 23, 12);
      final deleting = model.remove(HsSession(
          start: at, end: at.add(const Duration(hours: 1)), kind: 'padel', from: HsFrom.manual, opId: 'op-1'));
      await pumpEventQueue();
      final other = model.load();
      await pumpEventQueue();
      gate.complete();
      await deleting;
      await other;
      expect(model.problem, startsWith('Not deleted on your server yet'));
      await model.load();
      expect(model.problem, isNull);
    });

    test('a swim typed in at another time answers a swim day', () async {
      await start(day: {...kMonday, 'kind': 'swim', 'legs': null});
      expect(model.openSlots, hasLength(1));
      rows.rows.add(session('swimming', DateTime(2026, 11, 23, 18)));
      await model.load();
      expect(model.openSlots, isEmpty);
    });

    test('Sunday is still asked about on Monday and Tuesday, not on Wednesday', () async {
      final sunday = {...kMonday, 'slot_id': 'club', 'weekday': 6, 'time': '19:00', 'kind': 'hockey', 'legs': null};
      for (final (day, asked) in [(23, true), (24, true), (25, false)]) {
        await start(day: sunday, now: () => DateTime(2026, 11, day, 8));
        expect([for (final s in model.openSlots) if (s.slotId.startsWith('fx-club')) s.slotId],
            [if (asked) 'fx-club-20261122'], reason: 'on the $day');
      }
      await start(day: {...sunday, 'missed': ['2026-11-22']}, now: () => DateTime(2026, 11, 23, 8));
      expect(model.openSlots.where((s) => s.slotId.startsWith('fx-club')), isEmpty);
    });

    test('without the capability it is asked as before', () async {
      await start(coach: false);
      rows.rows.add(session('weight_training', DateTime(2026, 11, 23, 7)));
      await model.load();
      expect(model.openSlots, hasLength(1));
    });
  });

  test('the question names the sport and the day', () {
    WeekSlot on(DateTime d) =>
        WeekSlot(slotId: 'x', date: d, kind: SlotKind.fixed, title: 'Club night', size: '', state: SlotState.planned);
    HsFixedDay day(String? kind) => HsFixedDay(id: 'a', weekday: 0, time: '19:00', title: 'Club night', kind: kind);
    final today = DateTime(2026, 11, 25);
    expect(hsDidYou(on(DateTime(2026, 11, 24)), day('hockey'), today), 'Did you play hockey yesterday?');
    expect(hsDidYou(on(DateTime(2026, 11, 23)), day('gym'), today), 'Did you go to the gym on Monday?');
    expect(hsDidYou(on(today), day('swim'), today), 'Did you swim today?');
    expect(hsDidYou(on(today), day(null), today), 'Did "Club night" happen today?');
  });

  testWidgets('switched off nothing shows', (t) async {
    await t.runAsync(() => start(coach: false));
    await show(t, section());
    expect(find.byType(Surface), findsNothing);
    expect(find.text('Fixed days'), findsNothing);
  });

  testWidgets('"No" goes to the server; not taken says so', (t) async {
    await t.runAsync(start);
    await show(t, section());
    expect(find.text('Did you go to the gym yesterday?'), findsOneWidget);
    server.offline = true;
    await t.tap(find.text('No'));
    await t.pumpAndSettle();
    expect(find.text('Your server did not get that. Try again.'), findsOneWidget);
    server.offline = false;
    await t.tap(find.text('No'));
    await t.pumpAndSettle();
    expect(jsonDecode(server.puts.single.body!), {'slot_id': kMondaySlot, 'missed': true});
    expect(find.text('Your server did not get that. Try again.'), findsNothing);
  });

  testWidgets('not asked while a source could not be read', (t) async {
    await t.runAsync(start);
    server.noList = true;
    await show(t, section());
    expect(find.text('Fixed days'), findsOneWidget);
    expect(find.text('Did you go to the gym yesterday?'), findsNothing);
  });

  testWidgets('"Yes" confirms that day with its own sport and time', (t) async {
    await t.runAsync(start);
    await show(t, section());
    await t.tap(find.text('Yes'));
    await t.pumpAndSettle();
    await t.tap(find.text('Save').last);
    await t.pumpAndSettle();
    final sent = server.stored.single;
    expect([sent['kind'], sent['source'], sent['slot_id']], ['gym', 'slot_confirm', kMondaySlot]);
    expect(DateTime.parse('${sent['start']}').toLocal(), DateTime(2026, 11, 23, 7));
  });

  testWidgets('the activity screen asks the same way', (t) async {
    await t.runAsync(start);
    await show(t, HsActivityScreen(model: model));
    expect(find.text('Did you go to the gym yesterday?'), findsOneWidget);
    expect(find.text('No'), findsOneWidget);
  });

  group('fixed days', () {
    testWidgets('adding one keeps the others', (t) async {
      await t.runAsync(start);
      await show(t, HsFixedDaysScreen(host: host));
      expect(find.text('Gym, legs'), findsOneWidget);
      expect(find.text('Mon 07:00'), findsOneWidget);
      await t.tap(find.text('Add a day'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(server.puts, isEmpty, reason: 'nothing chosen yet');
      await t.tap(find.text('Hockey'));
      await t.tap(find.text('Sun'));
      await t.pumpAndSettle();
      expect(find.text('Hockey always counts as hard.'), findsOneWidget);
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      final slots = (jsonDecode(server.puts.single.body!) as Map)['slots'] as List;
      expect(slots.first, {
        'slot_id': 'legs', 'weekday': 0, 'time': '07:00', 'title': 'Gym', 'match': false, 'kind': 'gym', 'legs': true,
      });
      expect(slots.last, {
        'slot_id': matches(r'^[a-z0-9]{1,12}$'), 'weekday': 6, 'time': '19:00', 'title': 'Hockey', 'match': false,
        'kind': 'hockey',
      });
      expect(find.text('Sun 19:00'), findsOneWidget);
    });

    testWidgets('changing one keeps its id; removing it removes only it', (t) async {
      await t.runAsync(start);
      await show(t, HsFixedDaysScreen(host: host));
      await t.tap(find.text('Gym, legs'));
      await t.pumpAndSettle();
      await t.tap(find.text('Wed'));
      await t.tap(find.text('Leg day'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      var slots = (jsonDecode(server.puts.last.body!) as Map)['slots'] as List;
      expect([for (final s in slots) '${s['slot_id']} ${s['weekday']} ${s['legs']}'], ['legs 2 false']);
      await t.tap(find.text('Gym'));
      await t.pumpAndSettle();
      await t.tap(find.text('Remove this day'));
      await t.pumpAndSettle();
      slots = (jsonDecode(server.puts.last.body!) as Map)['slots'] as List;
      expect(slots, isEmpty);
    });

    testWidgets('a day added on another phone meanwhile is not lost', (t) async {
      await t.runAsync(start);
      await show(t, HsFixedDaysScreen(host: host));
      server.fixed = [
        kMonday,
        {'slot_id': 'new', 'weekday': 5, 'time': '19:00', 'title': 'Hockey', 'match': false, 'kind': 'hockey'},
      ];
      await t.tap(find.text('Gym, legs'));
      await t.pumpAndSettle();
      await t.tap(find.text('Wed'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(server.puts, isEmpty);
      expect(find.textContaining('changed on another phone'), findsOneWidget);
      expect(find.text('Sat 19:00'), findsOneWidget);
      expect(find.text('Mon 07:00'), findsOneWidget);
    });

    for (final what in ['offline', 'a day that cannot be read']) {
      testWidgets('$what: nothing can be saved over them', (t) async {
        await t.runAsync(start);
        what == 'offline' ? server.offline = true : server.fixed = [{...kMonday, 'time': 'late'}];
        await show(t, HsFixedDaysScreen(host: host));
        expect(find.text('Could not read your fixed days. Nothing was changed.'), findsOneWidget);
        expect(find.text('Add a day'), findsNothing);
        server
          ..offline = false
          ..fixed = [kMonday];
        await t.tap(find.text('Try again'));
        await t.pumpAndSettle();
        expect(find.text('Gym, legs'), findsOneWidget);
      });
    }
  });

  group('What was that?', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    final at = DateTime(2026, 11, 23, 19, 5);
    final placed = hsPlace([
      HsBoutFacts(
        id: 'a', start: at, end: at.add(const Duration(minutes: 70)), covered: .97, elevated: .9,
        avgBpm: 142, restingBpm: 55, maxBpm: 188, trace: [for (var i = 0; i < 70; i++) 120.0 + i % 9],
      ),
    ], kNow);

    Future<void> ask(WidgetTester t, Future<void> Function(HsPlaced, String, bool)? onName) => show(
          t,
          Scaffold(
            body: ListView(children: [
              HsSuggestionSection(placed: placed, onLabel: (_) {}, onDiscard: (_) async {}, onName: onName),
            ]),
          ),
        );

    testWidgets('sport and how hard, then Save', (t) async {
      final said = <String>[];
      await ask(t, (p, type, hard) async => said.add('${p.id} $type $hard'));
      expect(find.text('MON 19:05 TO 20:15, 70 MIN'), findsOneWidget);
      await t.tap(find.text('Gym'));
      await t.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
      await t.tap(find.text('Medium'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pump();
      expect(said, ['a weight_training false']);
    });

    testWidgets('not saved: says so and can be tried again', (t) async {
      var tries = 0;
      await ask(t, (p, type, hard) async {
        tries++;
        throw StateError('full');
      });
      await t.tap(find.text('Hockey'));
      await t.tap(find.text('Hard'));
      await t.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await t.tap(find.text('Save'));
        await t.pumpAndSettle();
        expect(find.text('Could not save that. Try again.'), findsOneWidget);
      }
      expect(tries, 2);
    });

    testWidgets('without the coach the card is the old one', (t) async {
      await ask(t, null);
      expect(find.text('What was that?'), findsNothing);
      expect(find.text('Label sport'), findsOneWidget);
    });
  });
}
