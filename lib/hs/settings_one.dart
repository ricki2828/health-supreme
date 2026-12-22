// Settings as one short page (Health Supreme look): a black band card, then
// eight doors. Each door opens ONE page that holds the existing rows of its
// group, unchanged (the rows are MoreSettingsView's own). The upstream look is
// still MoreSettingsView.build; this file is used only when `simple` is on.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;
import '../ui2/kit_icon.dart';

import '../ble/ble_state.dart' show BandCondition;
import '../hs_flags.dart';
import '../l10n/app_localizations.dart';
import '../state/app_state.dart';
import '../telemetry/health_uploader.dart' show kHealthDataContributionEnabled;
import '../theme/supreme_theme.dart';
import '../ui2/guides/guide_catalogue.dart' show bandGenerationOf;
import '../ui2/guides/help_screen.dart' show HelpScreen;
import '../ui2/profile/connected_apps.dart' show ConnectedApps;
import '../ui2/profile/devices.dart' show MyDevices;
import '../ui2/profile/profile.dart';
import '../ui2/profile/settings.dart' show MoreSettings, MoreSettingsView;
import '../ui2/profile/wearable_numbers.dart' show wearableSettingsGroup;
import '../ui2/ui2.dart';
import 'caps_text.dart';
import 'overnight_row.dart' show HsOvernightRow;
import 'server_settings.dart' show HsServerGroup;
import 'simple_parts.dart';
import 'trend_chart.dart' show hsMonoLabel;

/// The group pages behind the top page.
enum HsSettingsPage { you, alerts, display, data, privacy, advanced, about }

const Map<HsSettingsPage, String> kHsSettingsPageTitles = {
  HsSettingsPage.you: 'You',
  HsSettingsPage.alerts: 'Alarm and alerts',
  HsSettingsPage.display: 'Display',
  HsSettingsPage.data: 'Your data',
  HsSettingsPage.privacy: 'Privacy',
  HsSettingsPage.advanced: 'Advanced',
  HsSettingsPage.about: 'About',
};

// ───────────────────────── the band card ─────────────────────────

enum HsBandKind { none, connected, connecting, notConnected, fault }

/// What the band card says, as values. Built from AppState by [hsBandInfoOf].
class HsBandInfo {
  const HsBandInfo({
    required this.kind,
    this.faultTitle,
    this.battery,
    this.charging,
    this.lastData,
    this.timeUnknown = false,
  });
  final HsBandKind kind;

  /// The engine's own name for a fault (Bluetooth off, re-pair needed ...).
  final String? faultTitle;
  final double? battery;
  final bool? charging;

  /// Where the band's data reaches. Not "last contact": a link that carries
  /// nothing is not a sync.
  final DateTime? lastData;
  final bool timeUnknown;

  @override
  bool operator ==(Object other) =>
      other is HsBandInfo &&
      other.kind == kind &&
      other.faultTitle == faultTitle &&
      other.battery == battery &&
      other.charging == charging &&
      other.lastData == lastData &&
      other.timeUnknown == timeUnknown;

  @override
  int get hashCode =>
      Object.hash(kind, faultTitle, battery, charging, lastData, timeUnknown);
}

/// The state in words.
String hsBandWord(HsBandInfo i) => switch (i.kind) {
  HsBandKind.none => 'No band',
  HsBandKind.connected => 'Connected',
  HsBandKind.connecting => 'Connecting',
  HsBandKind.notConnected => 'Not connected',
  HsBandKind.fault => i.faultTitle ?? 'Not connected',
};

/// "4 min ago", "3 h ago", "2 days ago".
String hsAgo(Duration d) {
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  final days = d.inDays;
  return '$days ${days == 1 ? 'day' : 'days'} ago';
}

