// Today: check-in, sleep signal and the menu rows. The hero is today_hero.dart.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../ui2/profile/profile.dart' show SetRow, goto;
import '../ui2/grammar.dart' show Surface;
import '../ui2/theme.dart';
import 'activity_screen.dart';
import 'daybook_screen.dart';
import 'habit_score_card.dart';
import 'overlay_host.dart';
import 'sleep_card.dart';
import 'sleep_model.dart';

OverlayTheme hsOverlayTheme(BuildContext c) {
  final p = P.of(c);
  final base = OverlayTheme.fallback(Theme.of(c));
  const cyan = Color(0xFF12799F), vermillion = Color(0xFFC42B2B);
  return base.copyWith(
    ink: p.ink,
    inkSecondary: p.ink2,
    inkMuted: p.ink3,
    surface: p.card,
    surfaceSunken: p.card2,
    hair: p.line,
    accent: const Color(
      0xFF7A5FD6,
    ), // lilac is 1.4:1 on white: dots, bars, chips
    onAccent: const Color(0xFFFFFFFF),
    habitGood: cyan,
    habitMid: const Color(0xFFBE8500),
    habitBad: vermillion,
    number: base.number.copyWith(fontFamily: 'Barlow Condensed'),
  );
}

class HsTodaySection extends StatefulWidget {
  const HsTodaySection({
    super.key,
    this.host,
    this.checkinOnly = false,
    this.sleepWarning = true,
  });
  final HsOverlayHost? host;

  /// Today shows only the check-in question here (and a low sleep signal):
  /// Activity is a tab, Daybook opens from the hour-by-hour page and the sleep
  /// signal is on the Sleep tab.
  final bool checkinOnly;

  /// False on a past day: the signal is about last night.
  final bool sleepWarning;

  @override
  State<HsTodaySection> createState() => _HsTodaySectionState();
}

class _HsTodaySectionState extends State<HsTodaySection>
    with WidgetsBindingObserver {
  HsOverlayHost? get _host => widget.host ?? HsOverlayHost.instance.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_host?.resume() ?? Future.value());
    }
  }

  @override
  Widget build(BuildContext c) => ValueListenableBuilder(
    valueListenable: HsOverlayHost.instance,
    builder: (c, _, _) {
      final h = _host;
      if (widget.checkinOnly) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (h != null)
              Padding(
                padding: const EdgeInsets.only(bottom: S.x3),
                child: _checkin(h),
              ),
            // A low night's signal changes how far to trust today's numbers.
            if (widget.sleepWarning) const HsSleepWarning(),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (h != null) _checkin(h),
          // Local only: shown whether or not anything is linked.
          const HsSleepSection(),
          ValueListenableBuilder(
            valueListenable: HsSleepModel.instance,
            builder: (c, sleep, _) => h == null
                ? _menu(c, activity: false, daybook: sleep != null)
                : ListenableBuilder(
                    listenable: h,
                    builder: (c, _) =>
                        _menu(c, activity: h.loaded, daybook: sleep != null),
                  ),
          ),
        ],
      );
    },
  );

  Widget _checkin(HsOverlayHost h) => ListenableBuilder(
    listenable: Listenable.merge([h, h.controller]),
    builder: (c, _) {
      if (!h.loaded || !h.controller.visible) return const SizedBox.shrink();
      final hs = h.habitScore;
      if (hs != null) {
        return Padding(
          padding: const EdgeInsets.only(top: S.x3),
          child: HsHabitTodayBundle(
            snapshot: hs,
            saving: h.habitScoreSaving,
            note: h.habitNote,
            onTapPillar: (day, pillar, value) =>
                unawaited(h.logHabitV2(day, pillar, value)),
            onCleanDay: (day) => unawaited(h.logHabitCleanDay(day)),
            onResetDay: (day) => unawaited(h.resetHabitDay(day)),
          ),
        );
      }
      return Theme(
        data: Theme.of(c).copyWith(extensions: [hsOverlayTheme(c)]),
        child: Padding(
          padding: const EdgeInsets.only(top: S.x3),
          child: CheckinCard(controller: h.controller),
        ),
      );
    },
  );

  /// Places this tab leads to, as rows rather than buttons.
  Widget _menu(
    BuildContext c, {
    required bool activity,
    required bool daybook,
  }) {
    if (!activity && !daybook) return const SizedBox.shrink();
    final p = P.of(c);
    return Padding(
      padding: const EdgeInsets.only(top: S.x3),
      child: Surface(
        pad: const EdgeInsets.symmetric(horizontal: S.x4),
        child: Column(
          children: [
            if (activity)
              SetRow(
                LucideIcons.activity,
                C.green,
                'Activity',
                onTap: () => goto(c, const HsActivityScreen()),
              ),
            if (activity && daybook) Divider(color: p.line, height: 1),
            if (daybook)
              SetRow(
                LucideIcons.notebookPen,
                C.blue,
                'Daybook',
                onTap: () => goto(c, const HsDaybookScreen()),
              ),
          ],
        ),
      ),
    );
  }
}
