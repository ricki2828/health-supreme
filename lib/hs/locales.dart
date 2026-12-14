// English keeps its country, so the Material pickers (date order, first day of
// the week) follow the phone. The app's own strings are the same for all of
// them, and its own text dates do not follow the country yet.
import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';

/// en_NZ first: it is what English with no listed country gets.
const _english = [
  Locale('en', 'NZ'),
  Locale('en', 'GB'),
  Locale('en', 'AU'),
  Locale('en', 'SG'),
  Locale('en', 'ZA'),
  Locale('en', 'IE'),
  Locale('en', 'IN'),
  Locale('en', 'CA'),
  Locale('en', 'US'),
];

final List<Locale> hsSupportedLocales = [
  ..._english,
  for (final l in AppLocalizations.supportedLocales)
    if (l.languageCode != 'en') l,
];

/// The in-app language choice is a bare language code: when the phone has that
/// language as English with a country, keep the country.
Locale? hsOverrideLocale(Locale? override, List<Locale> device) {
  if (override?.languageCode != 'en') return override;
  return device.firstWhere(
    (d) => d.languageCode == 'en',
    orElse: () => override!,
  );
}

/// The first of the phone's languages the app ships; English by country,
/// everything else by language. No match at all is en_NZ.
Locale hsResolveLocale(List<Locale>? device, Iterable<Locale> supported) {
  for (final d in device ?? const <Locale>[]) {
    if (d.languageCode == 'en') {
      return _english.firstWhere(
        (l) => l.countryCode == d.countryCode,
        orElse: () => _english.first,
      );
    }
    for (final s in supported) {
      if (s.languageCode == d.languageCode) return s;
    }
  }
  return _english.first;
}
