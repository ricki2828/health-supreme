// The activity timeline (design d3).
library;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../hs_flags.dart';
import '../state/app_state.dart';
import '../ui2/theme.dart';
import 'caps_text.dart';
import 'session_detail.dart';
import 'session_screen.dart';
import 'activities.dart';
import 'launch.dart';
import 'overlay_host.dart';
import 'recap_screen.dart';
import 'timeline.dart';
import 'watch_route.dart';
import 'today_section.dart' show hsOverlayTheme;

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _manualKinds = ['hockey', 'walk', 'cycle', 'padel', 'other'];
const _names = {
  'run': 'Run',
  'gym': 'Gym',
  'hockey': 'Hockey',
  'walk': 'Walk',
  'cycle': 'Cycle',
  'padel': 'Padel',
  'other': 'Other',
};
const _tags = {
  HsFrom.run: 'Run Supreme',
  HsFrom.gym: 'Gym Supreme',
  HsFrom.slot: 'Confirmed',
  // Added past and live recordings are the same source on the server.
  HsFrom.manual: 'Logged by you',
  HsFrom.strapAuto: 'Auto · Strap',
  HsFrom.strap: 'This phone',
  HsFrom.watch: 'Imported',
};

String hsLength(Duration d) =>
    d.inMinutes < 60 ? '${d.inMinutes}m' : '${d.inHours}h ${d.inMinutes % 60}m';

class HsActivityScreen extends StatefulWidget {
  const HsActivityScreen({
    super.key,
    this.model,
    this.launcher = const HsAndroidLauncher(),
  });

  /// For tests; otherwise built from the running overlay and Edge's database.
  final HsActivities? model;
  final HsLauncher launcher;

  @override
  State<HsActivityScreen> createState() => _HsActivityScreenState();
}

class _HsActivityScreenState extends State<HsActivityScreen> {
  late final HsActivities _m =
      widget.model ??
      HsActivities(
        host: HsOverlayHost.instance.value,
        strap: const HsLocalSessions(),
        watch: hsImportedWorkouts,
        score: context.read<AppState>().repo?.windowScore,
      );

  @override
  void initState() {
    super.initState();
    _m.load();
  }

  @override
  void dispose() {
    if (widget.model == null) _m.dispose();
    super.dispose();
  }

