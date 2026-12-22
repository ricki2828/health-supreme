import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/kit_icon.dart' show laneIcons;
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon;

/// `find.byIcon` whether [icon] is drawn as itself or as the Lanes drawing
/// that replaces it.
Finder findGlyph(IconData icon) => find.byWidgetPredicate(
  (w) => isGlyph(w, icon),
  description: 'icon $icon or its Lanes drawing',
);

bool isGlyph(Widget w, IconData icon) => switch (w) {
  Icon() => w.icon == icon,
  LaneIcon() => w.icon == laneIcons[icon],
  _ => false,
};

/// Any icon, of either kind.
Finder findAnyGlyph() =>
    find.byWidgetPredicate((w) => w is Icon || w is LaneIcon);

double? glyphSize(Widget w) => w is LaneIcon ? w.size : (w as Icon).size;
Color? glyphColor(Widget w) => w is LaneIcon ? w.color : (w as Icon).color;
