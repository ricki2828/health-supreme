// The five measures really are nightly series through MetricData.load: this
// feeds load() a repository that answers per chart key, and checks each
// measure asks for the key the pipeline stores its nights under and gets its
// nights back dated. It does not run the pipeline.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/trend_measure.dart';
import 'package:openstrap_edge/ui2/screens/metric_detail.dart' show MetricData;

import 'trend_fixtures.dart';

class _Repo extends LocalRepository {
  final asked = <String>[];

  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async {
    asked.add(metric);
    final d = fixtureData(
      const {
        'hrv': 'hrv',
        'resting_hr': 'resting_hr',
        'recovery': 'readiness',
        'resp_rate': 'resp_rate',
        'sleep': 'sleep',
      }[metric]!,
      40,
    );
    return {
      'points': [
        for (final p in d.series) {'t': p.t, 'v': p.v},
      ],
    };
  }

  @override
  Future<List<String>> availableDays() async => [
    for (var i = 0; i < 40; i++) 'd$i',
  ];

  @override
  Future<Map<String, dynamic>> getDayHeart(String date) async => {};

  @override
  Future<Map<String, dynamic>> getInsights() async => {};

  @override
  Future<Map<String, dynamic>> getJournalInsights({
    String range = '90d',
  }) async => {};
}

void main() {
  test(
    'each of the five loads a nightly series, dated, from its chart key',
    () async {
      await atFixtureDay(() async {
        final repo = _Repo();
        for (final key in kHsTrendKeys) {
          final d = await MetricData.load(repo, key);
          expect(d.series.length, greaterThan(30), reason: key);
          expect(hsSpanOf(d.series), 40, reason: '$key spans 40 calendar days');
        }
        expect(repo.asked, [
          'hrv',
          'resting_hr',
          'sleep',
          'recovery',
          'resp_rate',
        ]);
      });
    },
  );
}
