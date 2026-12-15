// Today's progress read does not use another vendor's imported nights: the
// slots, and the usual bands, are the band's own (WHOOP import PR 2). Made-up
// nights: imported ones sit near 80, the band's near 50.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/hs/today_progress.dart';

int _stamp(int behind) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day - behind, 12).millisecondsSinceEpoch ~/
      1000;
}

class _Repo extends LocalRepository {
  _Repo({required this.imported});
  final bool imported;

  // Nights 0..39 back are the band's, 40..79 back are imported.
  @override
  Future<Map<String, dynamic>> getChart(
    String metric, {
    int? from,
    int? to,
    Set<String> signals = const {},
  }) async => {
    'points': [
      for (var b = 0; b < 80; b++)
        {'t': _stamp(b), 'v': (b < 40 ? 50.0 : 80.0) + b % 5},
    ],
    'imported_days': [
      if (imported)
        for (var b = 40; b < 80; b++) _stamp(b),
    ],
  };

  @override
  Future<List<String>> availableDays() async => const [];
  @override
  Future<Map<String, dynamic>> getInsights() async => const {};
  @override
  Future<Map<String, dynamic>> getJournalInsights({
    String range = '90d',
  }) async => const {};
  @override
  Future<Map<String, dynamic>> getDayHeart(String date) async => {
    // The pipeline's own baselines (centre 50: the band's nights, never the
    // imported ones near 80); the band is read from here, not from the chart.
    'baselines': {
      'resting_hr': {'baseline': 50.0, 'spread': 3.0, 'n_valid': 30},
      'hrv': {'baseline': 50.0, 'spread': 3.0, 'n_valid': 30},
    },
  };
  @override
  Future<Map<String, dynamic>> getProfile() async => const {};
}

void main() {
  test(
    'imported nights are not slots and the bands are the band\'s own',
    () async {
      final s = await hsProgressSeriesOf(_Repo(imported: true), days: null);
      expect(s.strain.length, 80);
      for (var i = 0; i < 40; i++) {
        expect(s.strain[i], isNull, reason: 'slot $i is an imported night');
        expect(s.rhr[i], isNull);
      }
      expect(s.strain.skip(40).every((v) => v != null), isTrue);
      expect(s.rhrBand, isNotNull);
      expect(s.rhrBand!.hi, lessThan(60));
      expect(s.hrvBand!.hi, lessThan(60));
    },
  );

  test('no import: every night is read, as before', () async {
    final s = await hsProgressSeriesOf(_Repo(imported: false), days: null);
    expect(s.strain.every((v) => v != null), isTrue);
    expect(s.rhrBand, isNotNull);
  });
}
