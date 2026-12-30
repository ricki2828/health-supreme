// Run's live heart rate over the sibling provider (live_hr_v1). Synthetic values only.
//
// CI runs these Dart tests but does NOT run the Kotlin unit tests, so the contract is
// also asserted here: the fixture's constants against the Kotlin source, the provider's
// caller gate against the Kotlin source, and the Dart owner (the part that turns the
// strap's HR stream on and OFF) end to end against a fake native side.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/ble_state.dart';
import 'package:openstrap_edge/hs/live_bus.dart';
import 'package:openstrap_edge/state/live_stream_controller.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';

const _kt = 'android/app/src/main/kotlin/wtf/openstrap/openstrap_edge';

Future<void> eventually(bool Function() ok, {int ms = 2000}) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('condition not reached in ${ms}ms');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixture = jsonDecode(File('test/fixtures/live_hr_v1.json').readAsStringSync()) as Map;
  final constants = (fixture['constants'] as Map).cast<String, Object?>();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel(kHsLiveBusChannelName);

  group('the contract against the Kotlin source (Kotlin tests are not run by CI)', () {
    final bus = File('$_kt/LiveHrBus.kt').readAsStringSync();
    final provider = File('$_kt/SiblingProvider.kt').readAsStringSync();

    int kconst(String name) {
      final m = RegExp('const val $name\\s*=\\s*(\\d+)').firstMatch(bus);
      if (m == null) fail('LiveHrBus.kt has no const $name');
      return int.parse(m.group(1)!);
    }

    test('ttl, hr bounds and the lease id shape are the fixture\'s', () {
      expect(kconst('TTL_S'), constants['ttl_s']);
      expect(kconst('HR_MIN'), constants['hr_min']);
      expect(kconst('HR_MAX'), constants['hr_max']);
      expect(kconst('LEASE_ID_MIN'), 8);
      expect(kconst('LEASE_ID_MAX'), 64);
      expect(constants['lease_id_pattern'], r'^[A-Za-z0-9_-]{8,64}$');
      expect(bus, contains("setOf(\"run\")"), reason: 'only Run may hold a live-HR lease');
      expect(bus, isNot(contains('"gym"')));
    });

    test('the provider routes exactly the fixture\'s methods', () {
      for (final m in ((fixture['provider'] as Map)['methods'] as List)) {
        expect(provider, contains('"$m"'));
      }
      expect(constants['ttl_s'], 15);
    });

    test('the live methods pass the caller gate BEFORE any extra is read, and fail closed', () {
      final start = provider.indexOf('private fun liveHr(');
      expect(start, greaterThan(0));
      final body = provider.substring(start, provider.indexOf('\n    }\n', start));
      final gate = body.indexOf('verifiedApps(');
      final deny = body.indexOf('reject("caller")', gate);
      final read = body.indexOf('extras != null');
      expect(gate, greaterThanOrEqualTo(0));
      expect(deny, greaterThan(gate));
      expect(read, greaterThan(deny), reason: 'extras must be touched only after the caller is refused or accepted');
      expect(body.indexOf('"run" !in'), inExclusiveRange(gate, read), reason: 'a gym-only caller never reaches the bus');
      expect(body, isNot(contains('keySet')), reason: 'only lease_id, app and want are ever read');
    });

    test('the provider still has no new exported component and unknown methods return null', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      // Counts at the time this slice was written; a new exported component changes one.
      for (final e in {'provider': 1, 'service': 3, 'receiver': 7, 'activity': 2}.entries) {
        expect(RegExp('<${e.key}\\b').allMatches(manifest).length, e.value, reason: '<${e.key}> count');
      }
      // The seventh receiver, the fitness widget, is closed to other apps: as many are open as before it.
      expect(RegExp('android:exported="true"').allMatches(manifest).length, 11);
      expect(manifest, matches(RegExp(r'android:name="\.DeckWidgetProvider"\s+android:exported="false"')));
      expect(provider, contains('if (method != METHOD) return null'));
    });
  });

  group('contact and battery as HS reports them', () {
    test('contact needs a believable hr and a wrist that is not known off', () {
      expect(hsLiveContact(142, true), isTrue);
      expect(hsLiveContact(142, null), isTrue);
      expect(hsLiveContact(142, false), isFalse);
      expect(hsLiveContact(30, true), isTrue);
      expect(hsLiveContact(230, true), isTrue);
      expect(hsLiveContact(29, true), isFalse);
      expect(hsLiveContact(231, true), isFalse);
      expect(hsLiveContact(0, true), isFalse);
    });
    test('battery is a whole 0..100 or absent', () {
      expect(hsLiveBattery(63.4), 63);
      expect(hsLiveBattery(63.6), 64);
      expect(hsLiveBattery(0), 0);
      expect(hsLiveBattery(100), 100);
      expect(hsLiveBattery(100.4), 100);
      expect(hsLiveBattery(101), isNull);
      expect(hsLiveBattery(-1), isNull);
      expect(hsLiveBattery(null), isNull);
      expect(hsLiveBattery(double.nan), isNull);
      expect(hsLiveBattery(double.infinity), isNull);
    });
  });

  group('the Dart owner (what turns the strap HR stream on and off)', () {
    late List<MethodCall> calls;
    late bool nativeActive; // what the fake native side says
    late bool throwOnLease;
    late bool sampleReply;
    Completer<bool>? leaseGate; // when set, 'lease' answers only when it completes
    var leaseAsked = 0;
    Completer<bool>? sampleGate;
    var sampleAsked = 0;
    late int changes;
    late HsLiveBus bus;

    Future<void> nativeSays(bool active) async {
      nativeActive = active;
      await messenger.handlePlatformMessage(
        kHsLiveBusChannelName,
        const StandardMethodCodec().encodeMethodCall(MethodCall('leaseChanged', active)),
        (_) {},
      );
    }

    setUp(() async {
      calls = [];
      nativeActive = false;
      throwOnLease = false;
      sampleReply = true;
      leaseGate = null;
      leaseAsked = 0;
      sampleGate = null;
      sampleAsked = 0;
      changes = 0;
      ResetGate.resetForTest();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'lease':
            if (throwOnLease) throw PlatformException(code: 'x');
            final g = leaseGate;
            if (g != null) {
              leaseAsked++;
              return g.future;
            }
            return nativeActive;
          case 'sample':
            final sg = sampleGate;
            if (sg != null) {
              sampleAsked++;
              return sg.future;
            }
            return sampleReply;
          default:
            return null;
        }
      });
      bus = HsLiveBus(verifyEvery: const Duration(milliseconds: 20))..onChanged = () => changes++;
      await bus.attach();
    });
    tearDown(() {
      bus.dispose();
      messenger.setMockMethodCallHandler(channel, null);
      ResetGate.resetForTest();
    });

    List<MethodCall> of(String m) => calls.where((c) => c.method == m).toList();

    test('off by default, and a missing native side leaves it off', () async {
      expect(bus.leaseActive, isFalse);
      messenger.setMockMethodCallHandler(channel, null);
      await bus.attach(); // MissingPluginException
      expect(bus.leaseActive, isFalse);
    });

    test('attach asks native, so a lease taken while no Dart ran is found', () async {
      nativeActive = true;
      await bus.attach();
      expect(bus.leaseActive, isTrue);
      expect(changes, 1);
    });

    test('a lease that ended before attach does not turn anything on', () async {
      await bus.attach();
      expect(bus.leaseActive, isFalse);
      expect(changes, 0);
    });

    test('native notifies start and end; the owner follows both and nudges once each', () async {
      await bus.attach();
      await nativeSays(true);
      expect(bus.leaseActive, isTrue);
      expect(changes, 1);
      await nativeSays(true); // a repeat is not a change
      expect(changes, 1);
      await nativeSays(false);
      expect(bus.leaseActive, isFalse);
      expect(changes, 2);
    });

    test('a MISSED end notification is healed by the verify tick: never stuck on', () async {
      await bus.attach();
      await nativeSays(true);
      nativeActive = false; // the end notify never arrives
      await eventually(() => !bus.leaseActive);
      expect(changes, 2);
      final n = of('lease').length;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(of('lease').length, n, reason: 'no verify polling while off');
    });

    test('a MISSED start notification is healed by attach, and a verify that cannot reach native turns it off', () async {
      await bus.attach();
      await nativeSays(true);
      throwOnLease = true;
      await eventually(() => !bus.leaseActive);
    });

    test('samples go to native only while a lease is active, with the contract fields', () async {
      bus.pushSample(hr: 120, wristOn: true, batteryPct: 63.2);
      expect(of('sample'), isEmpty);
      await nativeSays(true);
      bus.pushSample(hr: 142, wristOn: true, batteryPct: 63.2);
      bus.pushSample(hr: 71, wristOn: false, batteryPct: null);
      bus.pushSample(hr: 0, wristOn: true);
      await eventually(() => of('sample').length >= 2);
      expect(of('sample')[0].arguments, {'hr': 142, 'contact': true, 'battery': 63});
      expect(of('sample')[1].arguments, {'hr': 71, 'contact': false, 'battery': null});
      expect(of('sample').length, 2, reason: 'hr 0 is not a sample');
    });

    test('native saying the lease is gone in a sample reply turns the owner off', () async {
      await nativeSays(true);
      sampleReply = false;
      bus.pushSample(hr: 120, wristOn: true);
      await eventually(() => !bus.leaseActive);
    });

    test('the link is sent every time it changes, with no lease at all', () async {
      calls.clear();
      bus.noteLink('searching');
      bus.noteLink('connected');
      bus.noteLink('nonsense');
      await eventually(() => of('link').length >= 2);
      expect(of('link').map((c) => c.arguments['strap']).toList(), ['searching', 'connected']);
    });

    test('a lease start, and a notify while already active, both say where the link is', () async {
      bus.noteLink('connected');
      await nativeSays(true);
      await eventually(() => of('link').where((c) => c.arguments['strap'] == 'connected').length >= 2);
      calls.clear();
      await nativeSays(true); // native replaced its lease; Dart never saw an off
      await eventually(() => of('link').isNotEmpty);
      expect(of('link').last.arguments, {'strap': 'connected'});
    });

    test('attach sends the remembered link before anything else is needed', () async {
      bus.noteLink('connected');
      calls.clear();
      await bus.attach();
      expect(of('link').single.arguments, {'strap': 'connected'});
    });

    test('a sample reply that says no lease, answered after a newer notify, is out of date', () async {
      await nativeSays(true);
      sampleGate = Completer<bool>();
      bus.pushSample(hr: 120, wristOn: true);
      await eventually(() => sampleAsked > 0);
      await nativeSays(true); // a newer word from native
      sampleGate!.complete(false);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(bus.leaseActive, isTrue);
    });

    test('a verify answered AFTER a release is out of date and does not turn it back on', () async {
      await nativeSays(true);
      leaseGate = Completer<bool>();
      await eventually(() => leaseAsked > 0);
      await bus.release();
      leaseGate!.complete(true); // the reply to the question asked before the release
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(bus.leaseActive, isFalse);
      expect(changes, 2);
    });

    test('a verify answered AFTER a native notify does not override the notify', () async {
      await nativeSays(true);
      leaseGate = Completer<bool>();
      await eventually(() => leaseAsked > 0);
      await nativeSays(false);
      leaseGate!.complete(true);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(bus.leaseActive, isFalse);
    });

    test('AppState.forTesting keeps its no-plugin contract: it never wires the live bus', () {
      final src = File('lib/state/app_state.dart').readAsStringSync();
      final i = src.indexOf('AppState.forTesting(');
      final body = src.substring(i, src.indexOf('/// A Siri/Shortcuts App Intent', i));
      expect(body, isNot(contains('_wireLiveBus')));
      expect(body, isNot(contains('HsLiveBus')));
    });

    test('the link defaults to off until the engine says otherwise', () async {
      calls.clear();
      await nativeSays(true);
      await eventually(() => of('link').isNotEmpty);
      expect(of('link').first.arguments, {'strap': 'off'});
    });

    test('release (teardown, reset, wipe) ends the lease natively and here, and nudges', () async {
      await nativeSays(true);
      await bus.release();
      expect(of('release'), hasLength(1));
      expect(bus.leaseActive, isFalse);
      expect(changes, 2);
      await bus.release();
      expect(changes, 2, reason: 'releasing twice is not another change');
    });

    test('a reset in flight masks the owner and the samples, and the lease is gone after it', () async {
      await nativeSays(true);
      ResetGate.enter();
      try {
        expect(bus.leaseActive, isFalse);
        bus.pushSample(hr: 120, wristOn: true);
        expect(of('sample'), isEmpty);
        await bus.release();
      } finally {
        ResetGate.leave();
      }
      expect(bus.leaseActive, isFalse, reason: 'released natively; it does not come back by itself');
    });

    test('dispose stops the verify timer and the channel handler', () async {
      await nativeSays(true);
      bus.dispose();
      final n = of('lease').length;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(of('lease').length, n);
      expect(bus.leaseActive, isFalse, reason: 'a disposed bus owns nothing');
    });

    test('the controller owner follows the bus and the stream is released when the lease ends', () async {
      var reconciles = 0;
      final c = LiveStreamController(
        background: () => false,
        activeWorkoutType: () => null,
        breathing: () => false,
        reconcileLiveStreams: () async => reconciles++,
        siblingRun: () => bus.leaseActive,
      );
      bus.onChanged = c.nudge;
      expect(c.owners.siblingRun, isFalse);
      await nativeSays(true);
      expect(c.owners.siblingRun, isTrue);
      expect(reconciles, 1);
      await nativeSays(false);
      expect(c.owners.siblingRun, isFalse);
      expect(reconciles, 2);
      expect(desiredLiveStreams(c.owners, gen5: true, standardHrFallback: false), LiveStreamIntent.off);
    });
  });

  group('desiredLiveStreams with siblingRun', () {
    LiveStreamIntent d(LiveStreamOwners o, {bool gen5 = true, bool fallback = false}) =>
        desiredLiveStreams(o, gen5: gen5, standardHrFallback: fallback);

    test('alone it wants HR and never IMU', () {
      expect(d(const LiveStreamOwners(siblingRun: true)), const LiveStreamIntent(hr: true, imu: false));
      expect(d(const LiveStreamOwners(siblingRun: true, foreground: true)), const LiveStreamIntent(hr: true, imu: false));
    });
    test('off when false (and everything else is as before)', () {
      expect(d(const LiveStreamOwners()), LiveStreamIntent.off);
      expect(d(const LiveStreamOwners(siblingRun: false, foreground: true)), LiveStreamIntent.off);
    });
    test('it does not touch the IMU decision of the other owners', () {
      const gait = LiveStreamOwners(activeWorkout: true, foregroundGaitWorkout: true, foreground: true);
      const gaitRun = LiveStreamOwners(activeWorkout: true, foregroundGaitWorkout: true, foreground: true, siblingRun: true);
      expect(d(gaitRun), d(gait));
      expect(d(gaitRun, fallback: true), d(gait, fallback: true));
      const move = LiveStreamOwners(movementSampling: true);
      expect(d(const LiveStreamOwners(movementSampling: true, siblingRun: true)), const LiveStreamIntent(hr: true, imu: true));
      expect(d(move), const LiveStreamIntent(hr: false, imu: true));
    });
    test('gen4 legacy and fallback unchanged', () {
      expect(d(const LiveStreamOwners(foreground: true), gen5: false), const LiveStreamIntent(hr: true, imu: true));
      expect(d(const LiveStreamOwners(siblingRun: true), gen5: false), const LiveStreamIntent(hr: true, imu: false));
      expect(d(const LiveStreamOwners(siblingRun: true), fallback: true), const LiveStreamIntent(hr: true, imu: false));
    });
    test('toString names it', () {
      expect(const LiveStreamOwners(siblingRun: true).toString(), contains('siblingRun: true'));
    });
  });

  group('the engine and reset are wired to the bus (source level; the engine tests run elsewhere)', () {
    final engine = File('lib/ble/ble_engine.dart').readAsStringSync();
    test('one hook in the realtime_hr handler, only for the engine that has owners', () {
      final i = engine.indexOf('state.liveHr = hr;');
      expect(i, greaterThan(0));
      final near = engine.substring(i, i + 700);
      expect(near, contains('HsLiveBus.instance.pushSample'));
      expect(near, contains('liveOwners != null'));
    });
    test('an intentional disconnect and a reset release the lease', () {
      final d = engine.indexOf('Future<void> disconnect()');
      expect(engine.substring(d, d + 1800), contains('HsLiveBus.instance.release()'));
      expect(File('lib/hs/reset.dart').readAsStringSync(), contains('HsLiveBus.instance.release()'));
    });
  });
}
