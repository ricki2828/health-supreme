// The real radio: the standard Heart Rate service on the paired band. It only
// enables notifications; nothing else is ever written to the band.
library;

import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:openstrap_protocol/openstrap_protocol.dart';

import '../ble/adapters/_registry.dart';
import '../sync/paired_device.dart';
import 'overnight_capture.dart';
import 'overnight_nights.dart';

Future<HrFeed?> openBandHeartRate(void Function(HrSample) onSample) async {
  final paired = await PairedDevice.load();
  if (paired == null) return null;
  final device = BluetoothDevice.fromId(paired.remoteId);
  // The sync engine may already hold the link; it is shared, so it is never
  // disconnected from here.
  if (!device.isConnected) {
    await device.connect(timeout: const Duration(seconds: 12));
  }
  final services = await device.discoverServices();
  final hr = Guid(kHeartRateMeasurementUuid);
  final found = [
    for (final s in services)
      for (final c in s.characteristics)
        if (c.characteristicUuid == hr) c,
  ];
  if (found.isEmpty) return null;
  final done = Completer<void>();
  void end() {
    if (!done.isCompleted) done.complete();
  }

  final values = found.first.onValueReceived.listen((value) {
    final s = parseHeartRateMeasurement(value);
    if (s == null || s.contact == false) return;
    onSample(
      HrSample(DateTime.now().millisecondsSinceEpoch ~/ 1000, s.hr, s.rrMs),
    );
  });
  final link = device.connectionState.listen((state) {
    if (state == BluetoothConnectionState.disconnected) end();
  });
  Future<void> close() async {
    await values.cancel();
    await link.cancel();
    end();
  }

  try {
    await found.first.setNotifyValue(true);
  } catch (_) {
    await close();
    return null;
  }
  return HrFeed(done: done.future, close: close);
}
