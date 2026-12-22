import '../../l10n/date_text.dart';
import '../../l10n/display_text.dart';
// HEART-RATE ZONES — the ceiling, the two anchors, and (only sometimes) the
// 28-day distribution. TS-03 / TS-04 / TS-05.
//
// THE SENTENCE IS THE FEATURE. Zone edges are percentages of a ceiling, and
// this app has two completely different ceilings depending on what it has seen:
// a number MEASURED on the wrist, or `208 − 0.7·age`. Those are materially
// different claims and the screen says which one it is every time. The number
// itself never changes its wording either: "highest we've seen" with the date
// and the session, never "your max HR", and nothing anywhere invites a
// max-effort test.
//
// WHY THE DISTRIBUTION IS OFTEN ABSENT. A three-bar "most of your minutes are
// in the grey middle" read off bands built on 220−age is manufactured — the
// bars would be a picture of an arithmetic assumption, not of training. So it
// is GATED, in the repository, not captioned: no observed ceiling and no
// measured resting HR means no chart at all. It appears about four weeks after
// the band first sees you go hard, and not before.
//
// WHAT THIS SCREEN WILL BE ACCUSED OF. A very low resting heart rate makes
// zone 1 enormous — 48 → 184 bpm puts Z1 at 48–116. That is the reserve
// arithmetic working exactly as intended and it will be reported as a bug, so
// the copy names it before the user does.

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;
import '../kit_icon.dart';

import '../../compute/hr_max.dart'
    show HrZoneMethod, HrZones, MaxHrRules, RestingHrRules, hrZoneMethodKey;
import '../../data/local_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../models/metric.dart' show whyFromNote;
import '../../state/app_state.dart';
import '../screens/home_screen.dart' show repoOf;
import '../screens/journal_compose.dart' show OsTextField;
import '../screens/metric_detail.dart' show detailScaffold;
import '../ui2.dart';
import 'catalogue.dart' show activityByName;

/// 'YYYY-MM-DD' → '3 Aug'. Returns the raw label if it does not parse — a date
/// we cannot format is still better than dropping the attribution.
String _prettyDay(String iso, String code) {
  final d = DateTime.tryParse(iso);
  return d == null ? iso : localizedDate(d, code);
}

/// One zone row as the repository serves it.
typedef ZoneRow = ({int zone, String name, int lo, int hi});

class ZonesData {
  /// The observed ceiling: bpm, the day it was held, and the session it came
  /// from. Null while the band has never seen a qualifying effort.
  final int? ceilingBpm;
  final String? ceilingDate;
  final String? ceilingSession;

  /// `karvonen` (both anchors measured) · `observed` (ceiling measured, resting
  /// history still short) · `tanaka` (the age estimate) · null (no ceiling).
  final String? source;
  final int? maxHr;

  /// The 28-day median resting HR the reserve was measured from, and how many
  /// nights back it.
  final int? restingHr;
  final int restingDays, restingMinDays;

  final List<ZoneRow> zones;

  /// TS-05. Null whenever the bars would be built on the age estimate, on too
  /// few sessions, or on sessions with no per-minute trace.
  final List<int>? distMinutes;
  final int distSessions, distEasy, distModerate, distHard;
  final String? distShape;

  /// WHY there are no edges, as the repository said it. Never a sentence
  /// written on this screen; null means nothing said why.
  final String? note;

  /// WHY the 28-day distribution is absent — it has three distinct causes and
  /// the repository names the one that applies, so the screen no longer picks
  /// between two of them off `source`.
  final String? distNote;

  /// WHY there is no measured ceiling. `observedCeilingBpm` refuses for an
  /// unstamped strap, and on all three real databases that — not "no hard
  /// session yet" — is the reason. Null means nothing said why.
  final String? ceilingNote;

  /// The age on file. Null is the ONE case where "Add your age in Profile" is
  /// a real instruction — the screen used to offer it unconditionally, and the
  /// measured run printed it to a user whose age was set, so following it did
  /// nothing at all.
  final int? age;

  /// Where [maxHr] came from: `typed`, `age` (220 − age), `fallback` (190)
  /// or `observed`. Null on a payload from before Run's zones.
  final String? maxSource;

  /// An observed ceiling above the max that Run's guard did not apply.
  final int? observedHeldBack;

  /// The method chosen (`percent_max` · `reserve` · `custom`) and the one in
  /// use (reserve without a resting HR uses percent of max, as in Run).
  final String method;
  final String appliedMethod;
  final int? typedMaxHr;
  final int? typedRestingHr;

  /// The median of the last nights' resting HR, offered for the reserve.
  final int? restingSuggestion;

  /// Saved custom bottoms Z1..Z5.
  final List<int>? customBounds;

