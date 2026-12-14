// How many days each read takes: the score sent to the server stays on 40,
// Today's tiles read the whole history. Synthetic data only.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/today_progress.dart';

class _Repo extends LocalRepository {
  _Repo(this.span);
  final int span;

  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async {
    final now = DateTime.now();
    return {
      'points': [
        for (var b = 0; b < span; b++)
          if (b % 11 != 5)
            {
              't':
                  DateTime(
                    now.year,
                    now.month,
                    now.day - b,
                    12,
                  ).millisecondsSinceEpoch ~/
                  1000,
              'v': 50.0 + b % 7,
            },
      ],
    };
  }

  @override
  Future<List<String>> availableDays() async => const [];
  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<Map<String, dynamic>> getJournalInsights({
    String range = '90d',
  }) async => const {};
  @override
  Future<Map<String, dynamic>> getDayHeart(String date) async => const {};
  @override
  Future<Map<String, dynamic>> getProfile() async => const {};
}

void main() {
  test('the score input is the newest 40 days; Today reads the lot', () async {
    final repo = _Repo(300);
    final score = await hsProgressSeriesOf(repo);
    for (final l in [
      score.recovery,
      score.strain,
      score.rhr,
      score.hrv,
      score.sleepMin,
    ]) {
      expect(l, hasLength(40));
    }
    final all = await hsProgressSeriesOf(repo, days: null);
    expect(all.recovery, hasLength(300));
    expect(all.hrv, hasLength(300));
    // The newest 40 of the full read are exactly what the score reads.
    expect(all.lastDays(40).recovery, score.recovery);
    expect(all.lastDays(40).sleepMin, score.sleepMin);
  });

  test('a short history still reads at least 40 days', () async {
    final all = await hsProgressSeriesOf(_Repo(12), days: null);
    expect(all.recovery, hasLength(40));
  });
}