  Future<void> _open(List<String> packages) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await hsOpenSibling(packages, widget.launcher)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not open it.')),
      );
    }
  }

  Future<void> _recap() =>
      Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: (_) => const HsRecapScreen()));

  Future<void> _add({WeekSlot? slot}) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AddSheet(model: _m, slot: slot),
  );

  Future<void> _confirmDelete(HsSession s) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        content: Text(
          'Delete this ${(_names[s.kind] ?? 'session').toLowerCase()} from your server?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true) await _m.remove(s);
  }

  @override
  Widget build(BuildContext c) {
    final t = hsOverlayTheme(c);
    return Scaffold(
      appBar: AppBar(title: const CapsText('Activity')),
      body: ListenableBuilder(
        listenable: _m,
        builder: (c, _) {
          if (_m.loading)
            return const Center(child: CircularProgressIndicator());
          final week = _m.week;
          return ListView(
            padding: const EdgeInsets.all(S.x4),
            children: [
              Text(
                'Last 7 days · ${week.length} ${week.length == 1 ? 'session' : 'sessions'}',
                style: t.label,
              ),
              if (_m.problem != null)
                Text(_m.problem!, style: t.label.copyWith(color: t.habitBad)),
              const SizedBox(height: S.x3),
              _summary(t, week),
              const SizedBox(height: S.x3),
              _strip(t, week),
              for (final slot in _m.openSlots) ...[
                const SizedBox(height: S.x3),
                _card(
                  t,
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${slot.title} · ${_days[slot.date.weekday - 1]}: did you play?',
                          style: t.label,
                        ),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: t.accent,
                          foregroundColor: t.onAccent,
                        ),
                        onPressed: () => _add(slot: slot),
                        child: const CapsText('Confirm'),
                      ),
                    ],
                  ),
                ),
              ],
              for (final s in week) ...[
                const SizedBox(height: S.x3),
                _tappable(t, s),
              ],
              if (week.isEmpty) ...[
                const SizedBox(height: S.x4),
                if (P.of(c).supreme)
                  Center(
                    child: Image.asset(
                      'assets/art/health_cloud_rest.webp',
                      height: S.x12 * 2,
                      excludeFromSemantics: true,
                    ),
                  ),
                Text(
                  'Nothing in the last 7 days.',
                  textAlign: TextAlign.center,
                  style: t.label,
                ),
              ],
              const SizedBox(height: S.x4),
              Wrap(
                spacing: S.x3,
                runSpacing: S.x2,
                children: [
                  _button(
                    t,
                    'Start run',
                    () => _open(kHsRunPackages),
                    icon: LucideIcons.arrowUpRight,
                  ),
                  _button(
                    t,
                    'Start workout',
                    () => _open(kHsGymPackages),
                    icon: LucideIcons.arrowUpRight,
                  ),
                  if (_m.linked) _button(t, '+ Add past', _add),
                  // The one way into the recap: never on a daily screen.
                  if (kHsDarkOnly) _button(t, 'Week recap', _recap),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _button(
    OverlayTheme t,
    String label,
    VoidCallback onPressed, {
    IconData? icon,
  }) => OutlinedButton(
    style: OutlinedButton.styleFrom(foregroundColor: t.ink),
    onPressed: onPressed,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CapsText(label),
        if (icon != null) ...[
          const SizedBox(width: S.x2),
          Icon(icon, size: 16),
        ],
      ],
    ),
  );

  BorderRadius get _radius => P.of(context).supreme ? R.rCard : R.rLg;

  Widget _card(OverlayTheme t, Widget child) => Container(
    padding: const EdgeInsets.all(S.x4),
    decoration: BoxDecoration(
      color: t.surface,
      borderRadius: _radius,
      boxShadow: P.of(context).cardEdge,
    ),
    child: child,
  );

  Widget _summary(OverlayTheme t, List<HsSession> week) {
    final total = hsTimeCovered(week);
    final strain = week.fold(0.0, (a, s) => a + (s.strain ?? 0));
    final rough = week.any((s) => s.estimated);
    return Container(
      padding: EdgeInsets.all(P.of(context).supreme ? S.x5 : S.x4),
      decoration: P.of(context).supreme
          ? BoxDecoration(
              color: P.of(context).heroFill,
              borderRadius: R.rHero,
              border: Border.all(color: P.of(context).heroEdge),
            )
          : BoxDecoration(
              color: t.surface,
              borderRadius: R.rLg,
              boxShadow: P.of(context).cardEdge,
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('LOAD, LAST 7 DAYS', style: t.label),
          Text(
            hsLength(total),
            style: t.number.copyWith(color: t.ink, fontSize: 64),
          ),
          Text(
            '${rough ? '~' : ''}${strain.toStringAsFixed(1)} total strain${rough ? ' (partly estimated)' : ''}',
            style: t.label,
          ),
        ],
      ),
    );
  }

  Widget _strip(OverlayTheme t, List<HsSession> week) {
    final days = [for (var i = 6; i >= 0; i--) _m.daysAgo(i)];
    final totals = [
      for (final d in days)
        week
            .where(
              (s) =>
                  s.start.year == d.year &&
                  s.start.month == d.month &&
                  s.start.day == d.day,
            )
            .fold(0.0, (a, s) => a + (s.strain ?? 0)),
    ];
    final top = totals.fold(1.0, (a, b) => b > a ? b : a);
    return _card(
      t,
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < days.length; i++)
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 12,
                    height: 6 + 50 * totals[i] / top,
                    decoration: BoxDecoration(
                      color: totals[i] > 0 ? t.accent : t.hair,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: S.x2),
                  Text(
                    _days[days[i].weekday - 1].substring(0, 1),
                    style: t.label,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Opens the detail when the phone has its own record of the session.
  Widget _tappable(OverlayTheme t, HsSession s) {
    final watch = s.from == HsFrom.watch ? _m.watchRow(s) : null;
    final row = watch ?? _m.localRow(s);
    if (row == null) return _row(t, s);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final repo = context.read<AppState>().repo;
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => HsSessionScreen(
              load: (onScreen) async {
                final data = HsLocalSessionData(
                  (id) async =>
                      await repo?.getWorkout(id) ?? <String, dynamic>{},
                  onScreen: onScreen,
                );
                return watch == null
                    ? hsLoadSession(data, row)
                    : hsLoadWatchSession(data, row, await hsImportedWorkouts());
              },
              share: (d) async =>
                  HsWatchRoutes(
                    await hsRouteDir(),
                    imports: hsImportedWorkouts,
                  ).forgetRefusal(
                    d.start.millisecondsSinceEpoch ~/ 1000,
                    d.end.millisecondsSinceEpoch ~/ 1000,
                  ),
            ),
          ),
        );
      },
      child: _row(t, s),
    );
  }

  Widget _row(OverlayTheme t, HsSession s) {
    final sub = [
      _days[s.start.weekday - 1],
      hsLength(s.length),
      if (s.avgHr != null) '${s.avgHr} avg HR',
      if (s.pending) 'not sent yet',
    ].join(' · ');
    return _card(
      t,
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_names[s.kind] ?? s.kind, style: t.title),
                Text(sub, style: t.label),
                Text(
                  _tags[s.from]!,
                  style: t.label.copyWith(color: t.habitGood),
                ),
              ],
            ),
          ),
          if (s.strain != null)
            Column(
              children: [
                Text(
                  '${s.estimated ? '~' : ''}${s.strain!.toStringAsFixed(1)}',
                  style: t.number.copyWith(
                    fontSize: 32,
                    color: s.estimated ? t.habitMid : t.ink,
                  ),
                ),
                Text(s.estimated ? 'Estimated' : 'Measured', style: t.label),
              ],
            ),
          // Only what this app sent can be deleted from here.
          if (s.opId != null && _m.linked)
            IconButton(
              tooltip: 'Delete',
              onPressed: () => _confirmDelete(s),
              icon: Icon(Icons.close, color: t.inkMuted),
            ),
        ],
      ),
    );
  }
}

