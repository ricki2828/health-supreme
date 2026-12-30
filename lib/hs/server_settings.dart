// Everything about the owner's server: link, backfill, workouts, switch off.
// Lives under Settings so Today carries no prompts.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supreme_overlay/supreme_overlay.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui2/profile/profile.dart' show SetRow, goto, settingsGroup;
import '../ui2/grammar.dart' show dialogTitle;
import '../ui2/theme.dart';
import 'caps_text.dart';
import 'collector.dart';
import 'overlay_host.dart';
import 'reset.dart';
import 'today_section.dart' show hsOverlayTheme;

/// The Settings entry. Draws nothing until the overlay has started.
class HsServerGroup extends StatelessWidget {
  const HsServerGroup({super.key, this.host, this.bare = false});
  final HsOverlayHost? host;

  /// Only the row, for a page that draws its own card (Settings > Your data).
  final bool bare;

  @override
  Widget build(BuildContext c) => ValueListenableBuilder(
        valueListenable: HsOverlayHost.instance,
        builder: (c, instance, _) {
          final h = host ?? instance;
          if (h == null) return const SizedBox.shrink();
          return ListenableBuilder(
            listenable: Listenable.merge([h, h.controller]),
            builder: (c, _) => !h.loaded
                ? const SizedBox.shrink()
                : bare
                    ? _row(c, h)
                    : settingsGroup(c, 'Your server', [_row(c, h)]),
          );
        },
      );
}

Widget _row(BuildContext c, HsOverlayHost h) => SetRow(
    LucideIcons.cloud, C.indigo, 'Health Age and check-in',
    value: !h.linked
        ? 'Not linked'
        : h.backfillNights > 0
            ? 'Nights to send'
            : h.controller.visible
                ? 'Linked'
                : 'Off',
    onTap: () => goto(c, HsServerScreen(host: h)));

class HsServerScreen extends StatefulWidget {
  const HsServerScreen({super.key, required this.host, this.open});
  final HsOverlayHost host;

  /// Opens the Telegram link; replaced in tests.
  final Future<void> Function(Uri)? open;

  @override
  State<HsServerScreen> createState() => _HsServerScreenState();
}

