// Health Supreme cuts these upstream features: coach LLMs, Open Food Facts,
// intervals.icu, Hue, community links and the crash-report toggle. Off in every
// build, so the compiler drops the code and CI's APK host scan proves it. Only
// the upstream test suite turns it on, to keep exercising that code.
const bool kHsCloudFeatures = bool.fromEnvironment('HS_CLOUD_FEATURES');

// The Ledger redesign has one theme, dark. Gated like the cuts above so the
// upstream suite can still exercise the light palette it ships with.
const bool kHsDarkOnly = !kHsCloudFeatures;
