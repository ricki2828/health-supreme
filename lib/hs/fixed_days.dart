// Other sports the coach plans runs around: "Did you play?" for a fixed day
// the band saw nothing on, and the list of fixed days. All of it is hidden
// until the server says it plans around them (`HsSports.on`).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:supreme_overlay/supreme_overlay.dart' show WeekSlot;

import '../state/app_state.dart';
import '../ui2/profile/profile.dart' show SetRow, goto;
import '../ui2/revision.dart';
import '../ui2/ui2.dart';
import 'activities.dart';
import 'activity_changed.dart';
import 'activity_screen.dart' show hsShowAddSheet;
import 'overlay_host.dart';
import 'session_detail.dart' show hsImportedWorkouts;
import 'sibling_index.dart';
import 'sports.dart';
import 'suggest_policy.dart' show HsPlaced;
import 'timeline.dart' show hsUuid4;

const _dayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _short = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// The sports a fixed day can be, by the server's name for them.
const Map<String, String> kHsFixedSports = {
  'hockey': 'Hockey', 'gym': 'Gym', 'swim': 'Swim', 'football': 'Football', 'padel': 'Padel', 'other': 'Other',
};

/// What the list calls [d]: "Gym, legs", or its own title when it has no sport.
String hsFixedName(HsFixedDay d) {
  final sport = kHsFixedSports[d.kind];
  if (sport == null || d.kind == 'other') return d.title;
  return d.kind == 'gym' && d.legs == true ? '$sport, legs' : sport;
}

/// "Did you play hockey on Wednesday?"
String hsDidYou(WeekSlot slot, HsFixedDay? day, DateTime today) {
  final ago = DateTime.utc(today.year, today.month, today.day)
      .difference(DateTime.utc(slot.date.year, slot.date.month, slot.date.day))
      .inDays;
  final when = switch (ago) { 0 => 'today', 1 => 'yesterday', _ => 'on ${_dayNames[slot.date.weekday - 1]}' };
  return switch (day?.kind) {
    'hockey' || 'football' || 'padel' => 'Did you play ${day!.kind} $when?',
    'gym' => 'Did you go to the gym $when?',
    'swim' => 'Did you swim $when?',
    _ => 'Did "${slot.title}" happen $when?',
  };
}

/// One choice of a few, all in view.
class HsChoice extends StatelessWidget {
  const HsChoice(this.label, {super.key, required this.selected, this.onTap});
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final fill = p.control(C.purple);
    return Semantics(
      selected: selected,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        child: Container(
          constraints: const BoxConstraints(minHeight: S.tap),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: S.x2, vertical: S.x2),
          decoration: BoxDecoration(
            color: selected ? fill : null,
            borderRadius: R.rPill,
            border: Border.all(color: selected ? fill : p.line, width: 1.5),
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: F.textButton.copyWith(color: selected ? p.inkOnFill : p.ink)),
        ),
      ),
    );
  }
}

/// [children] in rows of [across], equally wide.
class HsChoiceGrid extends StatelessWidget {
  const HsChoiceGrid(this.children, {super.key, this.across = 2});
  final List<Widget> children;
  final int across;

  @override
  Widget build(BuildContext c) => Column(children: [
        for (var i = 0; i < children.length; i += across) ...[
          if (i > 0) const SizedBox(height: S.x2),
          Row(children: [
            for (var k = i; k < i + across; k++) ...[
              if (k > i) const SizedBox(width: S.x2),
              Expanded(child: k < children.length ? children[k] : const SizedBox.shrink()),
            ],
          ]),
        ],
      ]);
}

/// Yes or No for one fixed day.
class HsDidYouPlayCard extends StatefulWidget {
  const HsDidYouPlayCard({super.key, required this.question, required this.onYes, required this.onNo});
  final String question;
  final VoidCallback onYes;

  /// False when the server did not take it.
  final Future<bool> Function() onNo;

  @override
  State<HsDidYouPlayCard> createState() => _HsDidYouPlayCardState();
}

