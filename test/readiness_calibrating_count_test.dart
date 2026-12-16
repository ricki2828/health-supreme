// Home's "X of 14" counted the BEST input while the composite needs two, so it
// read 13 of 14 and then "Not scored" the next night.

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart';
import 'package:openstrap_edge/compute/onehz_pipeline.dart';
import 'package:openstrap_edge/models/metric.dart';

List<double> _nights(int n, double from) => [
  for (var i = 0; i < n; i++) from + i % 7,
];

({int have, int need})? _ring(int rhrNights, int respNights) {
  final composite = readinessComposite([
    rhrInput(55, _nights(rhrNights, 52)),
    respInput(15, _nights(respNights, 13)),
  ]);
  return baselineCountsFromNote(
    calibratingReadiness(composite, [rhrNights, respNights]).note,
  );
}

void main() {
  test('one input at 14, the other at 9: 9 of 14', () {
    expect(_ring(14, 9), (have: 9, need: 14));
  });

  test('both short: the second best counts, not the best', () {
    expect(_ring(13, 9), (have: 9, need: 14));
  });

  test('the count only climbs as the nights come in', () {
    expect(
      [for (var n = 9; n < 14; n++) _ring(n + 4, n)?.have],
      [9, 10, 11, 12, 13],
    );
  });

  test('two full inputs score, and there is no count', () {
    expect(_ring(14, 14), isNull);
  });

  test('a note that is not about nights is left alone', () {
    final none = readinessComposite([rhrInput(null, const [])]);
    expect(calibratingReadiness(none, [0, 0]).note, none.note);
  });
}
