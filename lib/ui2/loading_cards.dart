// Grey card shapes shown in place of a spinner while a page loads (motion
// pass M5, 15-Dec-2026). Static shapes, no shimmer loop: the shapes fade in
// once (180 ms), and reduced motion shows them at once. They carry no data and
// no text, so there is nothing to praise or misread while the real cards load.

import 'package:flutter/widgets.dart';

import 'theme.dart';

class LoadingCards extends StatelessWidget {
  /// How many card-shaped blocks to draw.
  final int count;
  const LoadingCards({super.key, this.count = 3});

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final d = motion(c, Motion.base);
    // Scrollable (never by hand) so a short or keyboard-squeezed parent clips
    // the shapes instead of overflowing; in an unbounded parent it is its
    // content's height. No spoken label: the shapes are decoration.
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: d == Duration.zero ? 1 : 0, end: 1),
          duration: d,
          curve: Curves.easeOut,
          builder: (_, v, child) => Opacity(opacity: v, child: child),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < count; i++) ...[
                if (i > 0) const SizedBox(height: S.x3),
                Container(
                  key: ValueKey('loading-card-$i'),
                  height: i == 0 ? 120 : 88,
                  decoration: BoxDecoration(
                    color: p.card2,
                    borderRadius: R.rCard,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