/// The line under the word: battery, then how far the data reaches.
String hsBandLine(HsBandInfo i, DateTime now) {
  if (i.kind == HsBandKind.none) return 'Tap to connect one';
  final parts = <String>[];
  final b = i.battery;
  if (b != null) {
    final at = i.lastData;
    // A level from a band that has been away a day or more is not today's.
    final old =
        i.kind != HsBandKind.connected &&
        at != null &&
        now.difference(at).inHours >= 24;
    parts.add(
      old
          ? 'Battery was ${b.round()}%'
          : 'Battery ${b.round()}%${i.charging == true ? ', charging' : ''}',
    );
  }
  final at = i.lastData;
  if (at == null) {
    parts.add(i.timeUnknown ? 'Band clock not set' : 'No data yet');
  } else {
    final d = now.difference(at);
    parts.add(
      d.inHours >= 24
          ? 'Not synced for ${d.inDays} ${d.inDays == 1 ? 'day' : 'days'}'
          : 'Synced ${hsAgo(d.isNegative ? Duration.zero : d)}',
    );
  }
  return parts.join('. ');
}

typedef _BandKey = (
  bool,
  BandCondition?,
  String?,
  double?,
  bool?,
  DateTime?,
  bool,
);

/// Everything the card reads, as one comparable value, so `select` rebuilds the
/// card when one of these moves and not on the engine's ~1 Hz heartbeat.
HsBandInfo _infoOf(_BandKey k) {
  final (paired, cond, title, pct, charging, last, unknown) = k;
  if (!paired) return const HsBandInfo(kind: HsBandKind.none);
  final kind = switch (cond) {
    BandCondition.connected => HsBandKind.connected,
    BandCondition.connecting || BandCondition.scanning => HsBandKind.connecting,
    BandCondition.disconnected || null => HsBandKind.notConnected,
    _ => HsBandKind.fault,
  };
  return HsBandInfo(
    kind: kind,
    faultTitle: kind == HsBandKind.fault ? title : null,
    battery: pct,
    charging: charging,
    lastData: last,
    timeUnknown: unknown,
  );
}

_BandKey _bandKeyOf(AppState a) {
  final s = a.isPaired ? a.engine.bandStatus : null;
  return (
    a.isPaired,
    s?.condition,
    s?.title,
    a.device.batteryPct,
    a.device.charging,
    a.lastRecordAt,
    a.bandRecordTimeUnknown,
  );
}

HsBandInfo hsBandInfoOf(AppState a) => _infoOf(_bandKeyOf(a));

/// The black card. Reads live state with `select`; the "synced" age is redrawn
/// every 30 s by its own timer (off with [tick] false, for tests).
class HsBandCard extends StatefulWidget {
  const HsBandCard({
    super.key,
    this.info,
    this.onTap,
    this.now = DateTime.now,
    this.tick = true,
  });

  /// Null reads AppState (select). A value is drawn as given.
  final HsBandInfo? info;
  final VoidCallback? onTap;
  final DateTime Function() now;
  final bool tick;

  @override
  State<HsBandCard> createState() => _HsBandCardState();
}

class _HsBandCardState extends State<HsBandCard> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.tick) {
      _timer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final info =
        widget.info ?? _infoOf(c.select<AppState, _BandKey>(_bandKeyOf));
    final word = hsBandWord(info);
    final line = hsBandLine(info, widget.now());
    return HsHeroCard(
      color: SupremeColors.ink900,
      padding: const EdgeInsets.symmetric(horizontal: S.x4, vertical: S.x4),
      onTap: widget.onTap,
      semanticLabel: 'Your band, $word. $line',
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CapsText('Your band', style: hsMonoLabel(Colors.white)),
                const SizedBox(height: S.x2),
                CapsText(
                  word,
                  style: F.title.copyWith(
                    fontSize: 28,
                    height: 1.05,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: S.x1),
                Text(line, style: F.body.copyWith(color: Colors.white)),
              ],
            ),
          ),
          const SizedBox(width: S.x3),
          const LaneGlyph(LaneIcons.chevronRight, size: 26, color: Colors.white),
        ],
      ),
    );
  }
}

// ───────────────────────── the top page ─────────────────────────

/// What the top page's lines depend on, as one comparable value.
typedef HsTopFacts = ({
  bool hasBand,
  bool hrBroadcast,
  bool healthShare,
  bool updateChecks,
});

HsTopFacts _factsOf(AppState a) => (
  hasBand: a.isPaired,
  hrBroadcast: a.isPaired && (!a.isConnected || a.engine.isWhoopLink),
  healthShare: kHealthDataContributionEnabled || a.healthShareConsent,
  updateChecks: a.updateChecksAvailable,
);

