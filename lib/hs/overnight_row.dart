// Settings row: when to record overnight heart rate, and last night's coverage.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/day_label.dart';
import '../ui2/profile/profile.dart' show SetRow;
import '../ui2/theme.dart';
import 'overnight_nights.dart';
import 'overnight_policy.dart';
import 'overnight_service.dart';

const Map<OvernightMode, String> kOvernightModeNames = {
  OvernightMode.auto: 'Auto',
  OvernightMode.always: 'Always',
  OvernightMode.off: 'Off',
};

/// What the row says about the last night read from heart rate alone.
String overnightNote(HrOnlyNight? night) => night == null
    ? 'Auto starts when the band stops handing over its recordings'
    : 'Last night, $kHrOnlyLabel. Signal coverage '
          '${night.coveragePct.round()}%'
          '${night.sendable ? '' : ', too low to send'}';

class HsOvernightRowView extends StatelessWidget {
  const HsOvernightRowView({
    super.key,
    required this.mode,
    required this.night,
    required this.onTap,
  });
  final OvernightMode mode;
  final HrOnlyNight? night;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SetRow(
    LucideIcons.moon,
    C.blue,
    'Overnight live heart rate',
    sub: overnightNote(night),
    value: kOvernightModeNames[mode]!,
    chevron: false,
    onTap: onTap,
  );
}

/// Draws nothing off Android, where there is no capture.
class HsOvernightRow extends StatefulWidget {
  const HsOvernightRow({super.key});

  @override
  State<HsOvernightRow> createState() => _HsOvernightRowState();
}

class _HsOvernightRowState extends State<HsOvernightRow> {
  OvernightMode? _mode;
  HrOnlyNight? _night;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) _load();
  }

  Future<void> _load() async {
    try {
      final mode = await overnightMode();
      if (mounted) setState(() => _mode = mode);
      final night = await OvernightStore(
        await overnightDir(),
      ).night(todayLabel());
      if (mounted) setState(() => _night = night);
    } catch (_) {
      // The row is optional.
    }
  }

  Future<void> _cycle() async {
    final next =
        OvernightMode.values[(_mode!.index + 1) % OvernightMode.values.length];
    setState(() => _mode = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kOvernightModePref, next.name);
  }

  @override
  Widget build(BuildContext context) => _mode == null
      ? const SizedBox.shrink()
      : HsOvernightRowView(mode: _mode!, night: _night, onTap: _cycle);
}
