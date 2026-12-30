// Detected efforts on the Activity tab (H2): a strong one is a card with its
// heart-rate trace and evidence, a moderate one a quiet "Maybe" line, weak
// ones hidden behind a count. Copy stays tentative: it never says "you did".
// "Not a workout" hides it at once and leaves 4 s to undo; then it is
// discarded and, on a strong card only, recorded. Two such dismissals near the
// same time on different days teach a time of day that no longer notifies.
library;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;

import '../ui2/activity/catalogue.dart' show activityByName;
import '../ui2/ui2.dart';
import 'fixed_days.dart' show HsChoice, HsChoiceGrid;
import 'suggest_policy.dart';
import 'suggest_review.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _pct(double v) => '${(v * 100).round()}%';

String? _sportName(String? key) =>
    key == null || key == 'other' ? null : activityByName(key)?.name;

class HsSuggestionSection extends StatefulWidget {
  const HsSuggestionSection({
    super.key,
    required this.placed,
    required this.onLabel,
    required this.onDiscard,
    this.onReview,
    this.reload,
    this.onPending,
    this.onRestore,
    this.onName,
  });

  /// Where the coach plans runs around other sports, a strong card asks "What
  /// was that?" itself and saves the answer; null leaves it as it was. Throws
  /// when it was not saved.
  final Future<void> Function(HsPlaced p, String type, bool hard)? onName;

  /// A card was dismissed and its undo is running: it is not saved yet, so a
  /// page that re-reads in the meantime must keep it hidden.
  final void Function(String id)? onPending;

  /// The undo was tapped: the card is back.
  final void Function(String id)? onRestore;

  /// Every pending detected workout, shown or hidden.
  final List<HsPlaced> placed;

  /// "Label sport" / the Maybe's tick: review this one.
  final void Function(String id) onLabel;

  /// "Not a workout", once its undo has run out.
  final Future<void> Function(String id) onDiscard;

  /// "Review anyway" on the why list, hidden ones included.
  final Future<void> Function(HsPlaced p)? onReview;

  /// Places everything again, after a learned time is removed.
  final Future<List<HsPlaced>> Function()? reload;

  @override
  State<HsSuggestionSection> createState() => _HsSuggestionSectionState();
}

class _HsSuggestionSectionState extends State<HsSuggestionSection> {
  /// Dismissed here, waiting out the undo.
  final Set<String> _gone = {};

  /// [teach]: a strong card's "Not a workout" counts towards learning its
  /// time of day; the Maybe's x only dismisses.
  Future<void> _notAWorkout(HsPlaced p, {required bool teach}) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final start = p.verdict.facts.start;
    setState(() => _gone.add(p.id));
    widget.onPending?.call(p.id);
    Future<void> commit() async {
      // Discarded before it is recorded: a kill in between loses a lesson,
      // never leaves a learned time behind a live suggestion.
      try {
        await widget.onDiscard(p.id);
      } catch (_) {
        // Not saved: the card comes back, and nothing is learned from it.
        if (mounted) setState(() => _gone.remove(p.id));
        return;
      }
      if (teach) await hsRecordDismissal(p.id, start);
    }

