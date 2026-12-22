// Settings as one short page: band card states, the top page, and a table-driven
// check that every row of the old Settings is on exactly one new page and does
// what it did. Synthetic data only. `simple: true` forces the new look in a
// build where kHsDarkOnly is off (the upstream suite).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:openstrap_edge/sync/paired_device.dart' show PairedDevice;
import 'package:openstrap_edge/hs/settings_one.dart';
import 'package:openstrap_edge/hs/overlay_host.dart';
import 'package:openstrap_edge/hs_flags.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/guides/help_screen.dart' show HelpScreen;
import 'package:openstrap_edge/ui2/profile/connected_apps.dart';
import 'package:openstrap_edge/ui2/profile/devices.dart' show MyDevices;
import 'package:openstrap_edge/ui2/profile/gestures.dart';
import 'package:openstrap_edge/ui2/profile/health_store.dart';
import 'package:openstrap_edge/ui2/profile/profile.dart';
import 'package:openstrap_edge/ui2/profile/settings.dart';
import 'package:openstrap_edge/ui2/profile/step_calibration.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneKitGallery;

import 'hs_fakes.dart';

class _App extends AppState {
  _App() : super.forTesting();
  int resets = 0;
  void poke() => notifyListeners();
  @override
  Future<String?> resetAllData() async {
    resets++;
    return null;
  }

  @override
  Future<void> refreshAiReminders() async {}
}

/// Records what a row opened and which callback a tap reached.
class _Probe {
  final hits = <String, int>{};
  final opened = <Widget>[];
  VoidCallback cb(String n) =>
      () => hits[n] = (hits[n] ?? 0) + 1;
  Future<void> open(BuildContext c, Widget w) async => opened.add(w);

  MoreSettingsView view(HsSettingsPage? page, {bool hasBand = true}) =>
      MoreSettingsView(
        simple: true,
        page: page,
        open: open,
        version: '0.13.0 (1357)',
        hasBand: hasBand,
        zoneAlertEnabled: true,
        showHrBroadcast: true,
        backgroundExempt: false,
        showOemAutostart: true,
        devMode: true,
        showHealthShare: true,
        showUpdateChecks: true,
        healthStore: 'Health Connect',
        onEditProfile: cb('edit'),
        onAlarm: cb('alarm'),
        onNotifications: cb('notifications'),
        onData: cb('data'),
        onAutomation: cb('automation'),
        onGallery: cb('gallery'),
        onCycleUnits: cb('units'),
        onCycleClockFormat: cb('clock'),
        onToggleCycleTracking: cb('cycle'),
        onToggleWorkoutMap: cb('map'),
        onTogglePhoneSteps: cb('steps'),
        onToggleSleepHmm: cb('hmm'),
        onToggleTelemetry: cb('crash'),
        onToggleBarcodeLookup: cb('barcode'),
        onToggleHealthShare: cb('share'),
        onToggleUpdateChecks: cb('updates'),
        onToggleZoneAlert: cb('zone'),
        onCycleZoneAlertZone: cb('target'),
        onToggleHrBroadcast: cb('hr'),
        onToggleDev: cb('dev'),
        onRequestBackgroundExempt: cb('keepalive'),
        onOpenOemAutostart: cb('autostart'),
        onReset: cb('reset'),
      );
}

Widget _app(Widget home, {double scale = 1.0, _App? app}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<AppState>.value(value: app ?? _App()),
    ChangeNotifierProvider<UnitsController>.value(
      value: UnitsController.seed(UnitSystem.metric),
    ),
    ChangeNotifierProvider<ThemeController>.value(
      value: ThemeController.seed(AppThemeChoice.light, Brightness.light),
    ),
    ChangeNotifierProvider<ClockFormatController>.value(
      value: ClockFormatController.seed(ClockFormat.system),
    ),
    ChangeNotifierProvider<LocaleController>.value(
      value: LocaleController.seed(null),
    ),
  ],
  child: MaterialApp(
    theme: buildTheme(Brightness.light),
    builder: (c, child) => MediaQuery(
      data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: home,
  ),
);

