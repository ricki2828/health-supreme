import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/ble_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(BleEngine.resetBandClaimForTest);
  tearDown(BleEngine.resetBandClaimForTest);

  late BleEngine engine;
  late StreamController<List<int>> values;
  late List<bool> writes;

  setUp(() {
    engine = BleEngine(onRecord: (_, _) async {}, onState: (_) {}, log: (_) {});
    values = StreamController<List<int>>.broadcast();
    writes = [];
  });
  tearDown(() => values.close());

  void link({bool refuse = false}) {
    engine.debugInstallFakeLink(onWrite: (_) async => true, listening: true);
    engine.debugInstallStandardHr(
      values: values.stream,
      setNotify: (on) async {
        if (refuse) throw StateError('cccd');
        writes.add(on);
      },
    );
  }

  test('null with no session', () async {
    expect(await engine.subscribeStandardHr((_) {}), isNull);
  });

  test('delivers values; close disables and drops the listener', () async {
    link();
    final before = engine.debugSessionSubscriptions;
    final got = <List<int>>[];
    final sub = (await engine.subscribeStandardHr(got.add))!;
    values.add([0, 60]);
    await Future<void>.delayed(Duration.zero);
    expect(got.length, 1);
    expect(engine.debugSessionSubscriptions, before + 1);
    await sub.close();
    await sub.done;
    expect(writes, [true, false]);
    expect(engine.debugSessionSubscriptions, before);
    expect(values.hasListener, isFalse);
  });

  test('done completes on teardown; close afterwards writes nothing', () async {
    link();
    final sub = (await engine.subscribeStandardHr((_) {}))!;
    await engine.debugDropLink();
    await sub.done;
    await sub.close();
    expect(writes, [true]);
    expect(values.hasListener, isFalse);
  });

  test('a refused enable throws and leaves no listener', () async {
    link(refuse: true);
    await expectLater(engine.subscribeStandardHr((_) {}), throwsStateError);
    expect(values.hasListener, isFalse);
  });
}