  const ZonesData({
    this.ceilingBpm,
    this.ceilingDate,
    this.ceilingSession,
    this.source,
    this.maxHr,
    this.restingHr,
    this.restingDays = 0,
    this.restingMinDays = 14,
    this.zones = const [],
    this.distMinutes,
    this.distSessions = 0,
    this.distEasy = 0,
    this.distModerate = 0,
    this.distHard = 0,
    this.distShape,
    this.note,
    this.distNote,
    this.ceilingNote,
    this.age,
    this.maxSource,
    this.observedHeldBack,
    this.method = 'percent_max',
    this.appliedMethod = 'percent_max',
    this.typedMaxHr,
    this.typedRestingHr,
    this.restingSuggestion,
    this.customBounds,
  });

  /// The zones' 100 % is the user's own number (typed, observed or custom
  /// zones), not the age line or the 190 default.
  bool get measured =>
      source == 'karvonen' ||
      source == 'custom' ||
      maxSource == 'typed' ||
      maxSource == 'observed';

  static ZonesData parse(Map<String, dynamic> z) {
    final c = z['ceiling'];
    final d = z['distribution'];
    final mins = d is Map ? d['minutes'] : null;
    return ZonesData(
      ceilingBpm: c is Map ? (c['bpm'] as num?)?.round() : null,
      ceilingDate: c is Map ? c['date'] as String? : null,
      ceilingSession: c is Map ? c['session_type'] as String? : null,
      source: z['source'] as String?,
      maxHr: (z['max_hr'] as num?)?.round(),
      restingHr: (z['resting_hr'] as num?)?.round(),
      restingDays: (z['resting_days'] as num?)?.toInt() ?? 0,
      restingMinDays: (z['resting_min_days'] as num?)?.toInt() ?? 14,
      zones: [
        for (final r in (z['zones'] as List? ?? const []).whereType<Map>())
          (
            zone: (r['zone'] as num).toInt(),
            name: r['name'] as String? ?? '',
            lo: (r['lo'] as num).round(),
            hi: (r['hi'] as num).round(),
          ),
      ],
      distMinutes: mins is List && mins.length == 5
          ? [for (final v in mins) (v as num).round()]
          : null,
      distSessions: d is Map ? (d['sessions'] as num?)?.toInt() ?? 0 : 0,
      distEasy: d is Map ? (d['easy_min'] as num?)?.toInt() ?? 0 : 0,
      distModerate: d is Map ? (d['moderate_min'] as num?)?.toInt() ?? 0 : 0,
      distHard: d is Map ? (d['hard_min'] as num?)?.toInt() ?? 0 : 0,
      distShape: d is Map ? d['shape'] as String? : null,
      note: z['note'] as String?,
      ceilingNote: z['ceiling_note'] as String?,
      distNote: ((z['absent'] as Map?)?['distribution'] as Map?)?['note']
          as String?,
      age: (z['age'] as num?)?.toInt(),
      maxSource: z['max_source'] as String?,
      observedHeldBack: (z['observed_held_back'] as num?)?.round(),
      method: z['method'] as String? ?? 'percent_max',
      appliedMethod: z['applied_method'] as String? ?? 'percent_max',
      typedMaxHr: (z['typed_max_hr'] as num?)?.round(),
      typedRestingHr: (z['typed_resting_hr'] as num?)?.round(),
      restingSuggestion: (z['resting_suggestion'] as num?)?.round(),
      customBounds: switch (z['custom_bounds']) {
        final List b when b.length == 5 && b.every((v) => v is num) => [
            for (final v in b) (v as num).round(),
          ],
        _ => null,
      },
    );
  }

  static Future<ZonesData> load(LocalRepository repo) async =>
      parse(await repo.getZones());
}

class ZonesDetail extends StatefulWidget {
  /// Preloaded, for goldens. Null means read the repo on open.
  final ZonesData? data;
  const ZonesDetail({super.key, this.data});

  @override
  State<ZonesDetail> createState() => _ZonesDetailState();
}

class _ZonesDetailState extends State<ZonesDetail> {
  ZonesData? _d;
  bool _loading = true;