String _caps(String s) => kHsDarkOnly ? s.toUpperCase() : s;

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(360 * 3, 2400 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

/// (page, row title, callback it must reach, or the page it must open)
typedef _Row = (HsSettingsPage, String, String?, Type?);

final List<_Row> _table = [
  (HsSettingsPage.you, 'Edit profile', 'edit', null),
  (HsSettingsPage.you, 'Cycle tracking', 'cycle', null),
  (HsSettingsPage.alerts, 'Alarm', 'alarm', null),
  (HsSettingsPage.alerts, 'HR zone alert', 'zone', null),
  (HsSettingsPage.alerts, 'Target zone', 'target', null),
  (HsSettingsPage.alerts, 'Manage notifications', 'notifications', null),
  (HsSettingsPage.display, 'Units', 'units', null),
  if (!kHsDarkOnly) (HsSettingsPage.display, 'Appearance', null, null),
  (HsSettingsPage.display, 'Time format', 'clock', null),
  (HsSettingsPage.display, 'Map on workouts', 'map', null),
  (HsSettingsPage.data, 'Export, backup, import', 'data', null),
  (HsSettingsPage.data, 'Health Connect', null, HealthStoreScreen),
  (HsSettingsPage.data, 'Steps', 'steps', null),
  (HsSettingsPage.data, 'Step calibration', null, StepCalibrationScreen),
  (HsSettingsPage.data, 'Connected apps', null, ConnectedApps),
  (HsSettingsPage.data, 'Reset all data', 'reset', null),
  if (kHsCloudFeatures)
    (HsSettingsPage.privacy, 'Crash reports', 'crash', null),
  if (kHsCloudFeatures)
    (HsSettingsPage.privacy, 'Look barcodes up online', 'barcode', null),
  (HsSettingsPage.privacy, 'Contribute my health data', 'share', null),
  (HsSettingsPage.privacy, 'Check for updates', 'updates', null),
  (HsSettingsPage.advanced, 'Double-tap', null, BandGestures),
  (HsSettingsPage.advanced, 'HR broadcast', 'hr', null),
  (
    HsSettingsPage.advanced,
    'Keep syncing in the background',
    'keepalive',
    null,
  ),
  (HsSettingsPage.advanced, 'Allow auto-start', 'autostart', null),
  (HsSettingsPage.advanced, 'Experimental sleep staging (HMM)', 'hmm', null),
  (HsSettingsPage.advanced, 'Tasker and Shortcuts', 'automation', null),
  (HsSettingsPage.advanced, 'Component gallery', 'gallery', null),
  (HsSettingsPage.advanced, 'Design kit preview', null, LaneKitGallery),
  (HsSettingsPage.advanced, 'Developer mode', 'dev', null),
  (HsSettingsPage.about, 'Version', null, null),
  (HsSettingsPage.about, 'Notices and licences', null, null),
];

void main() {
  group('band card words', () {
    final now = DateTime(2026, 12, 14, 12);
    String line(HsBandInfo i) => hsBandLine(i, now);

    test('connected with battery and a recent sync', () {
      final i = HsBandInfo(
        kind: HsBandKind.connected,
        battery: 64,
        charging: false,
        lastData: now.subtract(const Duration(minutes: 4)),
      );
      expect(hsBandWord(i), 'Connected');
      expect(line(i), 'Battery 64%. Synced 4 min ago');
    });

    test('charging, just now, hours, days', () {
      expect(
        line(
          HsBandInfo(
            kind: HsBandKind.connected,
            battery: 99.6,
            charging: true,
            lastData: now.subtract(const Duration(seconds: 20)),
          ),
        ),
        'Battery 100%, charging. Synced just now',
      );
      expect(
        line(
          HsBandInfo(
            kind: HsBandKind.connected,
            lastData: now.subtract(const Duration(hours: 5, minutes: 10)),
          ),
        ),
        'Synced 5 h ago',
      );
      expect(
        line(
          HsBandInfo(
            kind: HsBandKind.notConnected,
            battery: 40,
            lastData: now.subtract(const Duration(days: 3)),
          ),
        ),
        'Battery was 40%. Not synced for 3 days',
      );
      expect(
        line(
          HsBandInfo(
            kind: HsBandKind.notConnected,
            lastData: now.subtract(const Duration(hours: 25)),
          ),
        ),
        'Not synced for 1 day',
      );
    });

    test('no data yet, clock not set, no band, faults, connecting', () {
      expect(
        line(const HsBandInfo(kind: HsBandKind.connecting)),
        'No data yet',
      );
      expect(
        line(const HsBandInfo(kind: HsBandKind.connecting, timeUnknown: true)),
        'Band clock not set',
      );
      expect(
        hsBandWord(const HsBandInfo(kind: HsBandKind.connecting)),
        'Connecting',
      );
      expect(hsBandWord(const HsBandInfo(kind: HsBandKind.none)), 'No band');
      expect(
        line(const HsBandInfo(kind: HsBandKind.none)),
        'Tap to connect one',
      );
      expect(
        hsBandWord(
          const HsBandInfo(
            kind: HsBandKind.fault,
            faultTitle: 'Bluetooth is off',
          ),
        ),
        'Bluetooth is off',
      );
      expect(
        hsBandWord(const HsBandInfo(kind: HsBandKind.notConnected)),
        'Not connected',
      );
    });

    test(
      'a sync stamp ahead of the clock reads as just now, never negative',
      () {
        expect(
          line(
            HsBandInfo(
              kind: HsBandKind.connected,
              lastData: now.add(const Duration(minutes: 3)),
            ),
          ),
          'Synced just now',
        );
      },
    );
  });

  group('band card widget', () {
    testWidgets('draws the word and line, and a tap reaches the band page', (
      t,
    ) async {
      _phone(t);
      var taps = 0;
      final now = DateTime(2026, 12, 14, 12);
      await t.pumpWidget(
        _app(
          Scaffold(
            body: HsBandCard(
              tick: false,
              now: () => now,
              onTap: () => taps++,
              info: HsBandInfo(
                kind: HsBandKind.connected,
                battery: 64,
                charging: false,
                lastData: now.subtract(const Duration(minutes: 4)),
              ),
            ),
          ),
        ),
      );
      expect(find.text(_caps('Connected')), findsOneWidget);
      expect(find.text('Battery 64%. Synced 4 min ago'), findsOneWidget);
      await t.tap(find.text(_caps('Connected')));
      expect(taps, 1);
    });

    testWidgets('the age moves on by itself, without any state change', (
      t,
    ) async {
      _phone(t);
      var now = DateTime(2026, 12, 14, 12);
      final at = now.subtract(const Duration(minutes: 4));
      await t.pumpWidget(
        _app(
          Scaffold(
            body: HsBandCard(
              now: () => now,
              info: HsBandInfo(kind: HsBandKind.connected, lastData: at),
            ),
          ),
        ),
      );
      expect(find.text('Synced 4 min ago'), findsOneWidget);
      now = now.add(const Duration(minutes: 3));
      await t.pump(const Duration(seconds: 31));
      expect(find.text('Synced 7 min ago'), findsOneWidget);
      // Take the timer down with the widget.
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('reads the live link: no band, connected, then dropped', (
      t,
    ) async {
      _phone(t);
      final app = _App();
      await t.pumpWidget(
        _app(const Scaffold(body: HsBandCard(tick: false)), app: app),
      );
      expect(find.text(_caps('No band')), findsOneWidget);
      app.paired = PairedDevice('band', null);
      app.device.connection = 'connected';
      app.poke();
      await t.pump();
      expect(find.text(_caps('Connected')), findsOneWidget);
      app.device.connection = 'disconnected';
      app.poke();
      await t.pump();
      expect(find.text(_caps('Not connected')), findsOneWidget);
      expect(find.text(_caps('Connected')), findsNothing);
    });
  });

  group('top page', () {
    const noFacts = (
      hasBand: false,
      hrBroadcast: false,
      healthShare: false,
      updateChecks: false,
    );
    const bandFacts = (
      hasBand: true,
      hrBroadcast: true,
      healthShare: true,
      updateChecks: true,
    );

    testWidgets('eight doors and the band card; each opens its page', (
      t,
    ) async {
      _phone(t);
      final probe = _Probe();
      await t.pumpWidget(
        _app(
          HsSettingsTop(
            version: '0.13.0 (1357)',
            band: const HsBandInfo(kind: HsBandKind.none),
            facts: bandFacts,
            tick: false,
            open: probe.open,
          ),
        ),
      );
      const doors = {
        'hs-settings-you': HsSettingsPage.you,
        'hs-settings-alerts': HsSettingsPage.alerts,
        'hs-settings-display': HsSettingsPage.display,
        'hs-settings-data': HsSettingsPage.data,
        'hs-settings-privacy': HsSettingsPage.privacy,
        'hs-settings-advanced': HsSettingsPage.advanced,
        'hs-settings-about': HsSettingsPage.about,
      };
      for (final e in doors.entries) {
        await t.tap(find.byKey(Key(e.key)));
        final w = probe.opened.removeLast();
        expect(w, isA<MoreSettings>());
        expect((w as MoreSettings).page, e.value, reason: e.key);
      }
      await t.tap(find.byKey(const Key('hs-settings-help')));
      expect(probe.opened.removeLast(), isA<HelpScreen>());
      await t.tap(find.text(_caps('No band')));
      expect(probe.opened.removeLast(), isA<MyDevices>());
      expect(find.text('0.13.0 (1357)'), findsOneWidget);
    });

    testWidgets('at very large text the version goes under About', (t) async {
      _phone(t);
      await t.pumpWidget(
        _app(
          Builder(
            builder: (c) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: const HsSettingsTop(
                version: '0.13.0 (1357)',
                band: HsBandInfo(kind: HsBandKind.none),
                facts: noFacts,
                tick: false,
              ),
            ),
          ),
        ),
      );
      final version = find.text('0.13.0 (1357)');
      await t.scrollUntilVisible(
        version,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(t.takeException(), isNull);
      expect(
        t.getTopLeft(version).dy,
        greaterThanOrEqualTo(t.getBottomLeft(find.text('About')).dy),
      );
    });

    testWidgets('the sub-lines name only rows that are there', (t) async {
      _phone(t);
      await t.pumpWidget(
        _app(
          const HsSettingsTop(
            band: HsBandInfo(kind: HsBandKind.none),
            facts: noFacts,
            tick: false,
          ),
        ),
      );
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Wake alarm, zone alert, notifications'), findsNothing);
      expect(find.text('Shortcuts, sleep staging'), findsOneWidget);
      expect(
        find.text('Double-tap, HR broadcast, shortcuts, sleep staging'),
        findsNothing,
      );
      expect(find.textContaining('sharing'), findsNothing);
    });

    testWidgets('every word in a sub-line has its row on that page', (t) async {
      _phone(t);
      // sub-line word -> row title, per page
      const alerts = {
        'Wake alarm': 'Alarm',
        'zone alert': 'HR zone alert',
        'otifications': 'Manage notifications',
      };
      const advanced = {
        'Double-tap': 'Double-tap',
        'HR broadcast': 'HR broadcast',
        'hortcuts': 'Tasker and Shortcuts',
        'sleep staging': 'Experimental sleep staging (HMM)',
      };
      const privacy = {
        'Crash reports': 'Crash reports',
        'food lookup': 'Look barcodes up online',
        'sharing': 'Contribute my health data',
        'update checks': 'Check for updates',
      };
      for (final band in [false, true]) {
        for (final hr in [false, true]) {
          for (final share in [false, true]) {
            for (final upd in [false, true]) {
              final f = (
                hasBand: band,
                hrBroadcast: band && hr,
                healthShare: share,
                updateChecks: upd,
              );
              await t.pumpWidget(
                _app(
                  HsSettingsTop(
                    band: const HsBandInfo(kind: HsBandKind.none),
                    facts: f,
                    tick: false,
                  ),
                ),
              );
              String? subOf(String door) {
                final d = find.descendant(
                  of: find.byKey(Key(door)),
                  matching: find.byType(Text),
                );
                if (d.evaluate().length < 2) return null;
                return (d.evaluate().elementAt(1).widget as Text).data;
              }

              Future<Set<String>> titles(HsSettingsPage page) async {
                final probe = _Probe();
                await t.pumpWidget(
                  _app(
                    MoreSettingsView(
                      simple: true,
                      page: page,
                      hasBand: band,
                      showHrBroadcast: band && hr,
                      zoneAlertEnabled: true,
                      showHealthShare: share,
                      showUpdateChecks: upd,
                      open: probe.open,
                    ),
                  ),
                );
                await t.pump();
                return {
                  for (final w in t.widgetList<SetRow>(find.byType(SetRow)))
                    w.title,
                };
              }

              final subs =
                  <String, (String?, Map<String, String>, HsSettingsPage)>{
                    'hs-settings-alerts': (
                      subOf('hs-settings-alerts'),
                      alerts,
                      HsSettingsPage.alerts,
                    ),
                    'hs-settings-advanced': (
                      subOf('hs-settings-advanced'),
                      advanced,
                      HsSettingsPage.advanced,
                    ),
                    'hs-settings-privacy': (
                      subOf('hs-settings-privacy'),
                      privacy,
                      HsSettingsPage.privacy,
                    ),
                  };
              for (final e in subs.entries) {
                final (sub, words, page) = e.value;
                if (sub == null) {
                  continue;
                }
                final have = await titles(page);
                for (final w in words.entries) {
                  if (sub.contains(w.key)) {
                    expect(
                      have,
                      contains(w.value),
                      reason: '$sub on ${page.name} ($f)',
                    );
                  }
                }
                // Cloud-only words are not claimed in a build without them.
                if (!kHsCloudFeatures) {
                  expect(sub, isNot(contains('food lookup')));
                }
              }
              // Re-draw the top page for the next state.
            }
          }
        }
      }
    });

    testWidgets('Privacy is drawn only when a row would be on it', (t) async {
      _phone(t);
      await t.pumpWidget(
        _app(
          const HsSettingsTop(
            band: HsBandInfo(kind: HsBandKind.none),
            facts: noFacts,
            tick: false,
          ),
        ),
      );
      expect(
        find.byKey(const Key('hs-settings-privacy')),
        kHsCloudFeatures ? findsOneWidget : findsNothing,
      );
      expect(hsPrivacyHasRows(noFacts), kHsCloudFeatures);
      expect(hsPrivacyHasRows(bandFacts), isTrue);
      expect(hsPrivacySub(bandFacts), endsWith('sharing, update checks'));
    });
  });

  group('every old row is on exactly one new page and does what it did', () {
    for (final r in _table) {
      final (page, title, hit, type) = r;
      testWidgets('${page.name}: $title', (t) async {
        _phone(t);
        final probe = _Probe();
        await t.pumpWidget(_app(probe.view(page)));
        await t.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        // No second place.
        for (final other in HsSettingsPage.values.where((p) => p != page)) {
          final p2 = _Probe();
          await t.pumpWidget(_app(p2.view(other)));
          await t.pumpAndSettle();
          expect(
            find.text(title),
            findsNothing,
            reason: '$title also on ${other.name}',
          );
        }
        await t.pumpWidget(_app(probe.view(page)));
        await t.pumpAndSettle();
        if (hit == null && type == null) {
          return; // a value row; found is the check
        }
        await t.tap(find.text(title));
        await t.pump();
        if (hit != null) {
          expect(probe.hits[hit], 1);
          expect(probe.opened, isEmpty);
        } else {
          expect(probe.opened.single.runtimeType, type);
          expect(probe.hits, isEmpty);
        }
      });
    }

    testWidgets('Version: seven taps call the reveal each time', (t) async {
      _phone(t);
      final probe = _Probe();
      var taps = 0;
      await t.pumpWidget(
        _app(
          MoreSettingsView(
            simple: true,
            page: HsSettingsPage.about,
            version: '0.13.0 (1357)',
            onVersionTap: () => taps++,
            open: probe.open,
          ),
        ),
      );
      expect(find.text('0.13.0 (1357)'), findsOneWidget);
      for (var i = 0; i < 7; i++) {
        await t.tap(find.text('Version'));
      }
      expect(taps, 7);
    });

    testWidgets('Language is on Display and opens the picker', (t) async {
      _phone(t);
      await t.pumpWidget(_app(_Probe().view(HsSettingsPage.display)));
      await t.tap(find.text('Language'));
      await t.pumpAndSettle();
      expect(find.text('English'), findsOneWidget);
    });

    testWidgets('a band-only row is not on the page without a band', (t) async {
      _phone(t);
      for (final (page, title) in [
        (HsSettingsPage.alerts, 'Alarm'),
        (HsSettingsPage.alerts, 'HR zone alert'),
        (HsSettingsPage.advanced, 'Double-tap'),
        (HsSettingsPage.advanced, 'HR broadcast'),
        (HsSettingsPage.data, 'Step calibration'),
      ]) {
        await t.pumpWidget(_app(_Probe().view(page, hasBand: false)));
        await t.pumpAndSettle();
        expect(find.text(title), findsNothing, reason: title);
      }
      await t.pumpWidget(
        _app(_Probe().view(HsSettingsPage.alerts, hasBand: false)),
      );
      expect(find.text('Manage notifications'), findsOneWidget);
    });

    testWidgets('developer rows only in developer mode', (t) async {
      _phone(t);
      await t.pumpWidget(
        _app(
          const MoreSettingsView(simple: true, page: HsSettingsPage.advanced),
        ),
      );
      expect(find.text('Component gallery'), findsNothing);
      expect(find.text('Design kit preview'), findsNothing);
      expect(find.text('Developer mode'), findsNothing);
    });

    testWidgets('Cycle tracking says Today\'s log, not Health', (t) async {
      _phone(t);
      await t.pumpWidget(_app(_Probe().view(HsSettingsPage.you)));
      expect(find.textContaining('Cycle to Today'), findsOneWidget);
      expect(find.textContaining('Cycle to Health'), findsNothing);
    });

    testWidgets('Your data: server row, then Reset last and apart', (t) async {
      _phone(t);
      final host = hostFor(FakeServer(), MemoryTokens('tok'));
      await t.runAsync(host.load);
      HsOverlayHost.instance.value = host;
      addTearDown(() => HsOverlayHost.instance.value = null);
      await t.pumpWidget(_app(_Probe().view(HsSettingsPage.data)));
      await t.pumpAndSettle();
      expect(find.text('Health Age and check-in'), findsOneWidget);
      final reset = t.getTopLeft(find.text('Reset all data')).dy;
      for (final other in [
        'Connected apps',
        'Health Age and check-in',
        'Steps',
      ]) {
        expect(t.getTopLeft(find.text(other)).dy, lessThan(reset));
      }
      // A gap before it, as its own card.
      final server = t.getBottomLeft(find.text('Health Age and check-in')).dy;
      expect(reset - server, greaterThan(40));
    });
  });

  group('Reset all data', () {
    testWidgets('asks first; cancel does nothing; confirm resets', (t) async {
      _phone(t);
      final app = _App();
      await t.pumpWidget(
        _app(
          const MoreSettings(page: HsSettingsPage.data, simple: true),
          app: app,
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Reset all data'));
      await t.pumpAndSettle();
      expect(find.text('Delete everything?'), findsOneWidget);
      expect(app.resets, 0);
      await t.tap(find.text('Keep my data'));
      await t.pumpAndSettle();
      expect(app.resets, 0);
      expect(find.text('Delete everything?'), findsNothing);
      await t.tap(find.text('Reset all data'));
      await t.pumpAndSettle();
      await t.tap(find.text('Delete everything'));
      await t.pumpAndSettle();
      expect(app.resets, 1);
    });
  });

  group('wrapper', () {
    testWidgets('top page is MoreSettings, so guides still find it', (t) async {
      _phone(t);
      await t.pumpWidget(_app(const MoreSettings(simple: true)));
      await t.pump();
      expect(find.byType(HsSettingsTop), findsOneWidget);
      expect(find.byType(MoreSettings), findsOneWidget);
    });

    testWidgets('the upstream look is still drawn when simple is off', (
      t,
    ) async {
      _phone(t);
      await t.pumpWidget(_app(const MoreSettings(simple: false)));
      await t.pump();
      expect(find.byType(HsSettingsTop), findsNothing);
      expect(find.text('Notices and licences'), findsOneWidget);
    });

    testWidgets(
      'Profile (new look): Language, Help, Export, Connected apps are gone',
      (t) async {
        _phone(t);
        await t.pumpWidget(_app(const ProfileHomeView(simple: true)));
        for (final gone in [
          'Language',
          'Help',
          'Export and backup',
          'Connected apps',
          // A page in Settings has this name now.
          'Your data',
        ]) {
          expect(find.text(gone), findsNothing, reason: gone);
        }
        for (final kept in [
          'My devices',
          'Edit profile',
          'Storage',
          'Settings',
        ]) {
          expect(find.text(kept), findsOneWidget, reason: kept);
        }
      },
    );

    testWidgets('Profile (upstream look) keeps every row', (t) async {
      _phone(t);
      await t.pumpWidget(_app(const ProfileHomeView(simple: false)));
      for (final kept in [
        'My devices',
        'Edit profile',
        'Connected apps',
        'Help',
        'Language',
        'Storage',
        'Export and backup',
        'Settings',
      ]) {
        expect(find.text(kept), findsOneWidget, reason: kept);
      }
    });
  });
}
