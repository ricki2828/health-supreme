/// The shared Supreme design system, Health's accents. Only the screens that
/// have been restyled read these; fonts are not part of it.
library;

import 'package:flutter/material.dart';

abstract final class SupremeColors {
  static const Color ink900 = Color(0xFF111317);
  static const Color health = Color(0xFF7C5CE6);
  static const Color healthSoft = Color(0xFFEFEAFF);
  static const Color glintLime = Color(0xFFC6F442);
}

abstract final class SupremeShapes {
  static const double rLg = 28;
  static const double heroPad = 20;
}
