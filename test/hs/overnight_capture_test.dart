import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overnight_capture.dart';
import 'package:openstrap_edge/hs/overnight_nights.dart';

void main() {
  late DateTime clock;
  late bool wanted;
  late bool reachable;
  late int opens;
  late int closes;
  late Completer<void> link;
  late void Function(HrSample) emit;
  late List<HrSample> saved;
  late bool diskFails;
  late OvernightCapture capture;

  setUp(() {
    clock = DateTime(2026, 12, 3, 22);
    wanted = true;
    reachable = true;
    opens = 0;
    closes = 0;
    saved = [];
    diskFails = false;
    capture = OvernightCapture(
      wants: () async => wanted,
      open: (onSample) async {
        opens++;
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
    );
  });

  Future<void> after(int minutes) {
    clock = clock.add(Duration(minutes: minutes));
    return capture.tick();
  }

  test('opens once, saves each tick, closes when unwanted', () async {
    await capture.tick();
    await after(1);
    expect(opens, 1);
    emit(const HrSample(1, 60));
    await after(1);
    expect(saved.length, 1);
    emit(const HrSample(2, 61));
    wanted = false;
    await after(1);
    expect(saved.length, 2);
    expect(closes, 1);
    expect(capture.capturing, isFalse);
  });

  test('backs off while the band is unreachable', () async {
    reachable = false;
    await capture.tick();
    expect(opens, 1);
    await after(1);
    expect(opens, 2);
    await after(1);
    expect(opens, 2);
    await after(1);
    expect(opens, 3);
  });

  test('reopens after the link drops', () async {
    await capture.tick();
    link.complete();
    await Future<void>.delayed(Duration.zero);
    expect(capture.capturing, isFalse);
    await after(1);
    expect(opens, 2);
    expect(capture.capturing, isTrue);
  });

  test('a failed write keeps the samples', () async {
    await capture.tick();
    emit(const HrSample(1, 60));
    diskFails = true;
    await after(1);
    diskFails = false;
    await after(1);
    expect(saved.length, 1);
  });
}