class _AddSheet extends StatefulWidget {
  const _AddSheet({required this.model, this.slot});
  final HsActivities model;
  final WeekSlot? slot;

  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  late String _kind = widget.slot == null ? 'walk' : 'hockey';
  late DateTime _day = widget.slot?.date ?? widget.model.daysAgo(1);
  TimeOfDay _time = const TimeOfDay(hour: 11, minute: 0);
  int _minutes = 60;
  String? _problem;
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    final start = DateTime(
      _day.year,
      _day.month,
      _day.day,
      _time.hour,
      _time.minute,
    );
    final end = start.add(Duration(minutes: _minutes));
    final problem = widget.model.check(start, end);
    if (problem != null) return setState(() => _problem = problem);
    setState(() => _saving = true);
    final saved = await widget.model.add(
      kind: _kind,
      start: start,
      end: end,
      slotId: widget.slot?.slotId,
    );
    // The sheet may have been swiped away meanwhile: popping then would close
    // the screen behind it.
    if (!mounted) return;
    if (saved) return Navigator.of(context).pop();
    setState(() {
      _saving = false;
      _problem = 'Could not save. Try again.';
    });
  }

  @override
  Widget build(BuildContext c) {
    final slot = widget.slot;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(S.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(slot == null ? 'Add a past session' : 'Confirm ${slot.title}'),
            const SizedBox(height: S.x3),
            if (slot == null)
              Wrap(
                spacing: S.x2,
                children: [
                  for (final k in _manualKinds)
                    ChoiceChip(
                      label: Text(_names[k]!),
                      selected: _kind == k,
                      onSelected: (_) => setState(() => _kind = k),
                    ),
                ],
              ),
            const SizedBox(height: S.x3),
            Wrap(
              spacing: S.x3,
              children: [
                OutlinedButton(
                  // A slot is confirmed on its own date.
                  onPressed: slot != null
                      ? null
                      : () async {
                          final d = await showDatePicker(
                            context: c,
                            initialDate: _day,
                            firstDate: widget.model.daysAgo(
                              kHsActivityBackDays - 1,
                            ),
                            lastDate: widget.model.daysAgo(0),
                          );
                          if (d != null && mounted) setState(() => _day = d);
                        },
                  child: CapsText(
                    '${_days[_day.weekday - 1]} ${_day.day}/${_day.month}',
                  ),
                ),
                OutlinedButton(
                  onPressed: () async {
                    final v = await showTimePicker(
                      context: c,
                      initialTime: _time,
                    );
                    if (v != null && mounted) setState(() => _time = v);
                  },
                  child: CapsText('Started ${_time.format(c)}'),
                ),
              ],
            ),
            const SizedBox(height: S.x3),
            Wrap(
              spacing: S.x2,
              children: [
                for (final m in const [30, 45, 60, 75, 90, 120])
                  ChoiceChip(
                    label: Text('${m}m'),
                    selected: _minutes == m,
                    onSelected: (_) => setState(() => _minutes = m),
                  ),
              ],
            ),
            if (_problem != null)
              Text(
                _problem!,
                style: TextStyle(color: Theme.of(c).colorScheme.error),
              ),
            const SizedBox(height: S.x3),
            const Text('Strain is estimated from the length.'),
            const SizedBox(height: S.x3),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const CapsText('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
