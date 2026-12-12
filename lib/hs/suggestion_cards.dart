// Detected efforts on the Activity tab (H2): a strong one is a card with its
// heart-rate trace and evidence, a moderate one a quiet "Maybe" line, weak
// ones hidden behind a count. Copy stays tentative: it never says "you did".
// "Not a workout" hides it at once, teaches a time-of-day filter, and leaves
// 4 s to undo both before the suggestion is discarded.
library;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../ui2/activity/catalogue.dart' show activityByName;
import '../ui2/ui2.dart';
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
  });

  /// Every pending detected workout, shown or hidden.
  final List<HsPlaced> placed;

  /// "Label sport" / the Maybe's tick: review this one.
  final void Function(String id) onLabel;

  /// "Not a workout", once its undo has run out.
  final Future<void> Function(String id) onDiscard;

  @override
  State<HsSuggestionSection> createState() => _HsSuggestionSectionState();
}

class _HsSuggestionSectionState extends State<HsSuggestionSection> {
  /// Dismissed here, waiting out the undo.
  final Set<String> _gone = {};

  Future<void> _notAWorkout(HsPlaced p) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _gone.add(p.id));
    final minute = await hsLearnRoutine(p.verdict.facts.start);
    if (messenger == null) {
      await widget.onDiscard(p.id);
      return;
    }
    final reason = await messenger
        .showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 4),
            // With an action a SnackBar stays until tapped by default; the
            // undo window must close on its own.
            persist: false,
            content: Text(
              'Not a workout. Similar efforts around '
              '${_hm(p.verdict.facts.start)} will not be flagged.',
            ),
            action: SnackBarAction(label: 'Undo', onPressed: () {}),
          ),
        )
        .closed;
    if (reason == SnackBarClosedReason.action) {
      await hsForgetRoutine(minute);
      if (mounted) setState(() => _gone.remove(p.id));
    } else {
      await widget.onDiscard(p.id);
    }
  }

  void _why(BuildContext c) => Navigator.of(c).push(
    MaterialPageRoute<void>(
      builder: (_) => HsSuggestionWhyScreen(placed: widget.placed),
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
          s.verdict.tier == HsTier.strong
              ? _StrongCard(
                  s,
                  onLabel: () => widget.onLabel(s.id),
                  onNo: () => _notAWorkout(s),
                )
              : _MaybeRow(
                  s,
                  onLabel: () => widget.onLabel(s.id),
                  onNo: () => _notAWorkout(s),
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
                    hidden == 0
                        ? 'Why these were shown'
                        : '$hidden weak ${hidden == 1 ? 'signal' : 'signals'} hidden',
                    style: F.cap.copyWith(color: p.ink3),
                  ),
                ),
                Icon(LucideIcons.chevronRight, size: 16, color: p.ink3),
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
              child: Icon(LucideIcons.check, size: 18, color: p.on(C.purple)),
            ),
          ),
          Pressable(
            onTap: onNo,
            semanticLabel: 'Not a workout',
            child: SizedBox(
              width: S.tap,
              height: S.tap,
              child: Icon(LucideIcons.x, size: 18, color: p.ink3),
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

/// Every pending detected effort, shown or hidden, and each check's result.
/// The in-app readout for tuning the thresholds on the phone: nothing here
/// leaves it.
class HsSuggestionWhyScreen extends StatelessWidget {
  const HsSuggestionWhyScreen({super.key, required this.placed});
  final List<HsPlaced> placed;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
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
            if (placed.isEmpty)
              Text(
                'Nothing flagged in the last week.',
                style: F.body.copyWith(color: p.ink2),
              ),
            for (final s in placed) ...[
              _WhyRow(s),
              const SizedBox(height: S.x3),
            ],
          ],
        ),
      ),
    );
  }
}

class _WhyRow extends StatelessWidget {
  const _WhyRow(this.s);
  final HsPlaced s;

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
              Text(
                '${s.verdict.score.toStringAsFixed(1)} / 4',
                style: F.over.copyWith(color: p.ink3),
              ),
            ],
          ),
          const SizedBox(height: S.x1),
          Text(hsHiddenWhy(s), style: F.cap.copyWith(color: p.ink2)),
          const SizedBox(height: S.x2),
          for (final k in s.verdict.checks)
            Padding(
              padding: const EdgeInsets.only(top: S.x1),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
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
        ],
      ),
    );
  }
}
