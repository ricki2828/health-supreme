import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'overlay_host.dart';

class HsSecureTokenStore implements HsTokenStore {
  const HsSecureTokenStore();
  static const _key = 'hs_companion_token';
  static const FlutterSecureStorage _secure = FlutterSecureStorage();

  @override
  Future<String?> read() => _secure.read(key: _key);

  @override
  Future<void> write(String token) => _secure.write(key: _key, value: token);

  @override
  Future<void> delete() => _secure.delete(key: _key);
}
