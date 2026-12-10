// Today's Health Age card. Sleep and recovery are the rings above and below it,
// so they are not repeated here.
library;

import 'package:flutter/material.dart';

import '../ui2/theme.dart';
import 'health_age_tile.dart';
import 'overlay_host.dart';

class HsTodayHero extends StatelessWidget {
  const HsTodayHero({super.key, this.host, this.healthAge = true});
  final HsOverlayHost? host;

  /// False on a past day: the Health Age held is the current one, not that day's.
  final bool healthAge;

  @override
  Widget build(BuildContext c) => ValueListenableBuilder(
        valueListenable: HsOverlayHost.instance,
        builder: (c, instance, _) {
          final h = host ?? instance;
          if (h == null || !healthAge) return const SizedBox.shrink();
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
