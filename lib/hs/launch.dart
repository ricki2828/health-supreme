// "Start run" and "Start workout": open the other app, else its store page.
library;

import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'package:url_launcher/url_launcher.dart';

/// Installed builds first; the last one is what the store page is for. Each
/// must also be listed under `<queries>` in the manifest.
const List<String> kHsRunPackages = ['app.runsolo.dogfood', 'app.runsupreme'];
const List<String> kHsGymPackages = [
  'app.gymsupreme.dogfood',
  'app.gymsupreme',
];

abstract class HsLauncher {
  /// False when [package] is not installed.
  Future<bool> openApp(String package);
  Future<bool> openStore(String package);
}

Future<bool> _launchExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

class HsAndroidLauncher implements HsLauncher {
  const HsAndroidLauncher({this.launch = _launchExternal});

  /// Opens a URL outside the app. Replaced in tests.
  final Future<bool> Function(Uri uri) launch;

  @override
  Future<bool> openApp(String package) async {
    try {
      final intent = AndroidIntent(
        action: 'android.intent.action.MAIN',
        category: 'android.intent.category.LAUNCHER',
        package: package,
        flags: const [Flag.FLAG_ACTIVITY_NEW_TASK],
      );
      if (await intent.canResolveActivity() != true) return false;
      await intent.launch();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The Play app, else the same page in a browser (a phone with no Play
  /// app). Opened outside Health, never fetched by it.
  @override
  Future<bool> openStore(String package) async {
    for (final uri in [
      Uri.parse('market://details?id=$package'),
      Uri.parse('https://play.google.com/store/apps/details?id=$package'),
    ]) {
      try {
        if (await launch(uri)) return true;
      } catch (_) {}
    }
    return false;
  }
}

/// False when neither the app nor a store could be opened.
Future<bool> hsOpenSibling(List<String> packages, HsLauncher launcher) async {
  for (final p in packages) {
    if (await launcher.openApp(p)) return true;
  }
  return launcher.openStore(packages.last);
}