    if (messenger == null) return commit();
    String text;
    if (!teach) {
      text = 'Dismissed.';
    } else {
      HsLearnedTime? t;
      try {
        t = await hsWouldLearn(p.id, start);
      } catch (_) {}
      text = t != null
          ? 'Not a workout. Efforts around ${hsClock(t.minute)} won\'t notify '
                'you now. They can still show as a Maybe.'
          : 'Not a workout. One more around ${_hm(start)} on another day and '
                'those won\'t notify.';
    }
    // Gone while the copy was worked out: no undo to offer, so it stands.
    if (!mounted) return commit();
    final reason = await messenger
        .showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 4),
            // With an action a SnackBar stays until tapped by default; the
            // undo window must close on its own.
            persist: false,
            content: Text(text),
            action: SnackBarAction(label: 'Undo', onPressed: () {}),
          ),
        )
        .closed;
    if (reason == SnackBarClosedReason.action) {
      widget.onRestore?.call(p.id);
      if (mounted) setState(() => _gone.remove(p.id));
    } else {
      await commit();
    }
  }

  void _why(BuildContext c) => Navigator.of(c).push(
    MaterialPageRoute<void>(
      builder: (_) => HsSuggestionWhyScreen(
        placed: widget.placed,
        onReview: widget.onReview,
        reload: widget.reload,
      ),
    ),
  );

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final shown = [
      for (final s in widget.placed)
        if (s.shown && !_gone.contains(s.id)) s,
    ];
    final hidden = widget.placed.where((s) => !s.shown).length;
    if (widget.placed.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final s in shown) ...[
          s.verdict.tier == HsTier.strong && widget.onName != null
              ? HsWhatWasThat(
                  s,
                  key: ValueKey('what.${s.id}'),
                  onSave: (type, hard) => widget.onName!(s, type, hard),
                  onNo: () => _notAWorkout(s, teach: true),
                )
              : s.verdict.tier == HsTier.strong
              ? _StrongCard(
                  s,
                  onLabel: () => widget.onLabel(s.id),
                  onNo: () => _notAWorkout(s, teach: true),
                )
              : _MaybeRow(
                  s,
                  onLabel: () => widget.onLabel(s.id),
                  onNo: () => _notAWorkout(s, teach: false),
                ),
          const SizedBox(height: S.x3),
        ],
        Pressable(
          onTap: () => _why(c),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: S.x2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    hidden == 0 ? 'Why these were shown' : '$hidden hidden',
                    style: F.cap.copyWith(color: p.ink3),
                  ),
                ),
                LaneGlyph(LaneIcons.chevronRight, size: 16, color: p.ink3),
              ],
            ),
          ),
        ),
        const SizedBox(height: S.x3),
      ],
    );
  }
}

/// Four dots: full for a pass, half for half credit.
class HsEvidenceTicks extends StatelessWidget {
  const HsEvidenceTicks(this.checks, {super.key});
  final List<HsCheck> checks;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final ink = p.on(C.purple);
    return Semantics(
      label:
          '${checks.where((k) => k.passed).length} of ${checks.length} checks',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final k in checks)
            Container(
              width: 14,
              height: 6,
              margin: const EdgeInsets.only(left: 3),
              decoration: BoxDecoration(
                color: k.credit >= 1
                    ? ink
                    : k.credit > 0
                    ? ink.withValues(alpha: .45)
                    : p.line,
                borderRadius: R.rPill,
              ),
            ),
        ],
      ),
    );
  }
}

