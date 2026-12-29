// Health on one page: the doors under the five trend rows. Lane C of the
// Health Supreme simplification. The rows themselves are HsTrendsList(rows:).
library;

import 'package:flutter/material.dart';

import '../ui2/theme.dart';
import 'simple_parts.dart';

const Key kHsDoorLog = ValueKey('hs-door-log');
const Key kHsDoorLabs = ValueKey('hs-door-labs');
const Key kHsDoorMeasures = ValueKey('hs-door-measures');
const Key kHsDoorAdvanced = ValueKey('hs-door-advanced');
const Key kHsDoorReport = ValueKey('hs-door-report');

/// LOG and LOOK CLOSER: the weigh-in card and five doors in two cards.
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
    this.weighIn,
  });

  /// The weigh-in card, first under Log. Left out when null.
  final Widget? weighIn;

  /// How many measures the All measures list holds; null until it is read.
  final int? measureCount;
  final String logSub;
  final VoidCallback onLog, onLabs, onMeasures, onAdvanced, onReport;

  @override
  Widget build(BuildContext context) {
    final n = measureCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const HsHeading('Log'),
        if (weighIn != null) ...[weighIn!, const SizedBox(height: S.x3)],
        HsDoorList(
          doors: [
            HsDoor(
              key: kHsDoorLog,
              title: 'Today’s log',
              sub: logSub,
              onTap: onLog,
            ),
            HsDoor(
              key: kHsDoorLabs,
              title: 'Lab results',
              sub: 'Add or read a blood test',
              onTap: onLabs,
            ),
          ],
        ),
        const HsHeading('Look closer'),
        HsDoorList(
          doors: [
            HsDoor(
              key: kHsDoorMeasures,
              title: n == null ? 'All measures' : 'All $n measures',
              sub: 'Stress, skin temperature, wear time, deep sleep and more',
              onTap: onMeasures,
            ),
            HsDoor(
              key: kHsDoorAdvanced,
              title: 'Advanced charts',
              sub: 'Beat-to-beat detail, sleep timing',
              onTap: onAdvanced,
            ),
            HsDoor(
              key: kHsDoorReport,
              title: 'Report for your doctor',
              sub: 'A summary you can share',
              onTap: onReport,
            ),
          ],
        ),
      ],
    );
  }
}
