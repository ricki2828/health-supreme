// Every "refresh this widget" call must name a class Android can find. home_widget
// puts the application id before a short name; this app's classes live in another
// package, so a short name threw, the caller swallowed it, and the widget waited
// for its own timer.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/models/payloads.dart';
import 'package:openstrap_edge/widget/widget_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pkg = 'wtf.openstrap.openstrap_edge';
  const snapshot = ['OpenStrapWidgetProvider', 'SleepWidgetProvider', 'OvernightWidgetProvider'];
  const battery = 'OpenStrapBatteryWidgetProvider', deck = 'DeckWidgetProvider';

  final declared = RegExp(r'<receiver\s+android:name="\.(\w+)"')
      .allMatches(File('android/app/src/main/AndroidManifest.xml').readAsStringSync())
      .map((m) => '$pkg.${m[1]}')
      .toSet();
  late List<String> refreshed;

  setUp(() {
    refreshed = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async {
      if (call.method != 'updateWidget') return true;
      // As the plugin does it: the full name as given, else the application id in front.
      final args = call.arguments as Map;
      final name = args['qualifiedAndroidName'] ?? 'xyz.taiaroa.healthsupreme.${args['android'] ?? args['name']}';
      if (!declared.contains(name)) throw PlatformException(code: '-3', message: 'No Widget found with Name $name');
      refreshed.add('$name'.substring(pkg.length + 1));
      return true;
    });
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('home_widget'), null));

  test('new figures refresh the three snapshot widgets, and the same figures again do not', () async {
    final day = TodayData.fromJson(const {});
    await WidgetService.push(day);
    expect(refreshed, snapshot);
    await WidgetService.push(day);
    expect(refreshed, snapshot);
  });

  test('a battery reading refreshes the battery widget', () async {
    await WidgetService.pushBattery(80, false, 'Strap');
    expect(refreshed, [battery]);
  });

  test('a change of appearance and "Delete everything" reach all of them', () async {
    await WidgetService.setThemeDark(true);
    expect(refreshed, [...snapshot, battery]);
    refreshed.clear();
    await WidgetService.clear();
    expect(refreshed, [deck, ...snapshot, battery]);
  });
}
