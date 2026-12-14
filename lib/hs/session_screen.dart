// One session in detail: timeline, quarters (hockey), zones, comparison.
library;

import 'package:flutter/material.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../ui2/theme.dart';
import 'caps_text.dart';
import 'match.dart';
import 'route.dart';
import 'session_detail.dart';
import 'timeline.dart';
import 'today_section.dart';

const _lilac = Color(0xFFDFD6FA), _dark = Color(0xFF13101D);
// The Ledger zone ramp (docs/design/ledger-spec.md v2, light: Z3 is #BE8500): every app, every sport.
const _zones = [
  Color(0xFF2F6DB5),
  Color(0xFF2E9E5B),
  Color(0xFFBE8500),
  Color(0xFFE86A1C),
  Color(0xFFD6283B),
];

String _hhmm(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String _title(String kind) => '${kind[0].toUpperCase()}${kind.substring(1)}';

class HsSessionScreen extends StatefulWidget {
  const HsSessionScreen({super.key, required this.load, this.share});

  /// [onScreen] says whether this screen is still the one being looked at.
  final Future<HsSessionDetail?> Function(bool Function() onScreen) load;

  /// Forget a refused watch route, so loading asks again.
  final Future<void> Function(HsSessionDetail)? share;

  @override
  State<HsSessionScreen> createState() => _HsSessionScreenState();
}

class _HsSessionScreenState extends State<HsSessionScreen> {
  late Future<HsSessionDetail?> _detail = _load();

  Future<HsSessionDetail?> _load() =>
      widget.load(() => mounted && (ModalRoute.of(context)?.isCurrent ?? true));

  bool _sharing = false;

  Future<void> _share(HsSessionDetail d) async {
    if (_sharing) return; // a second tap would load over the first's question
    _sharing = true;
    try {
      await widget.share!(d);
      if (!mounted) return;
      final next = _load();
      setState(() {
        _detail = next;
      });
      await next;
    } catch (_) {
      // The refusal stands; the button is still there.
    } finally {
      _sharing = false;
    }
  }

  @override
  Widget build(BuildContext c) {
    final t = hsOverlayTheme(c);
    return Scaffold(
      appBar: AppBar(title: const CapsText('Session')),
      body: FutureBuilder(
        future: _detail,
        builder: (c, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final d = snap.data;
          if (d == null) {
            return Center(
              child: Text('Could not read this session.', style: t.label),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(S.x4),
            children: _sections(t, d),
          );
        },
      ),
    );
  }

  List<Widget> _sections(OverlayTheme t, HsSessionDetail d) => [
    Text(
      '${hsShortDay(d.start)} · ${_hhmm(d.start)}-${_hhmm(d.end)}',
      style: t.label,
    ),
    Text(_title(d.kind), style: t.title),
    if (d.fromWatch)
      Text(
        'Imported from another app or watch. Strain is only worked out for strap sessions.',
        style: t.label,
      ),
    const SizedBox(height: S.x3),
    Container(
      padding: const EdgeInsets.all(S.x4),
      decoration: BoxDecoration(
        color: _lilac,
        borderRadius: R.rLg,
        boxShadow: P.of(context).cardEdge,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (d.verdict case final verdict?) ...[
            Text(verdict, style: t.title.copyWith(color: _dark)),
            const SizedBox(height: S.x2),
          ],
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: S.x4,
            children: [
              if (!d.fromWatch)
                _hero(
                  t,
                  d.figures.strain?.toStringAsFixed(1) ?? '—',
                  'strain (0-21)',
                  48,
                ),
              _hero(
                t,
                '${d.end.difference(d.start).inMinutes} min',
                'recorded',
                24,
              ),
            ],
          ),
        ],
      ),
    ),
    if (d.figures.curve.isEmpty) ...[
      const SizedBox(height: S.x4),
      Text(
        d.watchHrDenied
            ? 'Reading heart rate is not allowed. You can allow it for this app in Health Connect.'
            : d.fromWatch
            ? 'No heart rate came with this workout.'
            : 'No heart rate is stored for this session.',
        style: t.label,
      ),
      if (d.move case final m?) ..._gps(t, d, m),
    ] else ...[
      _head(t, d.match == null ? 'HEART RATE' : 'SESSION TIMELINE (ESTIMATED)'),
      _card(t, [
        SizedBox(
          height: 120,
          width: double.infinity,
          child: CustomPaint(painter: _Trace(d, t.hair, t.ink)),
        ),
        if (d.match case final m?) ...[
          const SizedBox(height: S.x2),
          Text(
            'Q1 from ${_hhmm(DateTime.fromMillisecondsSinceEpoch(m.quarters.first.start * 1000))}, '
            'estimated from heart rate.',
            style: t.label,
          ),
        ] else if (d.kind == 'hockey') ...[
          const SizedBox(height: S.x2),
          Text(
            !d.fullHr && d.fromWatch
                ? 'Quarters need nearly all the heart rate, and the import does not have all of it.'
                : !d.fullHr
                ? 'Quarters need nearly all the heart rate, and some is missing: the phone keeps it '
                      'for a few days only, or the strap had a gap.'
                : d.tooLong
                ? 'Too long to look for quarters (over 4 hours).'
                : 'No four quarters stand out in the heart rate.',
            style: t.label,
          ),
        ],
      ]),
      if (d.match != null) ...[
        _head(t, 'PER QUARTER'),
        _card(t, [
          _quarterRow(t, 'Average HR', [
            for (final q in d.quarters) '${q.avg ?? '—'}',
          ]),
          _quarterRow(t, 'Peak HR', [
            for (final q in d.quarters) '${q.peak ?? '—'}',
          ]),
          _quarterRow(t, 'Zone 4-5 min', [
            for (final q in d.quarters)
              q.z45Sec == null ? '—' : '${(q.z45Sec! / 60).round()}',
          ]),
          if (d.match!.recoveryBpm case final r?) ...[
            const SizedBox(height: S.x2),
            Text(
              'Heart rate fell $r bpm in the breaks, on average.',
              style: t.label,
            ),
          ],
          if (d.quarterMoves.isEmpty) ...[
            const SizedBox(height: S.x2),
            Text('Sprints and distance need a GPS route.', style: t.label),
          ] else ...[
            const SizedBox(height: S.x2),
            _quarterRow(t, 'Distance km', [
              for (final m in d.quarterMoves) _km(m),
            ]),
            _quarterRow(t, 'Sprints', [
              for (final m in d.quarterMoves)
                m.coveredMs == 0 ? '—' : '${m.sprints}',
            ]),
          ],
        ]),
      ],
      if (d.move case final m?) ..._gps(t, d, m),
      _head(t, 'HEART RATE ZONES'),
      _card(t, [
        _zoneBar(t, d.figures.zoneMin),
        const SizedBox(height: S.x2),
        Text(
          'Peak ${d.figures.peak ?? '—'} · average ${d.figures.avg ?? '—'}',
          style: t.label,
        ),
        if (!d.figures.comparable && d.figures.coveragePct != null)
          Text(
            'Heart rate covers ${d.figures.coveragePct}% of the session.',
            style: t.label,
          ),
      ]),
    ],
    if (d.routeDeclined) ...[
      const SizedBox(height: S.x3),
      Text('The watch route was not shared.', style: t.label),
      if (widget.share != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => _share(d),
            child: const Text('Share the watch route'),
          ),
        ),
    ],
    _head(t, switch (d.earlier.length) {
      0 => 'VS EARLIER ${d.kind.toUpperCase()} SESSIONS',
      1 => 'VS YOUR LAST ${d.kind.toUpperCase()} SESSION',
      final n => 'VS YOUR LAST $n ${d.kind.toUpperCase()} SESSIONS',
    }),
    _card(t, [
      if (d.compared.isEmpty)
        Text('Nothing earlier to compare with yet.', style: t.label)
      else
        Wrap(
          spacing: S.x2,
          runSpacing: S.x2,
          children: [
            for (final c in d.compared)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: S.x3,
                  vertical: S.x2,
                ),
                decoration: BoxDecoration(
                  color: t.surfaceSunken,
                  borderRadius: R.rLg,
                ),
                child: Text(c, style: t.label.copyWith(color: t.ink)),
              ),
          ],
        ),
    ]),
  ];

  String _km(HsMove m) =>
      m.coveredMs == 0 ? '—' : (m.metres / 1000).toStringAsFixed(1);

  List<Widget> _gps(OverlayTheme t, HsSessionDetail d, HsMove m) {
    final share = (100 * m.coveredMs / d.end.difference(d.start).inMilliseconds)
        .round();
    return [
      _head(t, 'FROM GPS'),
      _card(t, [
        if (m.coveredMs == 0)
          Text('The route was too rough to use.', style: t.label)
        else ...[
          Text(
            '${_km(m)} km · ${m.sprints} ${m.sprints == 1 ? 'sprint' : 'sprints'} · '
            'top ${(m.topMps * 3.6).toStringAsFixed(1)} km/h',
            style: t.title,
          ),
          Text(
            'A sprint is about 3 seconds at ${(kHsSprintMps * 3.6).toStringAsFixed(1)} km/h or faster. '
            'GPS figures are approximate${d.quarterMoves.isEmpty ? '' : ', and quarters may not add up to the total'}.',
            style: t.label,
          ),
          if (share < 90)
            Text('The route covers $share% of the session.', style: t.label),
          if (m.sparse)
            Text(
              'This route has few GPS points, so short sprints are missed.',
              style: t.label,
            ),
        ],
      ]),
    ];
  }

  Widget _hero(OverlayTheme t, String value, String label, double size) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: t.number.copyWith(fontSize: size, color: _dark),
          ),
          Text(label, style: t.label.copyWith(color: _dark)),
        ],
      );

  Widget _head(OverlayTheme t, String text) => Padding(
    padding: const EdgeInsets.only(top: S.x4, bottom: S.x2),
    child: Text(text, style: t.label.copyWith(letterSpacing: 1.5)),
  );

  Widget _card(OverlayTheme t, List<Widget> children) => Container(
    padding: const EdgeInsets.all(S.x4),
    decoration: BoxDecoration(
      color: t.surface,
      borderRadius: R.rLg,
      boxShadow: P.of(context).cardEdge,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );

  Widget _quarterRow(OverlayTheme t, String name, List<String> values) =>
      Padding(
        padding: const EdgeInsets.only(bottom: S.x2),
        child: Row(
          children: [
            Expanded(flex: 3, child: Text(name, style: t.label)),
            for (final v in values)
              Expanded(
                child: Text(
                  v,
                  textAlign: TextAlign.right,
                  style: t.number.copyWith(fontSize: 22, color: t.ink),
                ),
              ),
          ],
        ),
      );

  Widget _zoneBar(OverlayTheme t, List<double>? z) {
    if (z == null)
      return Text('Zones are not available for this session.', style: t.label);
    if (z.every((v) => v == 0))
      return Text('All below zone 1.', style: t.label);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: R.rLg,
          child: SizedBox(
            height: 16,
            // Stretched: a bare ColoredBox has no height of its own.
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < 5; i++)
                  if (z[i] > 0)
                    Expanded(
                      flex: (z[i] * 10).round().clamp(1, 1000000),
                      child: ColoredBox(color: _zones[i]),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: S.x2),
        Text(
          [for (var i = 0; i < 5; i++) 'Z${i + 1} ${z[i].round()}m'].join('  '),
          style: t.label,
        ),
      ],
    );
  }
}