class _HsDidYouPlayCardState extends State<HsDidYouPlayCard> {
  bool _busy = false, _failed = false;

  Future<void> _no() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    var ok = false;
    try {
      ok = await widget.onNo();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _busy = false;
        _failed = !ok;
      });
    }
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Surface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.question, style: F.head.copyWith(color: p.ink)),
        const SizedBox(height: S.x1),
        Text('Only asked when your band saw nothing.', style: F.body.copyWith(color: p.ink2)),
        const SizedBox(height: S.x3),
        HsChoiceGrid([
          HsChoice('Yes', selected: true, onTap: _busy ? null : widget.onYes),
          HsChoice('No', selected: false, onTap: _busy ? null : _no),
        ]),
        if (_failed) ...[
          const SizedBox(height: S.x2),
          Text('Your server did not get that. Try again.', style: F.cap.copyWith(color: p.on(C.red))),
        ],
      ]),
    );
  }
}

/// The efforts on screen that ask "What was that?".
Future<List<HsPlaced>> Function() hsWaitingEfforts(AppState app) => () async {
      final repo = app.repo;
      if (repo == null) throw StateError('not ready');
      return [
        for (final p in await repo.reviewedSuggestions())
          if (p.shown && !hsPendingGone.contains(p.id)) p,
      ];
    };

/// On the Activity tab: open questions, then the way into the fixed days.
class HsCoachDays extends StatefulWidget {
  const HsCoachDays({super.key, this.host, this.model});

  /// For tests.
  final HsOverlayHost? host;
  final HsActivities? model;

  @override
  State<HsCoachDays> createState() => _HsCoachDaysState();
}

class _HsCoachDaysState extends State<HsCoachDays> with RevisionReload {
  HsActivities? _m;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    hsActivityChanged.addListener(reload);
  }

  @override
  void dispose() {
    hsActivityChanged.removeListener(reload);
    if (widget.model == null) _m?.dispose();
    super.dispose();
  }

  @override
  bool get revisionReloads => widget.model == null;

  @override
  void reload() {
    if (_m != null) unawaited(_load());
  }

  Future<void> _load() async {
    await _m!.load(takeRefused: false);
    if (mounted) setState(() => _loaded = true);
  }

  void _start(HsOverlayHost h) {
    if (_m != null) return;
    _m = widget.model ??
        HsActivities(
            host: h,
            strap: const HsLocalSessions(),
            watch: hsImportedWorkouts,
            phone: hsPhoneSiblingSessions,
            serverFilter: hsDropSiblingCopies,
            score: context.read<AppState>().repo?.windowScore,
            waiting: hsWaitingEfforts(context.read<AppState>()));
    unawaited(_load());
  }

  @override
  Widget build(BuildContext c) => widget.host != null
      ? _on(c, widget.host!)
      : ValueListenableBuilder(
          valueListenable: HsOverlayHost.instance,
          builder: (c, h, _) => h == null ? const SizedBox.shrink() : _on(c, h),
        );

  Widget _on(BuildContext c, HsOverlayHost h) => ListenableBuilder(
        listenable: Listenable.merge([h, h.controller]),
        builder: (c, _) {
          if (!h.linked || !h.sports.on) return const SizedBox.shrink();
          _start(h);
          final m = _m!;
          return ListenableBuilder(
            listenable: m,
            builder: (c, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // Not before every source was read: "your band saw nothing"
              // must be true.
              if (_loaded && !m.loadFailed)
                for (final slot in m.openSlots) ...[
                  HsDidYouPlayCard(
                    key: ValueKey(slot.slotId),
                    question: hsDidYou(slot, m.fixedFor(slot), m.daysAgo(0)),
                    onYes: () => hsShowAddSheet(c, m, slot),
                    onNo: () => h.slotMissed(slot.slotId),
                  ),
                  const SizedBox(height: S.x3),
                ],
              Surface(
                pad: const EdgeInsets.symmetric(horizontal: S.x4),
                child: SetRow(LucideIcons.calendarDays, C.purple, 'Fixed days',
                    sub: h.sports.fixed.isEmpty
                        ? 'Hockey, gym or a swim you do every week'
                        : [for (final d in h.sports.fixed) '${_short[d.weekday]} ${hsFixedName(d)}'].join(' · '),
                    onTap: () => goto(c, HsFixedDaysScreen(host: h))),
              ),
              const SizedBox(height: S.x3),
            ]),
          );
        },
      );
}