class _StrongCard extends StatelessWidget {
  const _StrongCard(this.s, {required this.onLabel, required this.onNo});
  final HsPlaced s;
  final VoidCallback onLabel, onNo;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final f = s.verdict.facts;
    final sport = _sportName(f.sport);
    return Surface(
      hero: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'UNLABELLED EFFORT · ${_weekdays[f.start.weekday - 1].toUpperCase()} ${_hm(f.start)}',
                  style: F.over.copyWith(color: p.ink3),
                ),
              ),
              HsEvidenceTicks(s.verdict.checks),
            ],
          ),
          const SizedBox(height: S.x2),
          Text(
            '${f.minutes} min of raised heart rate',
            style: F.head.copyWith(color: p.ink),
          ),
          const SizedBox(height: S.x1),
          Text(
            sport == null
                ? 'Band only, no GPS. Was this a workout?'
                : 'Heart rate looks like $sport. Band only, no GPS.',
            style: F.body.copyWith(color: p.ink2),
          ),
          if (f.trace.whereType<double>().length > 1) ...[
            const SizedBox(height: S.x3),
            SizedBox(
              height: 48,
              child: CustomPaint(
                size: Size.infinite,
                painter: _Trace(f.trace, p.on(C.purple), f.restingBpm, p.line),
              ),
            ),
          ],
          const SizedBox(height: S.x3),
          Text(
            [
              if (f.avgBpm != null) 'Avg ${f.avgBpm} bpm',
              '${_pct(f.covered)} band signal',
            ].join(' · '),
            style: F.cap.copyWith(color: p.ink2),
          ),
          const SizedBox(height: S.x3),
          Row(
            children: [
              Expanded(
                child: BigButton(
                  sport == null ? 'Label sport' : 'Label $sport',
                  soft: true,
                  color: C.purple,
                  onTap: onLabel,
                ),
              ),
              const SizedBox(width: S.x3),
              Pressable(
                onTap: onNo,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: S.x3,
                    vertical: S.x3,
                  ),
                  child: Text(
                    'Not a workout',
                    style: F.textButton.copyWith(color: p.on(C.red)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The band saw an effort; only he knows which sport it was.
class HsWhatWasThat extends StatefulWidget {
  const HsWhatWasThat(this.s, {super.key, required this.onSave, required this.onNo});
  final HsPlaced s;
  final Future<void> Function(String type, bool hard) onSave;
  final VoidCallback onNo;

  /// Label to the type Edge stores.
  static const sports = {'Hockey': 'hockey', 'Gym': 'weight_training', 'Swim': 'swimming', 'Other': 'other'};

  @override
  State<HsWhatWasThat> createState() => _HsWhatWasThatState();
}

class _HsWhatWasThatState extends State<HsWhatWasThat> {
  String? _sport, _hard;
  bool _busy = false, _failed = false;

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await widget.onSave(HsWhatWasThat.sports[_sport]!, _hard == 'Hard');
      // Stays busy: the list is read again and this card goes.
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final f = widget.s.verdict.facts;
    return Surface(
      hero: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          '${_weekdays[f.start.weekday - 1].toUpperCase()} ${_hm(f.start)} TO ${_hm(f.end)}, ${f.minutes} MIN',
          style: F.over.copyWith(color: p.ink3),
        ),
        const SizedBox(height: S.x2),
        Text('What was that?', style: F.t2.copyWith(color: p.ink)),
        const SizedBox(height: S.x1),
        Text('Your band saw an effort. It cannot see which sport.', style: F.body.copyWith(color: p.ink2)),
        const SizedBox(height: S.x3),
        HsChoiceGrid([
          for (final k in HsWhatWasThat.sports.keys)
            HsChoice(k, selected: _sport == k, onTap: _busy ? null : () => setState(() => _sport = k)),
        ]),
        const SizedBox(height: S.x4),
        Text('HOW HARD?', style: F.over.copyWith(color: p.ink3)),
        const SizedBox(height: S.x2),
        HsChoiceGrid(across: 3, [
          for (final k in const ['Easy', 'Medium', 'Hard'])
            HsChoice(k, selected: _hard == k, onTap: _busy ? null : () => setState(() => _hard = k)),
        ]),
        const SizedBox(height: S.x3),
        if (_sport != null && _hard != null) ...[
          BigButton('Save', color: C.purple, busy: _busy, onTap: _busy ? null : _save),
          const SizedBox(height: S.x2),
        ],
        if (_failed) ...[
          Text('Could not save that. Try again.', style: F.cap.copyWith(color: p.on(C.red))),
          const SizedBox(height: S.x2),
        ],
        HsChoice('Not a workout', selected: false, onTap: _busy ? null : widget.onNo),
      ]),
    );
  }
}

