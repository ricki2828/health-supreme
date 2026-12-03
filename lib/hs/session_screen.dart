// One session in detail: timeline, quarters (hockey), zones, comparison.
library;

import 'package:flutter/material.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../ui2/theme.dart';
import 'match.dart';
import 'session_detail.dart';
import 'today_section.dart';

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _lilac = Color(0xFFDDD4F3), _dark = Color(0xFF0B0D11), _line = Color(0xFFF2B8C6);
const _zones = [Color(0xFF707E96), Color(0xFF7FC8A9), Color(0xFFF3D98B), Color(0xFFF2B8C6), Color(0xFFE07A8E)];

String _hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String _title(String kind) => '${kind[0].toUpperCase()}${kind.substring(1)}';

class HsSessionScreen extends StatefulWidget {
  const HsSessionScreen({super.key, required this.load});
  final Future<HsSessionDetail?> Function() load;

  @override
  State<HsSessionScreen> createState() => _HsSessionScreenState();
}

class _HsSessionScreenState extends State<HsSessionScreen> {
  late final Future<HsSessionDetail?> _detail = widget.load();

  @override
  Widget build(BuildContext c) {
    final t = hsOverlayTheme(c);
    return Scaffold(
      appBar: AppBar(title: const Text('Session')),
      body: FutureBuilder(
        future: _detail,
        builder: (c, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final d = snap.data;
          if (d == null) {
            return Center(child: Text('Could not read this session.', style: t.label));
          }
          return ListView(padding: const EdgeInsets.all(S.x4), children: _sections(t, d));
        },
      ),
    );
  }

  List<Widget> _sections(OverlayTheme t, HsSessionDetail d) => [
        Text('${_days[d.start.weekday - 1]} ${d.start.day} ${_months[d.start.month - 1]} · '
            '${_hhmm(d.start)}-${_hhmm(d.end)}', style: t.label),
        Text(_title(d.kind), style: t.title),
        const SizedBox(height: S.x3),
        Container(
          padding: const EdgeInsets.all(S.x4),
          decoration: const BoxDecoration(color: _lilac, borderRadius: R.rLg),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: S.x4,
            children: [
              _hero(t, d.strain?.toStringAsFixed(1) ?? '—', 'strain (0-21)', 48),
              _hero(t, '${d.end.difference(d.start).inMinutes} min', 'recorded', 24),
            ],
          ),
        ),
        if (d.beats.isEmpty) ...[
          const SizedBox(height: S.x4),
          Text('No heart rate is stored for this session.', style: t.label),
        ] else ...[
          _head(t, d.match == null ? 'HEART RATE' : 'SESSION TIMELINE (INFERRED)'),
          _card(t, [
            SizedBox(height: 120, width: double.infinity, child: CustomPaint(painter: _Trace(d, t.hair))),
            if (d.match case final m?) ...[
              const SizedBox(height: S.x2),
              Text(
                  'Q1 looks to start at '
                  '${_hhmm(DateTime.fromMillisecondsSinceEpoch(m.quarters.first.start * 1000))}. '
                  'Worked out from heart rate, so check it against what you remember.',
                  style: t.label),
            ] else if (d.kind == 'hockey') ...[
              const SizedBox(height: S.x2),
              Text('No four quarters stand out in the heart rate.', style: t.label),
            ],
          ]),
          if (d.match != null) ...[
            _head(t, 'PER QUARTER'),
            _card(t, [
              _quarterRow(t, 'Average HR', [for (final q in d.quarters) '${q.avg ?? '—'}']),
              _quarterRow(t, 'Peak HR', [for (final q in d.quarters) '${q.peak ?? '—'}']),
              _quarterRow(t, 'Zone 4-5 min',
                  [for (final q in d.quarters) q.z45Sec == null ? '—' : '${(q.z45Sec! / 60).round()}']),
              if (d.match!.recoveryBpm case final r?) ...[
                const SizedBox(height: S.x2),
                Text('Heart rate fell $r bpm in the breaks, on average.', style: t.label),
              ],
              const SizedBox(height: S.x2),
              Text('Sprints and distance need a GPS route.', style: t.label),
            ]),
          ],
          _head(t, 'HEART RATE ZONES'),
          _card(t, [
            _zoneBar(t, d.stats),
            const SizedBox(height: S.x2),
            Text('Peak ${d.stats.peak ?? '—'} · average ${d.stats.avg ?? '—'}', style: t.label),
          ]),
        ],
        _head(t,
            'VS YOUR LAST ${d.earlier.length > 1 ? '${d.earlier.length} ${d.kind.toUpperCase()} SESSIONS' : '${d.kind.toUpperCase()} SESSION'}'),
        _card(t, [
          if (d.compared.isEmpty)
            Text('Nothing earlier to compare with yet.', style: t.label)
          else
            Wrap(spacing: S.x2, runSpacing: S.x2, children: [
              for (final c in d.compared)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: S.x3, vertical: S.x2),
                  decoration: BoxDecoration(color: t.surfaceSunken, borderRadius: R.rLg),
                  child: Text(c, style: t.label.copyWith(color: t.ink)),
                ),
            ]),
        ]),
      ];

  Widget _hero(OverlayTheme t, String value, String label, double size) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: t.number.copyWith(fontSize: size, color: _dark)),
          Text(label, style: t.label.copyWith(color: _dark)),
        ],
      );

  Widget _head(OverlayTheme t, String text) => Padding(
        padding: const EdgeInsets.only(top: S.x4, bottom: S.x2),
        child: Text(text, style: t.label.copyWith(letterSpacing: 1.5)),
      );

  Widget _card(OverlayTheme t, List<Widget> children) => Container(
        padding: const EdgeInsets.all(S.x4),
        decoration: BoxDecoration(color: t.surface, borderRadius: R.rLg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );

  Widget _quarterRow(OverlayTheme t, String name, List<String> values) => Padding(
        padding: const EdgeInsets.only(bottom: S.x2),
        child: Row(children: [
          Expanded(flex: 3, child: Text(name, style: t.label)),
          for (final v in values)
            Expanded(
              child: Text(v, textAlign: TextAlign.right, style: t.number.copyWith(fontSize: 22, color: t.ink)),
            ),
        ]),
      );

  Widget _zoneBar(OverlayTheme t, HsStats s) {
    final z = s.zoneSecs;
    if (z == null) return Text('Zones need your age in Profile.', style: t.label);
    if (z.every((v) => v == 0)) return Text('All below zone 1.', style: t.label);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: R.rLg,
          child: SizedBox(
            height: 16,
            // Stretched: a bare ColoredBox has no height of its own.
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < 5; i++)
                if (z[i] > 0) Expanded(flex: z[i], child: ColoredBox(color: _zones[i])),
            ]),
          ),
        ),
        const SizedBox(height: S.x2),
        Text([for (var i = 0; i < 5; i++) 'Z${i + 1} ${(z[i] / 60).round()}m'].join('  '), style: t.label),
      ],
    );
  }
}