/// Whether the Privacy page has a row to show. The door is drawn only then.
bool hsPrivacyHasRows(HsTopFacts f) =>
    kHsCloudFeatures || f.healthShare || f.updateChecks;

String hsPrivacySub(HsTopFacts f) {
  final parts = [
    if (kHsCloudFeatures) ...['Crash reports', 'food lookup'],
    if (f.healthShare) 'sharing',
    if (f.updateChecks) 'update checks',
  ];
  if (parts.isEmpty) return '';
  final s = parts.join(', ');
  return '${s[0].toUpperCase()}${s.substring(1)}';
}

String hsAdvancedSub(HsTopFacts f) => [
  if (f.hasBand) 'Double-tap',
  if (f.hasBand && f.hrBroadcast) 'HR broadcast',
  'shortcuts',
  'sleep staging',
].join(', ').replaceFirstMapped(RegExp('^.'), (m) => m[0]!.toUpperCase());

class HsSettingsTop extends StatelessWidget {
  const HsSettingsTop({
    super.key,
    this.version = '',
    this.band,
    this.facts,
    this.open = goto,
    this.tick = true,
    this.now = DateTime.now,
  });

  /// `0.13.0 (1357)`, or empty until package_info answers.
  final String version;

  /// Test seams: null reads AppState.
  final HsBandInfo? band;
  final HsTopFacts? facts;
  final Future<void> Function(BuildContext, Widget) open;
  final bool tick;
  final DateTime Function() now;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final f = facts ?? c.select<AppState, HsTopFacts>((a) => _factsOf(a));
    void to(HsSettingsPage page) => open(c, MoreSettings(page: page));
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: S.x4),
              child: NavBar('Settings'),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(S.x4, S.x2, S.x4, S.x10),
                children: [
                  HsBandCard(
                    info: band,
                    tick: tick,
                    now: now,
                    onTap: () => open(c, const MyDevices()),
                  ),
                  const SizedBox(height: S.x4),
                  HsDoorList(
                    doors: [
                      HsDoor(
                        key: const Key('hs-settings-you'),
                        title: 'You',
                        sub: 'Profile, cycle tracking',
                        onTap: () => to(HsSettingsPage.you),
                      ),
                      HsDoor(
                        key: const Key('hs-settings-alerts'),
                        title: 'Alarm and alerts',
                        sub: f.hasBand
                            ? 'Wake alarm, zone alert, notifications'
                            : 'Notifications',
                        onTap: () => to(HsSettingsPage.alerts),
                      ),
                      HsDoor(
                        key: const Key('hs-settings-display'),
                        title: 'Display',
                        sub: 'Units, time format, language, map',
                        onTap: () => to(HsSettingsPage.display),
                      ),
                      HsDoor(
                        key: const Key('hs-settings-data'),
                        title: 'Your data',
                        sub: 'Back up, export, import, steps, connected apps',
                        onTap: () => to(HsSettingsPage.data),
                      ),
                      if (hsPrivacyHasRows(f))
                        HsDoor(
                          key: const Key('hs-settings-privacy'),
                          title: 'Privacy',
                          sub: hsPrivacySub(f),
                          onTap: () => to(HsSettingsPage.privacy),
                        ),
                    ],
                  ),
                  const SizedBox(height: S.x4),
                  HsDoorList(
                    doors: [
                      HsDoor(
                        key: const Key('hs-settings-help'),
                        title: 'Help',
                        onTap: () => open(
                          c,
                          HelpScreen(
                            band: bandGenerationOf(c.read<AppState>().paired),
                          ),
                        ),
                      ),
                      HsDoor(
                        key: const Key('hs-settings-advanced'),
                        title: 'Advanced',
                        sub: hsAdvancedSub(f),
                        onTap: () => to(HsSettingsPage.advanced),
                      ),
                      HsDoor(
                        key: const Key('hs-settings-about'),
                        title: 'About',
                        // Under the title at large text, where it would push
                        // the word off the row.
                        sub: bigText(c) && version.isNotEmpty ? version : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (version.isNotEmpty && !bigText(c))
                              Text(
                                version,
                                style: F.body.copyWith(color: p.ink2),
                              ),
                            const SizedBox(width: S.x1),
                            LaneGlyph(LaneIcons.chevronRight, size: 22, color: p.ink),
                          ],
                        ),
                        onTap: () => to(HsSettingsPage.about),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── the group pages ─────────────────────────

/// MoreSettingsView, simplified: the top page or one group page.
Widget hsSettingsPageFor(BuildContext c, MoreSettingsView v) {
  final page = v.page;
  if (page == null) {
    return HsSettingsTop(version: v.version, open: v.open);
  }
  return _HsGroupPage(view: v, page: page);
}

Widget _card(BuildContext c, List<Widget> rows) {
  final p = P.of(c);
  return Surface(
    pad: const EdgeInsets.symmetric(horizontal: S.x4),
    child: Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i < rows.length - 1) Divider(color: p.line, height: 1),
        ],
      ],
    ),
  );
}