class _MaybeRow extends StatelessWidget {
  const _MaybeRow(this.s, {required this.onLabel, required this.onNo});
  final HsPlaced s;
  final VoidCallback onLabel, onNo;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final f = s.verdict.facts;
    return Surface(
      pad: const EdgeInsets.fromLTRB(S.x4, S.x2, S.x2, S.x2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              [
                'Maybe · ${_hm(f.start)}',
                '${f.minutes} min',
                if (f.avgBpm != null) 'Avg ${f.avgBpm} bpm',
              ].join(' · '),
              style: F.cap.copyWith(color: p.ink2),
            ),
          ),
          Pressable(
            onTap: onLabel,
            semanticLabel: 'Yes, review it',
            child: SizedBox(
              width: S.tap,
              height: S.tap,
              child: LaneGlyph(LaneIcons.check, size: 18, color: p.on(C.purple)),
            ),
          ),
          Pressable(
            onTap: onNo,
            semanticLabel: 'Not a workout',
            child: SizedBox(
              width: S.tap,
              height: S.tap,
              child: LaneGlyph(LaneIcons.close, size: 18, color: p.ink3),
            ),
          ),
        ],
      ),
    );
  }
}

class _Trace extends CustomPainter {
  _Trace(this.v, this.color, this.rest, this.base);
  final List<double?> v;
  final Color color, base;
  final int? rest;

  @override
  void paint(Canvas canvas, Size size) {
    final vals = v.whereType<double>();
    var lo = vals.reduce((a, b) => a < b ? a : b);
    final hi = vals.reduce((a, b) => a > b ? a : b);
    if (rest != null && rest! < lo) lo = rest!.toDouble();
    final span = (hi - lo) < 1 ? 1.0 : hi - lo;
    double y(double b) => size.height - (b - lo) / span * size.height;
    final dx = v.length < 2 ? 0.0 : size.width / (v.length - 1);
    if (rest != null) {
      canvas.drawLine(
        Offset(0, y(rest!.toDouble())),
        Offset(size.width, y(rest!.toDouble())),
        Paint()
          ..color = base
          ..strokeWidth = 1,
      );
    }
    final line = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    Path? path;
    for (var i = 0; i < v.length; i++) {
      final b = v[i];
      if (b == null) {
        if (path != null) canvas.drawPath(path, line);
        path = null;
        continue;
      }
      final o = Offset(i * dx, y(b));
      path == null
          ? (path = Path()..moveTo(o.dx, o.dy))
          : path.lineTo(o.dx, o.dy);
    }
    if (path != null) canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(_Trace old) => old.v != v || old.color != color;
}

/// Every pending detected effort, shown or hidden, and each check's result,
/// and the times of day learned from "Not a workout". The in-app readout for
/// tuning the thresholds on the phone: nothing here leaves it.
class HsSuggestionWhyScreen extends StatefulWidget {
  const HsSuggestionWhyScreen({
    super.key,
    required this.placed,
    this.onReview,
    this.reload,
  });
  final List<HsPlaced> placed;
  final Future<void> Function(HsPlaced p)? onReview;
  final Future<List<HsPlaced>> Function()? reload;

  @override
  State<HsSuggestionWhyScreen> createState() => _HsSuggestionWhyScreenState();
}

class _HsSuggestionWhyScreenState extends State<HsSuggestionWhyScreen> {
  late List<HsPlaced> _placed = widget.placed;
  List<HsLearnedTime>? _learned;

  @override
  void initState() {
    super.initState();
    _loadLearned();
  }

  Future<void> _loadLearned() async {
    List<HsLearnedTime> l;
    try {
      l = await hsLearned();
    } catch (_) {
      l = const [];
    }
    if (mounted) setState(() => _learned = l);
  }

  Future<void> _refresh() async {
    await _loadLearned();
    final r = widget.reload;
    if (r == null) return;
    try {
      final placed = await r();
      if (mounted) setState(() => _placed = placed);
    } catch (_) {}
  }

  Future<void> _forget(HsLearnedTime t) async {
    await hsForgetLearned(t);
    await _refresh();
  }

