// The numbers and words of the weekly recap (pure Dart). The week is the last
// 7 calendar days, today included. Every sentence is a computed claim; a
// missing number is a dash, never a zero.
library;

import 'progress_inputs.dart';
import 'timeline.dart';

typedef HsRecapRow = ({String day, String value});

class HsRecapChapter {
  const HsRecapChapter({
    required this.unit,
    required this.lead,
    required this.rest,
    this.value,
    this.rows = const [],
  });

  /// As shown; null is a dash.
  final String? value;
  final String unit, lead, rest;
  final List<HsRecapRow> rows;
}

class HsRecap {
  const HsRecap({
    required this.run,
    required this.gym,
    required this.sleep,
    required this.together,
  });
  final HsRecapChapter run, gym, sleep, together;
}

/// [sessions] is the merged activity timeline (no doubles); [imported] are the
/// health-store rows, the only place a run's distance is stored.
HsRecap hsRecapOf({
  required List<HsSession> sessions,
  required List<Map<String, dynamic>> imported,
  required HsProgressSeries series,
  required DateTime now,
}) {
  const none = HsRecapChapter(unit: '', lead: '', rest: '');
  return const HsRecap(run: none, gym: none, sleep: none, together: none);
}