/// Heart rate over the session, quarters shaded. Gaps stay gaps.
class _Trace extends CustomPainter {
  _Trace(this.d, this.shade);
  final HsSessionDetail d;
  final Color shade;

  @override
  void paint(Canvas canvas, Size size) {
    final from = d.start.millisecondsSinceEpoch ~/ 1000, to = d.end.millisecondsSinceEpoch ~/ 1000;
    var lo = 255, hi = 0;
    for (final b in d.beats) {
      if (b.hr < lo) lo = b.hr;
      if (b.hr > hi) hi = b.hr;
    }
    double x(int sec) => (sec - from) / (to - from) * size.width;
    double y(num hr) => size.height - 4 - (hr - lo) / (hi == lo ? 1 : hi - lo) * (size.height - 8);
    for (final q in d.match?.quarters ?? const <HsPeriod>[]) {
      canvas.drawRect(Rect.fromLTRB(x(q.start), 0, x(q.end), size.height), Paint()..color = shade);
    }
    // One point per 30 s of readings.
    final path = Path();
    var bucket = -1, sum = 0, n = 0, last = -2;
    void emit() {
      if (n == 0) return;
      final p = Offset(x(from + bucket * 30 + 15).clamp(0, size.width), y(sum / n));
      last == bucket - 1 ? path.lineTo(p.dx, p.dy) : path.moveTo(p.dx, p.dy);
      last = bucket;
    }

    for (final b in d.beats) {
      final i = (b.sec - from) ~/ 30;
      if (i != bucket) {
        emit();
        bucket = i;
        sum = 0;
        n = 0;
      }
      sum += b.hr;
      n++;
    }
    emit();
    canvas.drawPath(
      path,
      Paint()
        ..color = _line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_Trace old) => old.d != d;
}
