// Today's Health Age card. Sleep and recovery are the rings above and below it,
// so they are not repeated here.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../ui2/theme.dart';
import 'health_age_tile.dart';
import 'overlay_host.dart';

class HsTodayHero extends StatefulWidget {
  const HsTodayHero({super.key, this.host, this.healthAge = true});
  final HsOverlayHost? host;

  /// False on a past day: the Health Age held is the current one, not that day's.
  final bool healthAge;

  @override
  State<HsTodayHero> createState() => _HsTodayHeroState();
}

/// Refreshes on resume itself: the Today section, which also does, is not
/// built on a day with no data yet. The host runs one resume at a time.
class _HsTodayHeroState extends State<HsTodayHero> with WidgetsBindingObserver {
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
    if (state != AppLifecycleState.resumed) return;
    final h = widget.host ?? HsOverlayHost.instance.value;
    unawaited(h?.resume() ?? Future.value());
  }

  @override
  Widget build(BuildContext c) => ValueListenableBuilder(
        valueListenable: HsOverlayHost.instance,
        builder: (c, instance, _) {
          final h = widget.host ?? instance;
          if (h == null || !widget.healthAge) return const SizedBox.shrink();
          return ListenableBuilder(
            listenable: Listenable.merge([h, h.controller]),
            builder: (c, _) => h.loaded && h.controller.visible
                ? Padding(
                    padding: const EdgeInsets.only(bottom: S.x3),
                    child: HsHealthAgeTile(controller: h.controller, sources: h.factorSources),
                  )
                : const SizedBox.shrink(),
          );
        },
      );
}
