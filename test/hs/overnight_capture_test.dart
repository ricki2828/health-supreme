import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/overnight_capture.dart';
import 'package:openstrap_edge/hs/overnight_nights.dart';

void main() {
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
