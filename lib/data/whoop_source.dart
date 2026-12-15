// Where an imported WHOOP workout is recognised. Imported WHOOP history stays
// in this app (D3): every outbound path (Health Connect, intervals.icu, the HS
// server) asks this before it reads a session, and the zone display asks it
// because WHOOP's zone minutes are binned by WHOOP's own zones.
library;

/// `sessions.source` the WHOOP importer stamps.
const String kWhoopSessionSource = 'whoop';

/// The id prefix the importer gives every workout it writes.
const String kWhoopSessionIdPrefix = 'whoop_';

/// True for a workout the WHOOP importer wrote: its `source` stamp, or the id
/// prefix (belt and braces: an edit that rewrote `source` must not turn it
/// into an exportable row).
bool isWhoopImportedSession(Map<String, Object?> row) =>
    row['source'] == kWhoopSessionSource ||
    '${row['id'] ?? ''}'.startsWith(kWhoopSessionIdPrefix);
