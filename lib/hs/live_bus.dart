// STUB (red commit): replaced by the real implementation.
library;

import 'dart:async';

import 'package:flutter/services.dart';

const String kHsLiveBusChannelName = 'openstrap/live_hr';

bool hsLiveContact(int hr, bool? wristOn) => false;
int? hsLiveBattery(double? pct) => null;

class HsLiveBus {
  HsLiveBus({MethodChannel? channel, Duration verifyEvery = const Duration(seconds: 5)});
  static final HsLiveBus instance = HsLiveBus();
  void Function()? onChanged;
  bool get leaseActive => false;
  Future<void> attach() async {}
  void pushSample({required int hr, required bool? wristOn, double? batteryPct}) {}
  void noteLink(String strap) {}
  Future<void> release() async {}
  void dispose() {}
}
