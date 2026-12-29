// A row that scrolls, and admits it.
//
// `SubTabs` is a horizontal `ListView`-style row, and five entries do not fit
// a small phone. Measured, not guessed (see `test/ui2_scroll_hint_test.dart`,
// which holds the premise as assertions): at 360 pt only part of the last chip
// is on screen. When it was gone altogether the row read as if it simply ended
// — which is how two finished screens went undiscovered by the person who
// built them.
//
// Not scrolling would be better than any affordance, but the chips cannot
// shrink far enough: five still overflow 360 pt, and at 1.5x text every set is
// wider than any phone. The row has to scroll, so it has to say so.
//
// What it says: each edge with off-screen content dissolves symmetrically, and
// a chevron sits at the trailing edge, each scaled by how much is genuinely
// left to reach. Nothing is drawn at all when nothing is off-screen — no mask
// fade, no chevron — and each edge clears by the last pixel of the scroll. An
// edge treatment that is always on is decoration, and decoration that lies is
// worse than nothing.
//
// The chevron is not garnish on the fade. A fade only reads as "more" when
// there are glyphs under it to dissolve, and a row can clip with nothing but a
// chip's padding past the edge. The chevron is what carries it then.

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;
import 'kit_icon.dart';

import 'theme.dart';

/// The width of the dissolve, and the scroll distance the whole hint eases out
/// over. Doubling as both is deliberate: it means the hint is at full strength
/// exactly while there is more than one fade's worth left, and is proportional
/// — not binary — through the last stretch, so a row that overflows by a pixel
/// and a half claims a pixel and a half.
const double _tail = S.x10;

/// Wraps a horizontally scrolling child and marks each edge it continues past.
///
/// Marks nothing unless the child reports content off a leading or trailing
/// edge, and stops marking each edge once scrolled all the way to it. Purely
/// visual: the overlay never takes a touch, so the chip underneath stays
/// tappable to its last pixel.
class ScrollHint extends StatefulWidget {
  final Widget child;

  const ScrollHint({super.key, required this.child});

  @override
  State<ScrollHint> createState() => _ScrollHintState();
}

class _ScrollHintState extends State<ScrollHint> {
  double _before = 0;
  double _after = 0;

  // Both notifications are needed and neither substitutes for the other.
  // `ScrollNotification` covers the finger; `ScrollMetricsNotification` covers
  // everything else that changes the answer without anybody scrolling — first
  // layout, rotation, and the text-size slider, which is the one that turns a
  // row that fitted into a row that does not. It is dispatched off a
  // microtask, never inside layout, so calling setState from it is safe.
  void _sync(ScrollMetrics m) {
    if (m.axis != Axis.horizontal || !m.hasContentDimensions) return;
    final before = m.extentBefore;
    final after = m.extentAfter;
    final beforeChanged =
        (before - _before).abs() >= 0.5 || (before == 0) != (_before == 0);
    final afterChanged =
        (after - _after).abs() >= 0.5 || (after == 0) != (_after == 0);
    if (!beforeChanged && !afterChanged) return;
    setState(() {
      _before = before;
      _after = after;
    });
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final dir = Directionality.of(c);
    final dur = motion(c, Motion.fast);
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        _sync(n.metrics);
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          _sync(n.metrics);
          return false;
        },
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: (_before / _tail).clamp(0.0, 1.0)),
          duration: dur,
          child: widget.child,
          builder: (c, tBefore, child) => TweenAnimationBuilder<double>(
            tween: Tween<double>(end: (_after / _tail).clamp(0.0, 1.0)),
            duration: dur,
            child: child,
            builder: (c, tAfter, child) {
              // The mask stays MOUNTED at rest, drawing a fully opaque gradient
              // over the row, rather than being lifted off when there is nothing
              // to say. Returning the bare child at t == 0 was the first version
              // and it is a trap: it moves the scrollable to a different slot in
              // the tree, so Flutter remounts it, the fresh ScrollPosition
              // starts at offset 0, and the row you had just scrolled to the end
              // of springs back to the start — which reports content off the
              // edge again, which brings the mask back, which remounts it again.
              // The hint has to be able to vanish without the row moving under
              // it, so what varies is the gradient, never the shape of the tree.
              // Covered by 'keeps its place when the hint goes away'.
              final opaque = p.ink.withValues(alpha: 1);
              return Stack(
                fit: StackFit.passthrough,
                children: [
                  ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (r) {
                      final startStop = r.width <= 0
                          ? 0.0
                          : (_tail * tBefore / r.width).clamp(0.0, 0.5);
                      final endStop = r.width <= 0
                          ? 1.0
                          : (1 - _tail * tAfter / r.width).clamp(0.5, 1.0);
                      return LinearGradient(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        // Only the alpha of these colours is read — `dstIn`
                        // multiplies the child by the mask's alpha and ignores
                        // its hue. An opaque ink is used rather than a raw
                        // white because the vocabulary has no raw colours in it.
                        colors: [
                          tBefore > 0 ? const Color(0x00000000) : opaque,
                          opaque,
                          opaque,
                          tAfter > 0 ? const Color(0x00000000) : opaque,
                        ],
                        stops: [0, startStop, endStop, 1],
                      ).createShader(r, textDirection: dir);
                    },
                    child: child,
                  ),
                  // The chevron IS lifted off, because it is a leaf: nothing
                  // below it holds state worth keeping, so there is no reason to
                  // pay for a widget that paints nothing.
                  if (tAfter > 0)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Opacity(
                            opacity: tAfter,
                            child: LaneGlyph(
                                dir == TextDirection.rtl
                                    ? LaneIcons.chevronLeft
                                    : LaneIcons.chevronRight,
                                size: S.x4,
                                color: p.ink3),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
