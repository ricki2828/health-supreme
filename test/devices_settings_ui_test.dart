// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart' show LinkDelegate;
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:openstrap_edge/ble/ble_engine.dart';
import 'package:openstrap_edge/hs_flags.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/sync/paired_device.dart';
import 'package:openstrap_edge/ui2/profile/connected_apps.dart';
import 'package:openstrap_edge/ui2/profile/devices.dart';
import 'package:openstrap_edge/ui2/profile/health_store.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

class _Launcher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  final urls = <String>[];
  final refused = <String>{};
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> canLaunch(String url) async => true;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    urls.add(url);
    return !refused.contains(url);
  }
}

/// Discovery fails at once; the link request stays open until [link] ends it.
class _Http extends HttpOverrides {
  final link = Completer<HttpClientRequest>();
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

class _Client implements HttpClient {
  _Client(this.http);
  final _Http http;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      url.host == 'discovery.meethue.com'
          ? Future.error(const SocketException('offline'))
          : http.link.future;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

_Launcher _fakeLauncher() {
  final before = UrlLauncherPlatform.instance;
  final fake = _Launcher();
  UrlLauncherPlatform.instance = fake;
  addTearDown(() => UrlLauncherPlatform.instance = before);
  return fake;
}

Widget _host(Widget home) =>
    MaterialApp(theme: buildTheme(Brightness.light), home: home);

/// Connected apps on a pushed route, with the Hue IP dialog open.
Future<_Http> _openHueIp(WidgetTester t) async {
  t.view.physicalSize = const Size(390 * 3, 2400 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final http = _Http();
  final before = HttpOverrides.current;
  HttpOverrides.global = http;
  addTearDown(() => HttpOverrides.global = before);

  await t.pumpWidget(_host(Builder(
      builder: (c) => Scaffold(
          body: TextButton(
              onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(
                  builder: (_) => const ConnectedApps())),
              child: const Text('go'))))));
  await t.tap(find.text('go'));
  await t.pumpAndSettle();
  await t.tap(find.text('Philips Hue'));
  await t.pumpAndSettle();
  return http;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    BleEngine.resetBandClaimForTest();
  });
  tearDown(BleEngine.resetBandClaimForTest);

  testWidgets('the band page shows the live band, not the open-time copy',
      (t) async {
    t.view.physicalSize = const Size(390 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    app.paired = PairedDevice('r1', 's1', generation: 'gen4');
    app.engine.state.strapName = 'Renamed strap';
    const stale = HealthSource(
      name: 'Old name',
      kind: 'band',
      tier: null,
      icon: Icons.watch,
      isBand: true,
    );
    await t.pumpWidget(_host(ChangeNotifierProvider<AppState>.value(
        value: app, child: const Scaffold(body: DeviceDetail(stale)))));
    await t.pump();
    expect(find.text('Renamed strap'), findsWidgets);
    expect(find.text('Old name'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Hue: the IP keyboard can type dots, and Back cannot close the '
      'link dialog', (t) async {
    final http = await _openHueIp(t);
    final type = t.widget<TextField>(find.byType(TextField)).keyboardType;

    await t.enterText(find.byType(TextField), '192.0.2.1');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('Press the button on your Hue bridge'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    final stillOpen =
        find.text('Press the button on your Hue bridge').evaluate().length;
    http.link.completeError(const SocketException('gone'));
    await t.pumpAndSettle();
    expect(find.text('Press the button on your Hue bridge'), findsNothing,
        reason: 'the link ending still closes its dialog');

    expect(stillOpen, 1, reason: 'Back closed the link dialog');
    expect(find.byType(ConnectedApps), findsOneWidget,
        reason: 'the link finishing must not pop the screen');
    expect(type, TextInputType.url);
  }, skip: !kHsCloudFeatures);

  testWidgets('Hue: a screen opened over the link dialog survives the link '
      'ending, and the dialog goes', (t) async {
    final http = await _openHueIp(t);
    await t.enterText(find.byType(TextField), '192.0.2.1');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    // What a notification tap does while the app waits for the bridge button.
    unawaited(t.state<NavigatorState>(find.byType(Navigator)).push(
        MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('from a tap')))));
    await t.pumpAndSettle();
    http.link.completeError(const SocketException('gone'));
    await t.pumpAndSettle();

    expect(find.text('from a tap'), findsOneWidget,
        reason: 'the link ending popped the screen on top');
    expect(
        find.text('Press the button on your Hue bridge', skipOffstage: false),
        findsNothing,
        reason: 'the dialog is left behind with no way to close it');
  }, skip: !kHsCloudFeatures);

  test('a refused Health app launch falls back to Settings', () async {
    final launcher = _fakeLauncher()..refused.add('x-apple-health://');
    await openHealthApp();
    expect(launcher.urls, ['x-apple-health://', 'app-settings:']);
  });
}