/// The fixed days, always as the server has them: a save replaces them all, so
/// nothing can be changed before they were read.
class HsFixedDaysScreen extends StatefulWidget {
  const HsFixedDaysScreen({super.key, required this.host});
  final HsOverlayHost host;

  @override
  State<HsFixedDaysScreen> createState() => _HsFixedDaysScreenState();
}

class _HsFixedDaysScreenState extends State<HsFixedDaysScreen> {
  static const _most = 7;
  List<HsFixedDay>? _days;
  bool _busy = true;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final days = await widget.host.fixedDays();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _days = days;
      if (days == null) _problem = 'Could not read your fixed days. Nothing was changed.';
    });
  }

  static bool _same(List<HsFixedDay> a, List<HsFixedDay> b) =>
      jsonEncode([for (final d in a) d.toJson()]) == jsonEncode([for (final d in b) d.toJson()]);

  Future<void> _edit(HsFixedDay? d) async {
    final before = _days;
    if (before == null || _busy) return;
    final r = await showModalBottomSheet<({HsFixedDay? day})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DaySheet(day: d),
    );
    if (r == null || !mounted) return;
    final next = [
      for (final x in before)
        if (x.id != d?.id) x,
      ?r.day,
    ]..sort((a, b) => a.weekday != b.weekday ? a.weekday - b.weekday : a.time.compareTo(b.time));
    setState(() {
      _busy = true;
      _problem = null;
    });
    // A save replaces them all: one added on another phone since they were read
    // here would be gone.
    final now = await widget.host.fixedDays();
    if (!mounted) return;
    if (now == null || !_same(now, before)) {
      setState(() {
        _busy = false;
        _days = now ?? before;
        _problem = now == null
            ? 'Could not reach your server. Nothing was changed.'
            : 'These were changed on another phone. Your change was not saved: make it again.';
      });
      return;
    }
    final saved = await widget.host.saveFixedDays(next);
    if (!mounted) return;
    if (saved) return _load();
    // It may have arrived without the answer: read what is there now.
    await _load();
    if (mounted) setState(() => _problem = 'That may not have been saved. This is what your server has.');
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final days = _days;
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Column(children: [
          const Padding(padding: EdgeInsets.symmetric(horizontal: S.x4), child: NavBar('Fixed days')),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(S.x4, 0, S.x4, S.x16), children: [
              Text('The coach plans your runs around these.', style: F.body.copyWith(color: p.ink2)),
              const SizedBox(height: S.x4),
              if (_problem != null) ...[
                StatusCard('Fixed days', _problem!, fix: days == null ? 'Try again' : '', onFix: days == null ? _load : null),
                const SizedBox(height: S.x3),
              ],
              if (days == null && _busy) const LoadingCards(),
              if (days != null) ...[
                if (days.isNotEmpty)
                  Surface(
                    pad: const EdgeInsets.symmetric(horizontal: S.x4),
                    child: Column(children: [
                      for (final (i, d) in days.indexed) ...[
                        if (i > 0) Divider(color: p.line, height: 1),
                        _row(p, d),
                      ],
                    ]),
                  ),
                const SizedBox(height: S.x4),
                if (days.length < _most)
                  BigButton('Add a day', color: C.purple, soft: true, busy: _busy, onTap: _busy ? null : () => _edit(null))
                else
                  Text('Seven is the most.', style: F.cap.copyWith(color: p.ink3)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _row(P p, HsFixedDay d) => Pressable(
        key: ValueKey('fixed.${d.id}'),
        onTap: _busy ? null : () => _edit(d),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(children: [
            Expanded(child: Text(hsFixedName(d), style: F.head.copyWith(color: p.ink))),
            const SizedBox(width: S.x3),
            Text('${_short[d.weekday]} ${d.time}', style: F.body.copyWith(color: p.ink2)),
          ]),
        ),
      );
}

class _DaySheet extends StatefulWidget {
  const _DaySheet({this.day});
  final HsFixedDay? day;

  @override
  State<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends State<_DaySheet> {
  late String? _kind = widget.day?.kind;
  late int? _weekday = widget.day?.weekday;
  late String _time = widget.day?.time ?? '19:00';
  late bool _hard = widget.day?.hard ?? false;
  late bool _legs = widget.day?.legs ?? false;

  void _save() {
    final old = widget.day, kind = _kind!, name = kHsFixedSports[kind] ?? old?.title ?? 'Other';
    // His own words stay while the sport does.
    final title = old != null && (old.kind == kind || old.kind == null) ? old.title : name;
    Navigator.of(context).pop((
      day: HsFixedDay(
        id: old?.id ?? hsUuid4().substring(0, 8),
        weekday: _weekday!,
        time: _time,
        title: title,
        match: (old?.match ?? false) && kind == 'hockey',
        kind: kind,
        hard: kind == 'hockey' ? null : _hard,
        legs: kind == 'gym' ? _legs : null,
      ),
    ));
  }

  Future<void> _pickTime() async {
    final v = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(_time.substring(0, 2)), minute: int.parse(_time.substring(3))),
    );
    if (v == null || !mounted) return;
    setState(() => _time = '${v.hour.toString().padLeft(2, '0')}:${v.minute.toString().padLeft(2, '0')}');
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final ready = _kind != null && _weekday != null;
    Widget over(String text) => Padding(
        padding: const EdgeInsets.only(top: S.x4, bottom: S.x2),
        child: Text(text, style: F.over.copyWith(color: p.ink3)));
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(S.x4, 0, S.x4, S.x4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(widget.day == null ? 'Add a day' : 'Change this day', style: F.t2.copyWith(color: p.ink)),
          over('SPORT'),
          HsChoiceGrid(across: 3, [
            for (final e in kHsFixedSports.entries)
              HsChoice(e.value, selected: _kind == e.key, onTap: () => setState(() => _kind = e.key)),
          ]),
          over('DAY'),
          HsChoiceGrid(across: 4, [
            for (var i = 0; i < 7; i++)
              HsChoice(_short[i], selected: _weekday == i, onTap: () => setState(() => _weekday = i)),
          ]),
          over('TIME'),
          HsChoice(_time, selected: false, onTap: _pickTime),
          const SizedBox(height: S.x3),
          if (_kind == 'hockey')
            Text('Hockey always counts as hard.', style: F.cap.copyWith(color: p.ink2))
          else if (_kind != null) ...[
            if (_kind == 'gym') _toggle(p, 'Leg day', _legs, (v) => setState(() => _legs = v)),
            _toggle(p, 'Hard session', _hard, (v) => setState(() => _hard = v)),
          ],
          const SizedBox(height: S.x4),
          BigButton('Save', color: C.purple, onTap: ready ? _save : null),
          if (!ready) ...[
            const SizedBox(height: S.x2),
            Text('Pick a sport and a day.', textAlign: TextAlign.center, style: F.cap.copyWith(color: p.ink3)),
          ],
          if (widget.day != null) ...[
            const SizedBox(height: S.x2),
            TextButton(
              onPressed: () => Navigator.of(c).pop((day: null)),
              child: Text('Remove this day', style: F.textButton.copyWith(color: p.on(C.red))),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _toggle(P p, String label, bool value, ValueChanged<bool> onChanged) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: F.body.copyWith(color: p.ink)),
        value: value,
        activeThumbColor: p.control(C.purple),
        onChanged: onChanged,
      );
}
