// Health Supreme cuts these upstream features: coach LLMs, Open Food Facts,
// intervals.icu, Hue, community links and the crash-report toggle. Off in every
// build, so the compiler drops the code and CI's APK host scan proves it. Only
// the upstream test suite turns it on, to keep exercising that code.
const bool kHsCloudFeatures = bool.fromEnvironment('HS_CLOUD_FEATURES');

// The Ledger redesign has one theme, light (v2 spec; it was dark until 9-Dec-2026). Gated like the cuts above so the
// upstream suite can still exercise the light palette it ships with. Tied to
// the cloud flag only because that is the one switch the suite already sets:
// it is not a claim that theme and cloud features are related.
const bool kHsDarkOnly = !kHsCloudFeatures;

/// Where export, backup, import and Re-analyze are in Health Supreme, for texts
/// that send people there.
const kHsDataPlace = 'Settings, Your data, Export, backup, import';
