// "Delete everything" run while a ring or band is still being paired: the
// pairing has to stop there, not go on to write into the fresh store.

// ignore_for_file: depend_on_referenced_packages
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/miband_link.dart';
import 'package:openstrap_edge/ble/oura_link.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

base class _AdapterOn extends FlutterBluePlusPlatform {
  @override
  Future<BmBluetoothAdapterState> getAdapterState(
    BmBluetoothAdapterStateRequest request,
  ) async => BmBluetoothAdapterState(adapterState: BmAdapterStateEnum.on);
}

/// A device whose connect outlasts a whole reset.
class _ResetDuringConnect implements BluetoothDevice {
  _ResetDuringConnect({this.alreadyResetting = false});

  /// The reset began before the pairing did and ends during the connect.
  final bool alreadyResetting;

  @override
  DeviceIdentifier get remoteId => const DeviceIdentifier('AA:BB:CC:DD:EE:FF');
  @override
  String get platformName => 'test';
  @override
  Future<void> connect({
    Duration timeout = const Duration(seconds: 35),
    int? mtu = 512,
    bool autoConnect = false,
  }) async {
    if (!alreadyResetting) ResetGate.enter();
    ResetGate.leave();
  }

  @override
  Future<List<BluetoothService>> discoverServices(
          {bool subscribeToServicesChanged = true, int timeout = 15}) async =>
      const [];
  @override
  Future<void> disconnect(
      {int timeout = 35, bool queue = true, int androidDelay = 2000}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    await LocalDb.close();
    LocalDb.dbName = 'pairing_reset_test.db';
    final dir = await databaseFactory.getDatabasesPath();
    await databaseFactory.deleteDatabase(p.join(dir, LocalDb.dbName));
    FlutterSecureStorage.setMockInitialValues({});
    FlutterBluePlusPlatform.instance = _AdapterOn();
  });
  tearDown(() async {
    ResetGate.resetForTest();
    await LocalDb.close();
  });

  test('Mi Band pairing stops when a reset ran during connect', () async {
    expect(await pairMiBand234(_ResetDuringConnect()), kPairingResetText);
  });

  test('Oura pairing stops when a reset ran during connect', () async {
    expect(await pairOuraRing(_ResetDuringConnect()), kPairingResetText);
  });

  test('Mi Band pairing begun during a reset does not go ahead', () async {
    ResetGate.enter();
    expect(await pairMiBand234(_ResetDuringConnect(alreadyResetting: true)),
        kPairingResetText);
  });

  test('Oura pairing begun during a reset does not go ahead', () async {
    ResetGate.enter();
    expect(await pairOuraRing(_ResetDuringConnect(alreadyResetting: true)),
        kPairingResetText);
  });
}