/// Heart rate over the session, quarters shaded. Gaps stay gaps.
class _Trace extends CustomPainter {
  _Trace(this.d, this.shade, this.line);
  final HsSessionDetail d;
  final Color shade, line;

  @override
  void paint(Canvas canvas, Size size) {
    final from = d.start.millisecondsSinceEpoch ~/ 1000,
        to = d.end.millisecondsSinceEpoch ~/ 1000;
    var lo = 255, hi = 0;
    final curve = d.figures.curve;
    for (final b in curve) {
      if (b.hr < lo) lo = b.hr;
      if (b.hr > hi) hi = b.hr;
    }
    double x(int sec) => (sec - from) / (to - from) * size.width;
    double y(num hr) =>
        size.height -
        4 -
        (hr - lo) / (hi == lo ? 1 : hi - lo) * (size.height - 8);
    for (final q in d.match?.quarters ?? const <HsPeriod>[]) {
      canvas.drawRect(
        Rect.fromLTRB(x(q.start), 0, x(q.end), size.height),
        Paint()..color = shade,
      );
    }
    // One point a minute; a missing minute breaks the line.
    final path = Path();
    var last = -1 << 30;
    for (final b in curve) {
      final p = Offset(x(b.sec + 30).clamp(0, size.width), y(b.hr));
      b.sec - last <= 60 ? path.lineTo(p.dx, p.dy) : path.moveTo(p.dx, p.dy);
      last = b.sec;
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_Trace old) => old.d != d;
}