class _HsServerScreenState extends State<HsServerScreen> with WidgetsBindingObserver {
  final _code = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(widget.host.refreshVitalsHistory());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _code.dispose();
    super.dispose();
  }

  // Today's own observer is not mounted on a day with no strap data.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(widget.host.resume());
  }

  Future<void> _link(HsOverlayHost h) async {
    await h.startLink();
    final e = h.enrolment;
    if (e == null) return;
    await (widget.open ?? (u) => launchUrl(u, mode: LaunchMode.externalApplication))(e.link);
  }

  Future<void> _confirmOff(BuildContext c, HsOverlayHost h) async {
    final yes = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: dialogTitle(d, Text('Switch off?')),
        scrollable: true,
        content: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('This app stops sending and unlinks. Your health data stays '
                  'private on your server.'),
              SizedBox(height: 12),
              Text('To switch the check-in off in every app, use Run Supreme '
                  '(Settings, Companion).'),
            ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep on')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Switch off')),
        ],
      ),
    );
    if (yes == true) await h.switchOff();
  }

  Future<void> _confirmDelete(BuildContext c, HsOverlayHost h) async {
    final yes = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: dialogTitle(d, Text('Delete from server?')),
        scrollable: true,
        content: const Text('This deletes for good from your server what only this app sent: '
            'nights, steps, activities, fixed days, Progress scores and desk deck '
            'figures. It also unlinks this app. This phone keeps its own data.\n\n'
            'Check-in answers, Health Age and imported WHOOP history stay: delete '
            'those in Run Supreme (Settings, Companion).'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep my data')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: hsOverlayTheme(d).habitBad),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete for good'),
          ),
        ],
      ),
    );
    if (yes == true) await h.deleteFromServer();
  }

  @override
  Widget build(BuildContext c) {
    final h = widget.host;
    return Scaffold(
      appBar: AppBar(title: const CapsText('Your server')),
      body: ListenableBuilder(
        listenable: Listenable.merge([h, h.controller]),
        builder: (c, _) {
          final t = hsOverlayTheme(c);
          final on = h.controller.visible;
          return ListView(
            padding: const EdgeInsets.all(S.x4),
            children: [
              if (on && h.backfillNights > 0) ...[_backfillCard(h, t), const SizedBox(height: S.x3)],
              if (!on) ...[
                _linkCard(h, t),
                // Linked but nothing to show (unreachable, or off on the
                // server): unlinking must still be on offer.
                if (h.linked) ...[const SizedBox(height: S.x3), _switchOff(c, h, t)],
              ] else ...[
                if (h.workouts case final w?) ...[
                  _card(
                    t,
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Send workouts', style: t.label.copyWith(color: t.ink)),
                      value: w.enabled,
                      activeThumbColor: t.accent,
                      onChanged: h.busy ? null : h.setSendWorkouts,
                    ),
                  ),
                  const SizedBox(height: S.x3),
                ],
                _card(
                  t,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Send to my desk deck',
                          style: t.label.copyWith(color: t.ink),
                        ),
                        subtitle: Text(
                          h.vitalsHistoryActive
                              ? 'One figure per day: recovery, strain and its target, weight and body fat. '
                                  'Up to 6 months back. '
                                  'Turning this off removes them from your server.'
                              : 'One figure per day: recovery, strain and its target, weight and body fat. '
                                  'Up to 6 months back (Health Connect weight and body fat from the last 30 days). '
                                  'Turning this off removes them from your server.',
                          style: t.label,
                        ),
                        value: h.vitals.enabled,
                        activeThumbColor: t.accent,
                        onChanged: h.busy || h.askingVitalsPermission
                            ? null
                            : h.setSendVitals,
                      ),
                      if (h.canAllowVitalsHistory) ...[
                        const SizedBox(height: S.x2),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: t.accent,
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.padded,
                          ),
                          onPressed: h.busy || h.askingVitalsPermission
                              ? null
                              : h.allowVitalsHistory,
                          child: const Text('Allow older weight and body fat'),
                        ),
                      ],
                    ],
                  ),
                ),
                if (h.problem != null) Text(h.problem!, style: t.label.copyWith(color: t.habitBad)),
                const SizedBox(height: S.x3),
                _switchOff(c, h, t),
                if (h.heldDays > 0) ...[
                  const SizedBox(height: S.x5),
                  Text(
                    '${h.heldDays} of the last $kHsMaxBackfillDays days '
                    '${h.heldDays == 1 ? 'is' : 'are'} not sent now: imported, or '
                    'scored before the app kept imports apart from your band. '
                    'Nights it can score again may be sent later.',
                    style: t.label,
                  ),
                ],
                const SizedBox(height: S.x5),
                Text(
                  'If any of a day\'s steps were counted live by your band, that day\'s steps stay on this phone.',
                  style: t.label,
                ),
              ],
              const SizedBox(height: S.x5),
              Text('Gym workouts arrive through Health Connect, when the Health Connect switch in Gym Supreme is on.',
                  style: t.label),
              const SizedBox(height: S.x2),
              Text('Gym and watch workouts appear once workout import is allowed (Workouts screen, refresh).',
                  style: t.label),
              if (!h.linked) ...[
                const SizedBox(height: S.x2),
                Text('Link your server to add or confirm sessions.', style: t.label),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _switchOff(BuildContext c, HsOverlayHost h, OverlayTheme t) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: t.surfaceSunken, foregroundColor: t.ink, minimumSize: const Size.fromHeight(48)),
            onPressed: h.busy ? null : () => _confirmOff(c, h),
            child: const CapsText('Switch off'),
          ),
          const SizedBox(height: S.x2),
          Text('Stops sending. Your data stays on your server.', style: t.label),
          const SizedBox(height: S.x5),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: t.surfaceSunken, foregroundColor: t.habitBad, minimumSize: const Size.fromHeight(48)),
            onPressed: h.busy ? null : () => _confirmDelete(c, h),
            child: const CapsText('Delete from server'),
          ),
          const SizedBox(height: S.x2),
          Text('Deletes what only this app sent. Asks first.', style: t.label),
        ],
      );

  Widget _card(OverlayTheme t, Widget child) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(S.x4),
        decoration: BoxDecoration(color: t.surface, borderRadius: R.rLg, boxShadow: P.of(context).cardEdge),
        child: Material(type: MaterialType.transparency, child: child),
      );

  /// Asked once per link. Nothing earlier is sent without "Send".
  Widget _backfillCard(HsOverlayHost h, OverlayTheme t) {
    final n = h.backfillNights;
    return _card(
      t,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Send your last ${n == 1 ? 'night' : '$n nights'} '
            '(max $kHsMaxBackfillDays) to your server?',
            style: t.title,
          ),
          const SizedBox(height: S.x3),
          Wrap(
            spacing: S.x3,
            children: [
              FilledButton(
                autofocus: true,
                style: FilledButton.styleFrom(backgroundColor: t.accent, foregroundColor: t.onAccent),
                onPressed: h.busy ? null : () => h.answerBackfill(send: true),
                child: const CapsText('Send'),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: t.inkSecondary),
                onPressed: h.busy ? null : () => h.answerBackfill(send: false),
                child: const Text('Not now'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _linkCard(HsOverlayHost h, OverlayTheme t) => _card(
        t,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Health Age and daily check-in', style: t.title),
            const SizedBox(height: S.x2),
            Text(
                'Links to your own server through Telegram. Once linked it gets '
                'your nights, workouts you record or accept, and activities you add.',
                style: t.label),
            if (!h.linked && h.serverKept && h.problem == null) ...[
              const SizedBox(height: S.x2),
              Text(kHsServerKept, style: t.label),
            ],
            if (h.problem != null) ...[
              const SizedBox(height: S.x2),
              Text(h.problem!, style: t.label.copyWith(color: t.habitBad)),
            ],
            const SizedBox(height: S.x3),
            if (h.enrolment != null) ...[
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Code from Telegram'),
              ),
              const SizedBox(height: S.x2),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: t.accent, foregroundColor: t.onAccent),
                onPressed: h.busy ? null : () => h.confirm(_code.text),
                child: const CapsText('Confirm code'),
              ),
              TextButton(
                onPressed: h.busy ? null : () => _link(h),
                child: const Text('Start again'),
              ),
            ] else
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: t.accent, foregroundColor: t.onAccent),
                onPressed: h.busy ? null : (h.linked ? h.retryOn : () => _link(h)),
                child: CapsText(h.linked ? 'Turn on' : 'Link'),
              ),
          ],
        ),
      );
}
