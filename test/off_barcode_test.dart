// The barcode goes into the lookup URL's path, so only digits may be sent.
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openstrap_edge/data/off_lookup.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('a code that is not all digits is never put in a URL', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(const {});
    await Prefs.ensureLoaded();
    final asked = <Uri>[];
    final client = MockClient((r) async {
      asked.add(r.url);
      return http.Response('', 404);
    });
    for (final code in ['../../x', '1?fields=y', '12 34', 'ab#c']) {
      final r = await fetchOffProduct(code, client: client);
      expect(r.outcome, OffOutcome.notFound);
    }
    expect(asked, isEmpty);
    await fetchOffProduct('8901719101090', client: client);
    expect(asked.single.path, '/api/v2/product/8901719101090');
  });
}
