// Health Supreme: the companion backend (consent, telemetry, database upload,
// app status) is removed. Same API as upstream so callers are untouched; no
// request is ever made and a configured URL is ignored.

class CompanionClient {
  static String? overrideUrl;

  static String get effectiveBase => '';

  static bool get configured => false;

  static Future<bool> postConsent({
    required String deviceId,
    required String scope,
    required bool granted,
    int? termsVersion,
    String? userId,
  }) async =>
      false;

  static Future<bool> postTelemetry({
    required String deviceId,
    String? userId,
    int? consentVersion,
    required Map<String, dynamic> device,
    required List<Map<String, dynamic>> events,
  }) async =>
      false;

  static Future<Map<String, dynamic>?> getStatus() async => null;
}