class _HsGroupPage extends StatelessWidget {
  const _HsGroupPage({required this.view, required this.page});
  final MoreSettingsView view;
  final HsSettingsPage page;

  @override
  Widget build(BuildContext c) {
    final v = view;
    final l = AppLocalizations.of(c);
    final main = <Widget>[];
    final extra = <Widget>[];
    switch (page) {
      case HsSettingsPage.you:
        main.addAll([
          SetRow(
            LucideIcons.userPen,
            C.purple,
            l?.profileEditProfile ?? 'Edit profile',
            sub: l?.profileEditProfileSub ?? 'Sex, age, height, weight',
            onTap: v.onEditProfile,
          ),
          v.cycleTrackingRow(c),
        ]);
      case HsSettingsPage.alerts:
        main.addAll([
          if (v.hasBand) ...[
            v.alarmRow(c),
            v.zoneAlertRow(c),
            if (v.zoneAlertEnabled) v.zoneTargetRow(c),
          ],
          v.notificationsRow(c),
        ]);
      case HsSettingsPage.display:
        main.addAll([
          v.unitsRow(c),
          if (!kHsDarkOnly) v.appearanceRow(c),
          v.clockFormatRow(c),
          languageRow(),
          if (v.appIcon != null) v.iconRow(c),
          v.workoutMapRow(c),
        ]);
      case HsSettingsPage.data:
        main.addAll([
          v.exportRow(c),
          v.healthStoreRow(c),
          v.stepsRow(c),
          if (v.hasBand) v.stepCalibrationRow(c),
          connectedAppsRow(() => v.open(c, const ConnectedApps())),
          const HsServerGroup(bare: true),
        ]);
        extra.add(const SizedBox(height: S.x6));
        extra.add(
          Surface(
            pad: const EdgeInsets.symmetric(horizontal: S.x4),
            child: v.resetRow(c),
          ),
        );
      case HsSettingsPage.privacy:
        main.addAll([
          if (kHsCloudFeatures) v.crashReportsRow(c),
          if (kHsCloudFeatures) v.barcodeLookupRow(c),
          if (v.showHealthShare) v.healthShareRow(c),
          if (v.showUpdateChecks) v.updateChecksRow(c),
        ]);
      case HsSettingsPage.advanced:
        main.addAll([
          if (v.hasBand) v.doubleTapRow(c),
          if (v.hasBand && v.showHrBroadcast) v.hrBroadcastRow(c),
          if (v.hasBand && Platform.isAndroid) const HsOvernightRow(),
          if (v.backgroundExempt != null) v.keepAliveRow(c),
          if (v.showOemAutostart) v.oemAutostartRow(c),
          v.sleepHmmRow(c),
          v.taskerRow(c),
        ]);
        if (v.devMode) {
          extra.add(const SizedBox(height: S.x5));
          extra.add(wearableSettingsGroup(c));
          extra.add(
            settingsGroup(c, l?.settingsGroupDeveloper ?? 'Developer', [
              v.galleryRow(c),
              v.kitRow(c),
              v.devModeRow(c),
            ]),
          );
        }
      case HsSettingsPage.about:
        main.addAll([
          if (v.version.isNotEmpty) v.versionRow(c),
          v.noticesRow(c),
        ]);
    }
    final p = P.of(c);
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: S.x4),
              child: NavBar(kHsSettingsPageTitles[page]!),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(S.x4, S.x2, S.x4, S.x10),
                children: [
                  PlainRows(
                    child: Column(
                      children: [if (main.isNotEmpty) _card(c, main), ...extra],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
