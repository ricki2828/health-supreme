// Health Age tile and daily check-in card on Today.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supreme_overlay/supreme_overlay.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui2/theme.dart';
import 'health_age_tile.dart';
import 'activity_screen.dart';
import 'collector.dart';
import 'overlay_host.dart';
import 'reset.dart';
import 'sleep_card.dart';

OverlayTheme hsOverlayTheme(BuildContext c) {
  final p = P.of(c);
  final base = OverlayTheme.fallback(Theme.of(c));
  const cyan = Color(0xFF19E6FF), vermillion = Color(0xFFFF4D3D), lilac = Color(0xFFDDD4F3);
  return base.copyWith(
    ink: p.ink,
    inkSecondary: p.ink2,
    inkMuted: p.ink3,
    surface: p.card,
    surfaceSunken: p.card2,
    hair: p.line,
    accent: lilac,
    onAccent: const Color(0xFF0B0D11),
    habitGood: cyan,
    habitMid: const Color(0xFFF5B041),
    habitBad: vermillion,
    number: base.number.copyWith(fontFamily: 'Saira Extra Condensed'),
  );
}

class HsTodaySection extends StatefulWidget {
  const HsTodaySection({super.key, this.host, this.open});
  final HsOverlayHost? host;

  /// Opens the Telegram link; replaced in tests.
  final Future<void> Function(Uri)? open;

  @override
  State<HsTodaySection> createState() => _HsTodaySectionState();
}

class _HsTodaySectionState extends State<HsTodaySection> with WidgetsBindingObserver {
  final _code = TextEditingController();
  HsOverlayHost? get _host => widget.host ?? HsOverlayHost.instance.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _code.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_host?.resume() ?? Future.value());
  }

  Future<void> _link(HsOverlayHost h) async {
    await h.startLink();
    final e = h.enrolment;
    if (e == null) return;
    await (widget.open ??
        (u) => launchUrl(u, mode: LaunchMode.externalApplication))(e.link);
  }

  Future<void> _confirmOff(BuildContext c, HsOverlayHost h) async {
    final yes = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: const Text('Switch off?'),
        scrollable: true,
        content: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Removes what only this app sent to your server. '
                  'Check-in answers and Health Age stay: Run Supreme shares them.'),
              SizedBox(height: 12),
              Text(kHsLinkKept),
            ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep on')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Switch off')),
        ],
      ),
    );
    if (yes == true) await h.switchOff();
  }

  @override
  Widget build(BuildContext c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ValueListenableBuilder(
            valueListenable: HsOverlayHost.instance,
            builder: (c, _, _) => _section(c),
          ),
          // Local only: shown whether or not anything is linked.
          const HsSleepSection(),
        ],
      );

  Widget _section(BuildContext c) {
    final h = _host;
    if (h == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([h, h.controller]),
      builder: (c, _) {
        if (!h.loaded) return const SizedBox.shrink();
        final t = hsOverlayTheme(c);
        return Theme(
          data: Theme.of(c).copyWith(extensions: [t]),
          child: Padding(
            padding: const EdgeInsets.only(top: S.x3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(foregroundColor: t.ink),
                  onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(
                      builder: (_) => const HsActivityScreen())),
                  child: const Text('Activity'),
                ),
                const SizedBox(height: S.x3),
                if (h.controller.visible) ...[
                  if (h.backfillNights > 0) ...[
                    _backfillCard(h, t),
                    const SizedBox(height: S.x3),
                  ],
                  HsHealthAgeTile(controller: h.controller, sources: h.factorSources),
                  const SizedBox(height: S.x3),
                  CheckinCard(controller: h.controller),
                  if (h.workouts case final w?)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Send workouts', style: t.label),
                      value: w.enabled,
                      activeThumbColor: t.accent,
                      onChanged: h.setSendWorkouts,
                    ),
                  if (h.problem != null)
                    Text(h.problem!, style: t.label.copyWith(color: t.habitBad)),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: const Color(0xFF9AA1AD)),
                    onPressed: h.busy ? null : () => _confirmOff(c, h),
                    child: const Text('Switch off'),
                  ),
                ] else
                  _linkCard(h, t),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Asked once per link. Nothing earlier is sent without "Send".
  Widget _backfillCard(HsOverlayHost h, OverlayTheme t) {
    final n = h.backfillNights;
    return Container(
      padding: const EdgeInsets.all(S.x4),
      decoration: BoxDecoration(color: t.surface, borderRadius: R.rLg),
      child: Column(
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
                style: FilledButton.styleFrom(
                    backgroundColor: t.accent, foregroundColor: t.onAccent),
                onPressed: h.busy ? null : () => h.answerBackfill(send: true),
                child: const Text('Send'),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: const Color(0xFF9AA1AD)),
                onPressed: h.busy ? null : () => h.answerBackfill(send: false),
                child: const Text('Not now'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _linkCard(HsOverlayHost h, OverlayTheme t) => Container(
        padding: const EdgeInsets.all(S.x4),
        decoration: BoxDecoration(color: t.surface, borderRadius: R.rLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Health Age and daily check-in', style: t.title),
            const SizedBox(height: S.x2),
            Text(
                'Links to your own server through Telegram. Once linked it gets '
                'your nights, workouts you record or accept, and activities you add.',
                style: t.label),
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
                style: FilledButton.styleFrom(
                    backgroundColor: t.accent, foregroundColor: t.onAccent),
                onPressed: h.busy ? null : () => h.confirm(_code.text),
                child: const Text('Confirm code'),
              ),
              TextButton(
                onPressed: h.busy ? null : () => _link(h),
                child: const Text('Start again'),
              ),
            ] else
              FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: t.accent, foregroundColor: t.onAccent),
                onPressed: h.busy ? null : (h.linked ? h.retryOn : () => _link(h)),
                child: Text(h.linked ? 'Turn on' : 'Link'),
              ),
          ],
        ),
      );
}
