// The 7D / 30D / 90D / 1Y / ALL buttons, shared by the trend page and the list.
// A closed range stays tappable (it says why) and announces its reason to a
// screen reader; its text is the app's muted caption ink, which is solved to
// 4.5:1 on this strip.
library;

import 'package:flutter/material.dart';

import '../ui2/theme.dart';
import 'trend_measure.dart';

class HsRangeSegments extends StatelessWidget {
  const HsRangeSegments({
    super.key,
    required this.ranges,
    required this.on,
    required this.span,
    required this.onOpen,
    required this.onLocked,
  });

  final List<HsRange> ranges;
  final int on, span;
  final ValueChanged<int> onOpen;
  final ValueChanged<String> onLocked;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Container(
      margin: const EdgeInsets.only(bottom: S.x3),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.card2,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (var i = 0; i < ranges.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == on,
                enabled: ranges[i].open,
                label: ranges[i].label,
                hint: ranges[i].open ? null : hsLockedText(ranges[i], span),
                excludeSemantics: true,
                onTap: () => _tap(i),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _tap(i),
                  child: Container(
                    alignment: Alignment.center,
                    constraints: const BoxConstraints(minHeight: S.tap),
                    decoration: i == on
                        ? BoxDecoration(
                            color: p.card,
                            borderRadius: BorderRadius.circular(999),
                          )
                        : null,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        ranges[i].label,
                        maxLines: 1,
                        style: F.cap.copyWith(
                          fontSize: 13,
                          fontWeight: ranges[i].open
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: ranges[i].open ? p.ink : p.ink3,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _tap(int i) {
    if (ranges[i].open) {
      onOpen(i);
    } else {
      onLocked(hsLockedText(ranges[i], span));
    }
  }
}
