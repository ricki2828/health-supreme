// Health Supreme: self-update is removed (no APK download, no install intent).
// Same API as upstream so callers are untouched.

import 'package:url_launcher/url_launcher.dart';

import '../models/app_status.dart';

const bool kSideloadOtaEnabled = false;

/// A coarse progress event the UI renders.
class OtaProgress {
  final String phase; // 'downloading' | 'installing' | 'error'
  final int percent;  // 0..100 while downloading
  final String? message;
  const OtaProgress(this.phase, {this.percent = 0, this.message});
}

class UpdateService {
  static bool get supported => false;

  static Future<AppStatus?> fetchStatus() async => null;

  static Stream<OtaProgress> install(String apkUrl) =>
      Stream.value(const OtaProgress('error', message: 'Self-update removed'));

  static Future<bool> openInBrowser(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
