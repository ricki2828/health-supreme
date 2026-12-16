// The write deadline has to go INTO flutter_blue_plus: an outer
// `Future.timeout` reports failure while the write stays queued and can still
// land later (see GattBandLink.write).
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/ble_engine.dart';

class _Cmd implements BluetoothCharacteristic {
  int? timeoutSeconds;

  @override
  Future<void> write(List<int> value,
      {bool withoutResponse = false,
      bool allowLongWrite = false,
      int timeout = 15}) async {
    timeoutSeconds = timeout;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the engine hands its write deadline to the characteristic', () async {
    final engine = BleEngine(
      onRecord: (_, _) async {},
      onState: (_) {},
      log: (_) {},
    );
    final cmd = _Cmd();
    engine.debugInstallFakeLink(
      onWrite: (_) async => true,
      cmdTo: cmd,
      armDrains: false,
    );
    expect(await engine.buzzDelivered(), isTrue);
    expect(cmd.timeoutSeconds, 8);
  });
}
