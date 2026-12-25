import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overnight_capture.dart';
import 'package:openstrap_edge/hs/overnight_nights.dart';

void main() {
  late bool wanted;
  late bool reachable;
  late bool refused;
  late DateTime clock;
  late List<String> outcomes;
  late int opens;
  late int closes;
  late Completer<void> link;
  late void Function(HrSample) emit;
  late List<HrSample> saved;
  late bool diskFails;
  late OvernightCapture capture;

  setUp(() {
    wanted = true;
    reachable = true;
    refused = false;
    clock = DateTime(2026, 12, 3, 22);
    outcomes = [];
    opens = 0;
    closes = 0;
    saved = [];
    diskFails = false;
    capture = OvernightCapture(
      wants: () async => wanted,
      open: (onSample) async {
        opens++;
        if (refused) throw StateError('cccd');
        if (!reachable) return null;
        emit = onSample;
        link = Completer<void>();
        return HrFeed(done: link.future, close: () async => closes++);
      },
      save: (b) async {
        if (diskFails) throw StateError('disk');
        saved.addAll(b);
      },
      now: () => clock,
      onOutcome: (o) async => outcomes.add(o),
    );
  });

  test('opens once, saves each tick, closes when unwanted', () async {
    await capture.tick();
    await capture.tick();
    expect(opens, 1);
    emit(const HrSample(1, 60));
    await capture.tick();
    expect(saved.length, 1);
    emit(const HrSample(2, 61));
    wanted = false;
    await capture.tick();
    expect(saved.length, 2);
    expect(closes, 1);
    expect(capture.capturing, isFalse);
  });

  test('tries again each tick until there is a link', () async {
    reachable = false;
    await capture.tick();
    await capture.tick();
    expect(opens, 2);
    expect(capture.capturing, isFalse);
    reachable = true;
    await capture.tick();
    expect(capture.capturing, isTrue);
  });

  test('backs off refused subscribes, gives up, logs each change once', () async {
    refused = true;
    Future<void> at(int minutes) {
      clock = clock.add(Duration(minutes: minutes));
      return capture.tick();
    }

    await at(0);
    await at(0);
    expect(opens, 1);
    for (final wait in kSubscribeBackoffMinutes) {
      await at(wait);
    }
    expect(opens, 6);
    await at(60);
    expect(opens, 6);
    expect(outcomes, [
      'subscribe failed: StateError',
      'gave up after 6 failed subscribes',
    ]);
    // The next time it is wanted, it tries afresh.
    wanted = false;
    await at(1);
    wanted = true;
    refused = false;
    await at(1);
    expect(capture.capturing, isTrue);
    expect(outcomes.last, 'attached');
  });

  test('a new night tries again even when wanted all along', () async {
    refused = true;
    for (var i = 0; i < 8; i++) {
      await capture.tick();
      clock = clock.add(const Duration(minutes: 15));
    }
    expect(opens, 6);
    clock = DateTime(2026, 12, 4, 22);
    await capture.tick();
    expect(opens, 7);
  });

  test('logs every attach after a drop', () async {
    await capture.tick();
    link.complete();
    await Future<void>.delayed(Duration.zero);
    await capture.tick();
    expect(outcomes, ['attached', 'attached']);
  });

  test('reopens after the link drops', () async {
    await capture.tick();
    link.complete();
    await Future<void>.delayed(Duration.zero);
    expect(capture.capturing, isFalse);
    await capture.tick();
    expect(opens, 2);
    expect(capture.capturing, isTrue);
  });

  test('a failed write keeps the samples', () async {
    await capture.tick();
    emit(const HrSample(1, 60));
    diskFails = true;
    await capture.tick();
    diskFails = false;
    await capture.tick();
    expect(saved.length, 1);
  });
}