  Future<void> _review(HsPlaced s) async {
    await widget.onReview?.call(s);
    await _refresh();
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final learned = _learned;
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(S.x4, 0, S.x4, S.x10),
          children: [
            const NavBar('Why shown or hidden'),
            Text(
              'Each effort the band flagged in the last week, and the four '
              'checks it was scored on. Strong (${kSugStrongScore.toStringAsFixed(1)}+ of 4) '
              'shows as a card, ${kSugModerateScore.toStringAsFixed(1)}+ as a "Maybe", '
              'at most $kSugPerDay a day for ${kSugExpiry.inHours} h. '
              'Worked out on this phone only.',
              style: F.cap.copyWith(color: p.ink3),
            ),
            const SizedBox(height: S.x4),
            Text(
              'TIMES YOU MARKED NOT A WORKOUT',
              style: F.over.copyWith(color: p.ink3),
            ),
            const SizedBox(height: S.x2),
            if (learned != null && learned.isEmpty)
              Text(
                'None yet. "Not a workout" near the same time on '
                '$kSugRoutineMinDays different days stops those notifying.',
                style: F.cap.copyWith(color: p.ink2),
              ),
            for (final t in learned ?? const <HsLearnedTime>[]) ...[
              Surface(
                pad: const EdgeInsets.fromLTRB(S.x4, S.x2, S.x2, S.x2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Around ${hsClock(t.minute)} · '
                        '${t.from.map((d) => d.day).toSet().length} days',
                        style: F.body.copyWith(color: p.ink),
                      ),
                    ),
                    Pressable(
                      onTap: () => _forget(t),
                      semanticLabel: 'Remove ${hsClock(t.minute)}',
                      child: Padding(
                        padding: const EdgeInsets.all(S.x3),
                        child: Text(
                          'Remove',
                          style: F.textButton.copyWith(color: p.on(C.red)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: S.x2),
            ],
            const SizedBox(height: S.x4),
            if (_placed.isEmpty)
              Text(
                'Nothing flagged in the last week.',
                style: F.body.copyWith(color: p.ink2),
              ),
            for (final s in _placed) ...[
              _WhyRow(
                s,
                onReview:
                    widget.onReview == null ||
                        s.verdict.facts.suggestion == null
                    ? null
                    : () => _review(s),
              ),
              const SizedBox(height: S.x3),
            ],
          ],
        ),
      ),
    );
  }
}

class _WhyRow extends StatelessWidget {
  const _WhyRow(this.s, {this.onReview});
  final HsPlaced s;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final f = s.verdict.facts;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_weekdays[f.start.weekday - 1]} ${_hm(f.start)} · ${f.minutes} min',
                  style: F.body.copyWith(color: p.ink),
                ),
              ),
              if (f.read)
                Text(
                  '${s.verdict.score.toStringAsFixed(1)} / 4',
                  style: F.over.copyWith(color: p.ink3),
                ),
            ],
          ),
          const SizedBox(height: S.x1),
          Text(hsHiddenWhy(s), style: F.cap.copyWith(color: p.ink2)),
          if (f.read) ...[
            const SizedBox(height: S.x2),
            for (final k in s.verdict.checks)
              Padding(
                padding: const EdgeInsets.only(top: S.x1),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    KitIcon(
                      k.credit >= 1
                          ? LucideIcons.circleCheck
                          : k.credit > 0
                          ? LucideIcons.circleDot
                          : LucideIcons.circleX,
                      size: 14,
                      color: k.credit >= 1 ? p.on(C.green) : p.ink3,
                    ),
                    const SizedBox(width: S.x2),
                    Expanded(
                      child: Text(
                        '${k.label}: ${k.seen}',
                        style: F.cap.copyWith(color: p.ink2),
                      ),
                    ),
                  ],
                ),
              ),
          ] else
            Text(
              'Heart rate not read: too old to ask about.',
              style: F.cap.copyWith(color: p.ink3),
            ),
          if (onReview != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Pressable(
                onTap: onReview,
                child: Padding(
                  padding: const EdgeInsets.only(top: S.x3, bottom: S.x1),
                  child: Text(
                    'Review anyway',
                    style: F.textButton.copyWith(color: p.on(C.purple)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
