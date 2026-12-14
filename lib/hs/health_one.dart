// Health on one page: the doors under the five trend rows. Lane C of the
// Health Supreme simplification. (Stub: filled in by the next commit.)
library;

import 'package:flutter/material.dart';

const Key kHsDoorLog = ValueKey('hs-door-log');
const Key kHsDoorLabs = ValueKey('hs-door-labs');
const Key kHsDoorMeasures = ValueKey('hs-door-measures');
const Key kHsDoorAdvanced = ValueKey('hs-door-advanced');
const Key kHsDoorReport = ValueKey('hs-door-report');

/// LOG and LOOK CLOSER: five doors in two cards.
class HsHealthDoors extends StatelessWidget {
  const HsHealthDoors({
    super.key,
    required this.measureCount,
    required this.logSub,
    required this.onLog,
    required this.onLabs,
    required this.onMeasures,
    required this.onAdvanced,
    required this.onReport,
  });

  /// How many measures the All measures list holds; null until it is read.
  final int? measureCount;
  final String logSub;
  final VoidCallback onLog, onLabs, onMeasures, onAdvanced, onReport;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
