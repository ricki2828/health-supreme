// Run by the CI "goldens" job: activity picker, setup, summary, share, strain,
// zones, the ECG sheets and the pairing choice sheet. All figures are made up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/ble/adapters/_registry.dart';
import 'package:openstrap_edge/ble/slot_comparison.dart';
import 'package:openstrap_edge/ecg/ecg_controller.dart';
import 'package:openstrap_edge/ecg/ecg_models.dart';
import 'package:openstrap_edge/ecg/ecg_waveform_buffer.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/day_strain.dart';
import 'package:openstrap_edge/ui2/activity/picker.dart';
import 'package:openstrap_edge/ui2/activity/setup.dart';
import 'package:openstrap_edge/ui2/activity/share.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/activity/zones.dart';
import 'package:openstrap_edge/ui2/pairing/pair_choice_sheet.dart';
import 'package:openstrap_edge/ui2/screens/ecg.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/bundled_fonts.dart';

ActivityResult _result(Arch arch) => ActivityResult(
  allActivities.firstWhere((a) => archOf(a) == arch),
  start: DateTime(2026, 11, 24, 7, 15),
  duration: const Duration(minutes: 45, seconds: 28),
  avgHr: 148,
  maxHr: 176,
  calories: 612,
  strain: 12.4,
  hr: [for (var i = 0; i < 45; i++) 140.0 + (i * 37 % 23)],
  zoneMinutes: const [4, 9, 17, 11, 4],
  route: arch == Arch.route
      ? [for (var i = 0; i < 60; i++) Offset(.1 + i / 75, .5 + (i % 9) / 30)]
      : const [],
  distanceKm: arch == Arch.route ? 8.72 : null,
  splits: arch == Arch.route
      ? const [KmSplit(1, 308, avgHr: 152), KmSplit(1, 298, avgHr: 176)]
      : const [],
);

final _strain = DayStrainData(
  day: DateTime(2026, 11, 23),
  curve: [
    for (var i = 0; i < 1440; i++)
      i < 420 || i > 1300 ? null : (i - 420) / 80.0,
  ],
  strain: 11.0,
  zoneMin: const [42, 31, 18, 9, 2],
  zoneLowerBpm: const [110, 128, 142, 156, 170],
  maxHrUsed: 186,
  peakHr: 171,
  wornMin: 1310,
  coveragePct: 91,
);

// What the owner sees with Run's default: % of max, his max typed as 188.
const _zones = ZonesData(
  ceilingBpm: 186,
  ceilingDate: '2026-11-12',
  ceilingSession: 'running',
  source: 'typed',
  maxSource: 'typed',
  maxHr: 188,
  typedMaxHr: 188,
  restingHr: 52,
  restingDays: 21,
  restingSuggestion: 52,
  age: 34,
  zones: [
    (zone: 1, name: 'Warm-up', lo: 94, hi: 113),
    (zone: 2, name: 'Easy', lo: 113, hi: 132),
    (zone: 3, name: 'Aerobic', lo: 132, hi: 151),
    (zone: 4, name: 'Threshold', lo: 151, hi: 170),
    (zone: 5, name: 'Max effort', lo: 170, hi: 188),
  ],
);

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget sheet(Widget w) => Scaffold(
    body: Align(alignment: Alignment.bottomCenter, child: w),
  );

  final screens = <String, Widget Function()>{
    'picker': () => const ActivityPicker(weightKg: 70),
    'setup_run': () => ActivitySetup(activityByName('running')!, weightKg: 70),
    'setup_interval': () => ActivitySetup(
      allActivities.firstWhere((a) => a.track == Track.interval),
      weightKg: 70,
    ),
    'summary_run': () => ActivitySummary(_result(Arch.route)),
    'share': () => ShareSheet(_result(Arch.route)),
    'strain': () => DayStrainDetail(data: _strain),
    'zones': () => const ZonesDetail(data: _zones),
    'ecg_wrist': () => sheet(const EcgWristSheet(current: EcgWrist.left)),
    'ecg_saved': () => Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(S.x4),
        child: EcgCaptureBody(
          state: const EcgCaptureState(
            phase: EcgCapturePhase.completed,
            readingId: 'ecg_1',
          ),
          wrist: EcgWrist.left,
          phase: .25,
          live: EcgWaveformBuffer(capacity: 100),
          scheduler: EcgPreviewScheduler(),
          onRetry: () {},
          onTakeAnother: () {},
          onDone: () {},
          onView: () {},
        ),
      ),
    ),
    'pair_choice': () => sheet(
      PairChoiceSheet(
        deviceIcon: LucideIcons.watch,
        deviceName: 'Sample band',
        title: 'Pair this band',
        comparison: slotComparisonFor(kWhoopGen5),
        primaryLabel: 'Pair',
        secondaryLabel: 'Use for workouts only',
        backLabel: 'Back',
      ),
    ),
  };

  // The zones screen again, tall enough to reach the Zone method section.
  final tall = {'zones_full': screens['zones']!};

  for (final screen in [...screens.entries, ...tall.entries]) {
    for (final scale in [1.0, 1.3]) {
      final suffix = scale == 1 ? '' : '_x13';
      final height = tall.containsKey(screen.key) ? 2400.0 : 800.0;
      testWidgets('${screen.key}$suffix', (t) async {
        t.view.physicalSize = Size(360 * 2, height * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final app = AppState.forTesting();
        addTearDown(app.dispose);
        await t.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: app,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(Brightness.light),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: screen.value(),
            ),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 200));
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/w4_${screen.key}$suffix.png'),
        );
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 30));
      });
    }
  }

  // Run rows and chips in the picker open Run Supreme and say so (card
  // b_1d1ebb8ecc80): searched rows, and the quick-start chips.
  for (final scale in [1.0, 1.3]) {
    for (final view in ['runs', 'chips']) {
      final suffix = scale == 1 ? '' : '_x13';
      testWidgets('picker_$view$suffix', (t) async {
        t.view.physicalSize = const Size(360 * 2, 800 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(Brightness.light),
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const ActivityPicker(weightKg: 70),
          ),
        );
        await t.pump(const Duration(milliseconds: 200));
        if (view == 'runs') {
          await t.enterText(find.byType(TextField), 'run');
        }
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 200));
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/w4_picker_$view$suffix.png'),
        );
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 30));
      });
    }
  }
}