  /// The last read threw. A failed read is NOT "No zones yet": rendering it as
  /// the empty state also invented an age (`d.age` null from the placeholder)
  /// and told a user who HAD set one to go and set it.
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.data != null) {
      _d = widget.data;
      _loading = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final repo = repoOf(context);
    if (repo == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final d = await ZonesData.load(repo);
      if (mounted) setState(() => (_d = d, _loading = false, _failed = false));
    } catch (_) {
      if (mounted) setState(() => (_loading = false, _failed = true));
    }
  }

  /// Run's Custom method: five ascending bpm bottoms, Z1..Z5, checked as Run
  /// checks them (60-230 bpm, each above the last). Saving picks Custom.
  /// Starts from the zones in use, as Run's table does, so it is never blank.
  /// Leaving all five blank clears them and goes back to % of max HR.
  Future<void> _editManualZones(BuildContext c, ZonesData d) async {
    final app = c.read<AppState>();
    final current = d.customBounds ??
        (d.zones.length == 5 ? [for (final z in d.zones) z.lo] : null);
    final names = d.zones.length == 5
        ? [for (final z in d.zones) z.name]
        : const ['Warm-up', 'Easy', 'Aerobic', 'Threshold', 'Max effort'];
    final ctrls = [
      for (var i = 0; i < 5; i++)
        TextEditingController(
            text: current != null && current.length == 5
                ? '${current[i]}'
                : ''),
    ];
    final l = AppLocalizations.of(c);
    final saved = await showModalBottomSheet<bool>(
      context: c,
      isScrollControlled: true,
      sheetAnimationStyle: sheetMotion(c),
      backgroundColor: P.of(c).card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(R.xxl)),
      ),
      builder: (s) => Padding(
        padding: EdgeInsets.only(
            left: S.x5,
            right: S.x5,
            top: S.x5,
            bottom: MediaQuery.of(s).viewInsets.bottom + S.x5),
        // Five fields plus the number pad outgrow a phone screen, which hid
        // Save under the keyboard.
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l?.activityZonesEditYourOwnTitle ?? 'Set your own zones',
                style: F.head.copyWith(color: P.of(s).ink)),
            const SizedBox(height: S.x2),
            Text(
              l?.activityZonesEditYourOwnBody ??
                  'Five bpm thresholds, lowest to highest — where each zone '
                      'starts. Clear all five to go back to the zones we '
                      'compute for you.',
              style: F.cap.copyWith(color: P.of(s).ink3, height: 1.4),
            ),
            const SizedBox(height: S.x4),
            for (var i = 0; i < 5; i++) ...[
              OsTextField(
                controller: ctrls[i],
                label:
                    l?.supplementZoneStartsAt(i + 1, localizedText(l, names[i])) ??
                    'Z${i + 1} · ${names[i]} starts at',
                hint: l?.activityZonesBpmUnit ?? 'bpm',
                keyboard: TextInputType.number,
              ),
              const SizedBox(height: S.x3),
            ],
            const SizedBox(height: S.x2),
            BigButton(l?.actionSave ?? 'Save',
                color: P.of(s).supreme ? C.health : C.red,
                onTap: () => Navigator.of(s).pop(true)),
          ],
        ),
        ),
      ),
    );
    final typed = [for (final ctl in ctrls) Typed.of(ctl.text)];
    // Not disposed: the sheet's exit animation still builds the fields after
    // this returns, and a bare controller holds nothing once they are gone.
    if (saved != true || !c.mounted) return;
    final bad = [
      for (var i = 0; i < 5; i++) if (typed[i].bad) 'Z${i + 1}',
    ];
    if (bad.isNotEmpty) {
      sayUnreadable(c, bad);
      return;
    }
    final allBlank = typed.every((t) => t.blank);
    if (allBlank) {
      await app.updateZoneSettings({
        'hr_zone_bounds': null,
        'hr_zone_method': hrZoneMethodKey(HrZoneMethod.percentMax),
      });
      if (mounted) await _load();
      return;
    }
    if (typed.any((t) => t.blank)) {
      if (mounted) {
        ScaffoldMessenger.of(c).showSnackBar(SnackBar(
          content: Text(l?.activityZonesNeedAllFive ??
              'All five thresholds are needed, lowest to highest. Nothing '
                  'was saved.'),
        ));
      }
      return;
    }
    final vals = [for (final t in typed) t.value!.round()];
    if (HrZones.validate(vals.sublist(1), z1Floor: vals[0]) != null) {
      if (mounted) {
        ScaffoldMessenger.of(c).showSnackBar(SnackBar(
          content: Text(l?.activityZonesMustAscendRun ??
              'Each zone must start higher than the last, between 60 and 230 '
                  'bpm. Nothing was saved.'),
        ));
      }
      return;
    }
    await app.updateZoneSettings({
      'hr_zone_bounds': vals,
      'hr_zone_method': hrZoneMethodKey(HrZoneMethod.custom),
    });
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    final d = _d ?? const ZonesData();
    return detailScaffold(c, l?.activityZonesTitle ?? 'Heart-rate zones', [
      if (_loading && _d == null) ...[
        const SizedBox(height: S.x8),
        const LoadingCards(),
      ] else if (_failed && _d == null) ...[
        const SizedBox(height: S.x2),
        StatusCard(
          l?.wellnessLoadFailedTitle ?? 'This could not be read',
          // NOT `homeLoadFailedBody`: this screen reads zone anchors, not a
          // stored day, so "the stored day failed to load" would name the wrong
          // thing. The generic body says what actually failed.
          l?.wellnessLoadFailedBody ??
              'Reading your stored data failed. Nothing was deleted — this is a '
                  'read that went wrong, not missing data.',
          fix: l?.homeTryAgain ?? 'Try again',
          icon: LucideIcons.databaseZap,
          onFix: () {
            setState(() => (_loading = true, _failed = false));
            _load();
          },
        ),
      ] else ...[
        _ceiling(p, l, d, dateCodeOf(c)),
        Section(l?.activityZonesYourZonesSection ?? 'Your zones', _zones(p, l, d)),
        const SizedBox(height: S.x2),
        Pressable(
          onTap: () => _editManualZones(context, d),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: S.x2),
            child: Text(
              d.source == 'manual' || d.source == 'custom'
                  ? (l?.activityZonesEditYourOwnLink ?? 'Edit your own zones')
                  : (l?.activityZonesSetYourOwnLink ?? 'Set your own zones'),
              style: F.body.copyWith(
                  color: p.on(p.supreme ? C.health : C.red),
                  fontWeight: FontWeight.w600),
            ),
          ),
        ),
        // Run's settings, below the zones they set.
        // Only with a max to show: a payload without one has nothing to say
        // about where it came from.
        if (d.maxHr != null)
          Section(l?.activityZonesMaxHrSection ?? 'Max heart rate',
              _maxHr(c, p, l, d)),
        Section(l?.activityZonesMethodSection ?? 'Zone method',
            _methods(c, p, l, d)),
        ..._distribution(p, l, d),
      ],
    ]);
  }

  // ── Run's settings: typed max, method, resting HR ──────────────────────────

  Color _accent(P p) => p.on(p.supreme ? C.health : C.red);

  /// One number in a sheet. Returns the text typed, or null when cancelled.
  Future<String?> _askNumber(
      BuildContext c, String title, String label, int? initial) async {
    final ctl = TextEditingController(text: initial?.toString() ?? '');
    final l = AppLocalizations.of(c);
    final saved = await showModalBottomSheet<bool>(
      context: c,
      isScrollControlled: true,
      sheetAnimationStyle: sheetMotion(c),
      backgroundColor: P.of(c).card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(R.xxl)),
      ),
      builder: (s) => Padding(
        padding: EdgeInsets.only(
            left: S.x5,
            right: S.x5,
            top: S.x5,
            bottom: MediaQuery.of(s).viewInsets.bottom + S.x5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: F.head.copyWith(color: P.of(s).ink)),
            const SizedBox(height: S.x4),
            OsTextField(
              controller: ctl,
              label: label,
              hint: l?.activityZonesBpmUnit ?? 'bpm',
              keyboard: TextInputType.number,
            ),
            const SizedBox(height: S.x4),
            BigButton(l?.actionSave ?? 'Save',
                color: P.of(s).supreme ? C.health : C.red,
                onTap: () => Navigator.of(s).pop(true)),
          ],
        ),
      ),
    );
    return saved == true ? ctl.text : null;
  }

  void _say(BuildContext c, String text) {
    if (!c.mounted) return;
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Run's "Max heart rate" setting: 120-220 bpm, blank clears it.
  Future<void> _editMaxHr(BuildContext c, ZonesData d) async {
    final app = c.read<AppState>();
    final l = AppLocalizations.of(c);
    final text = await _askNumber(
      c,
      l?.activityZonesMaxHrEdit ?? 'Type your max heart rate',
      l?.activityZonesMaxHrField ?? 'Max heart rate (bpm)',
      d.typedMaxHr,
    );
    if (text == null || !c.mounted) return;
    final t = Typed.of(text);
    if (t.bad || (t.value != null && !MaxHrRules.validTyped(t.value!.round()))) {
      _say(c, l?.activityZonesMaxHrRange ??
          'Between 120 and 220 bpm. Nothing was saved.');
      return;
    }
    await app.updateZoneSettings({'max_hr': t.value?.round()});
    if (mounted) await _load();
  }

  Future<void> _useHeld(BuildContext c, int held) async {
    await c.read<AppState>().updateZoneSettings({'max_hr': held});
    if (mounted) await _load();
  }

  Future<void> _editResting(BuildContext c, ZonesData d, {int? use}) async {
    final app = c.read<AppState>();
    final l = AppLocalizations.of(c);
    final String? text = use != null
        ? '$use'
        : await _askNumber(
            c,
            l?.activityZonesRestingField ?? 'Resting heart rate (bpm)',
            l?.activityZonesRestingField ?? 'Resting heart rate (bpm)',
            d.typedRestingHr,
          );
    if (text == null || !c.mounted) return;
    final t = Typed.of(text);
    if (t.bad || (t.value != null && !RestingHrRules.valid(t.value!.round()))) {
      _say(c, l?.activityZonesRestingRange ??
          'Between 30 and 120 bpm. Nothing was saved.');
      return;
    }
    // Its own key: `resting_hr` also prices strain and calories. Blank saves
    // 0, "none", so the profile's resting HR does not slip back in.
    await app.updateZoneSettings({'zone_resting_hr': t.value?.round() ?? 0});
    if (mounted) await _load();
  }

  Future<void> _setMethod(BuildContext c, ZonesData d, HrZoneMethod m) async {
    final app = c.read<AppState>();
    // Custom starts from the zones in use, so the table is never blank.
    if (m == HrZoneMethod.custom && d.customBounds == null) {
      await _editManualZones(c, d);
      return;
    }
    await app.updateZoneSettings({'hr_zone_method': hrZoneMethodKey(m)});
    if (mounted) await _load();
  }

  Widget _maxHr(BuildContext c, P p, AppLocalizations? l, ZonesData d) {
    final max = d.maxHr;
    final how = switch (d.maxSource) {
      'typed' => l?.activityZonesMaxHrTyped ?? 'Typed by you',
      'age' => l?.activityZonesMaxHrAge ?? '220 minus your age',
      'observed' => l?.activityZonesMaxHrObserved ??
          'The highest we have seen, above the max you typed or your age gives',
      'fallback' => l?.activityZonesMaxHrFallback ??
          'A default. Add your age or type your max.',
      _ => null,
    };
    final held = d.observedHeldBack;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(max == null ? '–' : '$max',
                  key: const ValueKey('zones-max-hr'),
                  style: F.n34.copyWith(color: p.ink)),
              const SizedBox(width: S.x2),
              Text(l?.activityZonesBpmUnit ?? 'bpm',
                  style: F.body.copyWith(color: p.ink3)),
            ],
          ),
          const SizedBox(height: S.x1),
          if (how != null) Text(how, style: F.body.copyWith(color: p.ink2)),
          if (held != null) ...[
            const SizedBox(height: S.x2),
            Text(
              l?.activityZonesMaxHrHeldBack(held) ??
                  'The band saw $held bpm. That is too far above to use '
                      'without asking: type it as your max if it is real.',
              style: F.cap.copyWith(color: p.ink3, height: 1.5),
            ),
            // Run's "accept": the seen value becomes the typed max.
            if (MaxHrRules.validTyped(held))
              Pressable(
                onTap: () => _useHeld(c, held),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: S.x2),
                  child: Text(
                    l?.activityZonesMaxHrUseHeld(held) ??
                        'Use $held as my max',
                    key: const ValueKey('zones-max-hr-use-held'),
                    style: F.body.copyWith(
                        color: _accent(p), fontWeight: FontWeight.w600),
                  ),
                ),
              ),
          ],
          const SizedBox(height: S.x2),
          Pressable(
            onTap: () => _editMaxHr(c, d),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: S.x2),
              child: Text(
                l?.activityZonesMaxHrEdit ?? 'Type your max heart rate',
                key: const ValueKey('zones-max-hr-edit'),
                style: F.body
                    .copyWith(color: _accent(p), fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _methods(BuildContext c, P p, AppLocalizations? l, ZonesData d) {
    String name(HrZoneMethod m) => switch (m) {
          HrZoneMethod.percentMax =>
            l?.activityZonesMethodPercentMax ?? '% of max HR',
          HrZoneMethod.reserve =>
            l?.activityZonesMethodReserve ?? 'Heart rate reserve',
          HrZoneMethod.custom => l?.activityZonesMethodCustom ?? 'Custom',
        };
    final reserve = d.method == hrZoneMethodKey(HrZoneMethod.reserve);
    final reserveFallback = reserve && d.appliedMethod != d.method;
    final rest = d.typedRestingHr;
    final sug = d.restingSuggestion;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final m in HrZoneMethod.values)
            Pressable(
              key: ValueKey('zones-method-${hrZoneMethodKey(m)}'),
              onTap: () => _setMethod(c, d, m),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: S.x2),
                child: Row(
                  children: [
                    LaneGlyph(
                      d.method == hrZoneMethodKey(m)
                          ? LaneIcons.circleDot
                          : LaneIcons.ring,
                      size: 20,
                      color: d.method == hrZoneMethodKey(m)
                          ? _accent(p)
                          : p.ink3,
                    ),
                    const SizedBox(width: S.x3),
                    Expanded(
                      child: Text(name(m),
                          style: F.body.copyWith(color: p.ink)),
                    ),
                  ],
                ),
              ),
            ),
          if (reserve) ...[
            Divider(height: S.x5, color: p.line),
            Pressable(
              onTap: () => _editResting(c, d),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: S.x2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l?.activityZonesRestingField ??
                            'Resting heart rate (bpm)',
                        style: F.body.copyWith(color: p.ink),
                      ),
                    ),
                    Text(rest == null ? '–' : '$rest',
                        key: const ValueKey('zones-resting-hr'),
                        style: F.n17.copyWith(color: _accent(p))),
                  ],
                ),
              ),
            ),
            if (sug != null && sug != rest)
              Pressable(
                key: const ValueKey('zones-resting-suggest'),
                onTap: () => _editResting(c, d, use: sug),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: S.x2),
                  child: Text(
                    l?.activityZonesRestingSuggest(sug) ??
                        'Use $sug from your nights',
                    style: F.body.copyWith(
                        color: _accent(p), fontWeight: FontWeight.w600),
                  ),
                ),
              ),
          ],
          if (reserveFallback) ...[
            const SizedBox(height: S.x2),
            Text(
              rest != null
                  ? (l?.activityZonesReserveRestTooHigh ??
                      'Resting heart rate must be below max heart rate. Zones '
                          'are still using % of max HR.')
                  : (l?.activityZonesReserveNeedsRest ??
                      'Zones are still using % of max HR until you add a '
                          'resting heart rate.'),
              key: const ValueKey('zones-reserve-prompt'),
              style: F.cap.copyWith(color: p.on(C.orange), height: 1.5),
            ),
          ],
          const SizedBox(height: S.x3),
          Text(
            l?.activityZonesMethodNote ??
                '% of max ignores resting heart rate; reserve (used by Whoop '
                    'and Garmin) lifts every zone by your resting heart rate.',
            style: F.cap.copyWith(color: p.ink3, height: 1.5),
          ),
        ],
      ),
    );
  }

  // ── the ceiling, said the only way it can honestly be said ─────────────────
  Widget _ceiling(P p, AppLocalizations? l, ZonesData d, String dateCode) {
    final bpm = d.ceilingBpm;
    if (bpm == null) {
      // THE CEILING METRIC'S OWN REASON, when it gave one. The hold sentence
      // below is a cause this screen wrote, and on all three real databases it
      // was the wrong one — the ceiling refused for an unstamped strap, and
      // "wear the band for your normal hard sessions" could never fix that.
      final why = whyFromNote(d.ceilingNote);
      final tail = d.source == 'tanaka' || d.maxSource == 'age'
          // Only when there ARE age-estimated edges below. Said
          // unconditionally it described a section that, on every database in
          // the measured run, was itself empty.
          ? (l?.activityZonesNoCeilingTanakaTail ??
              ' Until one is measured, the zones below come off your age.')
          : '';
      return StatusCard(
        l?.activityZonesNoCeilingTitle ?? 'No measured ceiling yet',
        why != null
            ? '$why$tail'
            : (l?.activityZonesNoCeilingDefaultBody ??
                    'We only count a high reading the band held for 15 seconds while '
                        'you were moving. A one-second spike is not a heart '
                        'rate.') +
                tail,
        // The hard-session instruction belongs to the hold gate alone.
        fix: why == null
            ? (l?.activityZonesWearBandFix ??
                'Wear your device for your normal hard sessions')
            : '',
        icon: LucideIcons.heartPulse,
      );
    }
    // Sessions store the activity key ('trail_running'); show its name.
    final session = d.ceilingSession == null
        ? null
        : _midSentence(
            activityByName(d.ceilingSession)?.localizedName(l) ??
                d.ceilingSession!.replaceAll('_', ' '),
            l);
    final where = [
      if (d.ceilingDate != null)
        l?.activityZonesCeilingOnDate(
              _prettyDay(d.ceilingDate!, dateCode)) ??
            'on ${_prettyDay(d.ceilingDate!, dateCode)}',
      if (session != null)
        l?.activityZonesCeilingDuringSession(session) ?? 'during $session',
    ].join(', ');
    return Surface(
      hero: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l?.activityZonesHighestSeenLabel ?? 'HIGHEST WE HAVE SEEN',
              style: F.over.copyWith(color: p.ink3)),
          const SizedBox(height: S.x2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('$bpm', style: F.n34.copyWith(color: p.on(C.red))),
              const SizedBox(width: S.x2),
              Text(l?.activityZonesBpmUnit ?? 'bpm',
                  style: F.body.copyWith(color: p.ink3)),
            ],
          ),
          if (where.isNotEmpty) ...[
            const SizedBox(height: S.x1),
            Text(
              where[0].toUpperCase() + where.substring(1),
              style: F.body.copyWith(color: p.ink2),
            ),
          ],
          const SizedBox(height: S.x3),
          Text(
            l?.activityZonesHighestSeenFootnote ??
                'The highest we have measured, not a limit — it creeps up as the '
                    'band sees harder efforts. Do not go and test it.',
            style: F.cap.copyWith(color: p.ink3, height: 1.5),
          ),
        ],
      ),
    );
  }

  // ── the edges, and the two numbers they were built from ────────────────────
  Widget _zones(P p, AppLocalizations? l, ZonesData d) {
    if (d.zones.isEmpty) {
      // THE REPOSITORY'S REASON, or none. This card used to name one — no age
      // — and offer "Add your age in Profile" as the fix, on a screen whose own
      // payload carries the age. The age was set, the button led to a filled-in
      // field, and nothing changed. It is offered now only when the age really
      // is missing, which is the only state in which it does anything.
      final why = whyFromNote(d.note, unit: 'days');
      final noAge = (d.age ?? 0) <= 0;
      return StatusCard(
        l?.activityZonesNoZonesTitle ?? 'No zones yet',
        why ??
            (noAge
                ? (l?.activityZonesNoAgeBody ??
                    'Zone edges are percentages of a maximum heart rate, and '
                        'without your age there is nothing to take a percentage of.')
                : (l?.activityZonesNoZonesDefaultBody ??
                    'Nothing recorded says why there are no zone edges yet.')),
        fix: noAge ? (l?.activityZonesAddAgeFix ?? 'Add your age in Profile') : '',
        icon: LucideIcons.activity,
      );
    }
    return Surface(
      child: Column(
        children: [
          for (final z in d.zones) ...[
            if (z.zone > 1) Divider(height: S.x5, color: p.line),
            Row(
              children: [
                Container(
                  width: 8,
                  height: 28,
                  decoration: BoxDecoration(
                    color: ZoneRows.cols(p)[z.zone - 1],
                    borderRadius: R.rSm,
                  ),
                ),
                const SizedBox(width: S.x3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Z${z.zone} · ${localizedText(l, z.name)}',
                        style: F.body.copyWith(color: p.ink),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: S.x2),
                // At large text the range may wrap (after its dash, or
                // before the unit) instead of overflowing the row. Only
                // there: flexed at 1x it would take half the row from the
                // zone name. One Text.rich so the unit stays with its number.
                if (bigText(context))
                  Flexible(child: _range(z, p, l))
                else
                  _range(z, p, l),
              ],
            ),
          ],
          const SizedBox(height: S.x4),
          Text(
            _anchorCopy(l, d),
            style: F.cap.copyWith(color: p.ink3, height: 1.5),
          ),
        ],
      ),
    );
  }

  /// One zone's bpm range with its unit, as one run of text.
  Widget _range(ZoneRow z, P p, AppLocalizations? l) => Text.rich(
        TextSpan(children: [
          TextSpan(
            // One beat below the next edge, as [ZoneRows.range] prints it, so
            // no bpm sits in two zones.
            // Z5 runs to the max, as Run shows it.
            text: z.zone == 5
                ? (z.hi > z.lo ? '${z.lo}–${z.hi}' : '${z.lo}+')
                : '${z.lo}–${z.hi > z.lo ? z.hi - 1 : z.hi}',
            style: F.n17.copyWith(color: p.ink2),
          ),
          TextSpan(
            // A no-break space, so the unit never lands on a line of its own.
            text: ' ${l?.activityZonesBpmUnit ?? 'bpm'}',
            style: F.cap.copyWith(color: p.ink3),
          ),
        ]),
        textAlign: TextAlign.end,
      );

  /// WHERE THESE EDGES CAME FROM — the whole point of the screen. Three
  /// different claims, three different sentences, never a shared hedge.
  String _anchorCopy(AppLocalizations? l, ZonesData d) {
    final max = d.maxHr;
    switch (d.source) {
      // Run's zones (11-Dec-2026). Percent of max says where the max came from.
      case 'typed':
        return l?.activityZonesAnchorTyped(max ?? 0) ??
            'From the max heart rate you typed ($max bpm): zones start at 50, '
                '60, 70, 80 and 90 % of it.';
      case 'age':
        return l?.activityZonesAnchorAge(max ?? 0) ??
            'From $max bpm, 220 minus your age, which can be 10 bpm or more '
                'out. Type your max heart rate if you know it.';
      case 'fallback':
        return l?.activityZonesAnchorFallback(max ?? 0) ??
            'There is no age or max heart rate on file, so the zones use '
                '$max bpm. Add your age or type your max.';
      case 'observed' when d.maxSource != null:
        return l?.activityZonesAnchorObservedMax(max ?? 0) ??
            'From the highest heart rate we have seen ($max bpm), which is '
                'above the max you typed or your age gives.';
      case 'reserve':
        return l?.activityZonesAnchorReserve(d.restingHr ?? 0, max ?? 0) ??
            'From your resting heart rate (${d.restingHr}) and max ($max): '
                'zones start at 40, 60, 70, 80 and 90 % of the gap, added to '
                'your resting rate.';
      case 'custom':
        return l?.activityZonesAnchorCustom ?? 'Set by you.';
      case 'karvonen':
        return l?.activityZonesAnchorKarvonen(
                d.restingHr ?? 0, d.restingDays, max ?? 0) ??
            'From your resting rate (${d.restingHr}, middle of your last ${d.restingDays} nights) and the highest we’ve seen ($max). Standard zones, not tested ones.';
      case 'observed':
        return l?.activityZonesAnchorObserved(
                max ?? 0, d.restingMinDays, d.restingDays) ??
            'From the highest heart rate we’ve seen ($max). After ${d.restingMinDays} nights of resting rate (you have ${d.restingDays}), that joins in too.';
      case 'tanaka':
        return l?.activityZonesAnchorTanaka(max ?? 0) ??
            'From $max bpm, estimated from your age, so it can be 20 bpm out. The zones move once the band sees a hard enough session.';
      case 'manual':
        return l?.activityZonesAnchorManual ??
            'Set by you, not computed — these five thresholds override '
                'whatever your age or a measured ceiling would have given you.';
      default:
        return l?.activityZonesAnchorDefault ??
            'Zone edges are percentages of a maximum heart rate.';
    }
  }

  // ── TS-05 — drawn only when both anchors were measured ─────────────────────
  List<Widget> _distribution(P p, AppLocalizations? l, ZonesData d) {
    final mins = d.distMinutes;
    if (mins == null) {
      // NOT a chart with a caveat. The absence IS the honest state, so it says
      // what would have to be true for the chart to mean anything.
      return [
        Section(
          l?.activityZonesIntensitySection ?? 'Where your intensity went',
          StatusCard(
            l?.activityZonesNotShownTitle ?? 'Not shown yet',
            // THE REPOSITORY'S REASON. This has three distinct causes — no
            // edges at all, edges off the age estimate, or a reserve anchor
            // still short — and the screen was choosing between two of them
            // off `source` alone.
            whyFromNote(d.distNote, unit: 'days') ??
                (d.measured
                    ? (l?.activityZonesNeedsMonthBody ??
                        'Needs about a month of recorded sessions, each with a '
                            'minute-by-minute heart rate.')
                    : (l?.activityZonesAgeEstimateBody ??
                        'The bars would be a picture of the age estimate, not of '
                            'your training. They appear once the zone edges above '
                            'are measured.')),
            icon: LucideIcons.chartColumn,
          ),
        ),
      ];
    }
    final total = mins.fold<int>(0, (a, b) => a + b);
    if (total <= 0) return const [];
    return [
      Section(
        l?.activityZonesIntensitySection ?? 'Where your intensity went',
        Surface(
          // The ranges are today's edges. 28 days of sessions can span more
          // than one set, so the footnote says so rather than implying these
          // were the edges every minute was counted with.
          child: ZoneRows(
            [for (final v in mins) v.toDouble()],
            lowerBpm: d.zones.length == 5 ? [for (final z in d.zones) z.lo] : null,
            title: l?.activityZonesSessionMinutesChartTitle ??
                'Session minutes, last 28 days',
            footnote: [
              _shapeCopy(l, d),
              if (d.zones.length == 5)
                l?.activityZonesCurrentEdgesNote ??
                    'Ranges are your current zone edges; older sessions may '
                        'have been counted with different ones.',
            ].where((s) => s.isNotEmpty).join(' '),
          ),
        ),
      ),
    ];
  }

  /// A DESCRIPTION of the shape, with no target attached.
  ///
  /// Deliberately no 80/20: that literature is trained endurance athletes
  /// against lab-defined thresholds, and these are %HRR bands off a ceiling a
  /// wrist sensor happened to catch. Naming the shape is a mirror; calling a
  /// share of it correct would be a prescription we cannot support.
  String _shapeCopy(AppLocalizations? l, ZonesData d) {
    final shape = switch (d.distShape) {
      'pyramidal' => l?.activityZonesShapePyramidal ??
          'Most of your minutes are easy, fewer in the middle, '
              'fewest hard — a pyramid.',
      'polarised' => l?.activityZonesShapePolarised ??
          'Most of your minutes are easy and the rest are hard, '
              'with little in between.',
      'middle-heavy' => l?.activityZonesShapeMiddleHeavy ??
          'Most of your minutes sit in the middle rather than '
              'easy or hard.',
      _ => '',
    };
    final summary = l?.activityZonesShapeSummary(
            d.distEasy, d.distModerate, d.distHard, d.distSessions) ??
        '${d.distEasy} min easy, ${d.distModerate} moderate, '
            '${d.distHard} hard, over ${d.distSessions} recorded sessions. A '
            'description, not a target.';
    return '$shape $summary';
  }
}

// Lowercase only for English; other locales (e.g. German nouns) keep casing.
String _midSentence(String name, AppLocalizations? l) =>
    (l == null || l.localeName.startsWith('en')) ? name.toLowerCase() : name;
