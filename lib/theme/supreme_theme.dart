/// The shared Supreme design system, Health's accents. Only the screens that
/// have been restyled read these; fonts are not part of it.
library;

import 'package:flutter/material.dart';

abstract final class SupremeColors {
  static const Color ink900 = Color(0xFF111317);
  static const Color health = Color(0xFF7C5CE6);
  static const Color healthSoft = Color(0xFFEFEAFF);
  static const Color glintLime = Color(0xFFC6F442);

  /// A figure that can still move, on the solid cards.
  static const Color glintAmber = Color(0xFFFFC94D);

  /// One colour per measure (white text clears 4.6:1 on each). Used by the
  /// trend page and list; the other screens keep their old colours until they
  /// are restyled.
  static const Color progress = Color(0xFF6D3FE0);
  static const Color recovery = Color(0xFF7C5CE6);
  static const Color sleep = Color(0xFF2E6BE6);
  static const Color hrv = Color(0xFF007E93);
  static const Color restingHr = Color(0xFFC2336E);
  /// Aligned with Gym Supreme's `success` token (#1A7842, >= 4.5:1 on warm
  /// card2 #ECEAE2 and 5.51:1 on white).
  static const Color activity = Color(0xFF1A7842);
  static const Color breathing = Color(0xFF4A4F5C);

  /// Gym Supreme's magenta, for the button that opens it (white text 5.4:1).
  static const Color gym = Color(0xFFC41E83);
}

abstract final class SupremeShapes {
  static const double rLg = 28;
  static const double heroPad = 20;
}
