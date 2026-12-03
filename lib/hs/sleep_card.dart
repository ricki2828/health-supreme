// Last night's signal coverage and how steady the sleep midpoint has been.
library;

import 'package:flutter/material.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../ui2/theme.dart';
import 'daybook_screen.dart';
import 'sleep_model.dart';
import 'today_section.dart';

String _clock(int min) => '${(min ~/ 60).toString().padLeft(2, '0')}:${(min % 60).toString().padLeft(2, '0')}';

String _span(int min) => min < 60 ? '${min}m' : '${min ~/ 60}h ${min % 60}m';

class HsSleepSection extends StatelessWidget {
  const HsSleepSection({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: HsSleepModel.instance,
        builder: (c, model, _) => model == null
            ? const SizedBox.shrink()
            : Padding(padding: const EdgeInsets.only(top: S.x3), child: HsSleepCard(model: model)),
      );
}

class HsSleepCard extends StatefulWidget {
  const HsSleepCard({super.key, required this.model});
  final HsSleepModel model;

  @override
  State<HsSleepCard> createState() => _HsSleepCardState();
}

class _HsSleepCardState extends State<HsSleepCard> {
  @override
  void initState() {
    super.initState();
    widget.model.load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.model,
        builder: (c, _) {
          final t = hsOverlayTheme(c);
          final nights = widget.model.nights;
          final coverage = nights.isEmpty ? null : nights.last.coveragePct;
          final low = coverage != null && nights.last.low;
          final mids = widget.model.mids;
          final spread = mids.length < kHsMinSpreadNights ? null : hsClockSpread(mids.values.toList());
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(S.x4),
                decoration: BoxDecoration(color: t.surface, borderRadius: R.rLg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Sleep signal', style: t.title),
                    Text(
                      coverage == null ? '—' : '${coverage.round()}%',
                      style: t.number.copyWith(fontSize: 40, color: low ? t.habitMid : t.ink),
                    ),
                    Text(
                      coverage == null
                          ? 'No settled night for today yet'
                          : low
                              ? (coverage < kHsLowCoverage
                                  ? 'Low: much of last night had no heart rate'
                                  : 'Low: too short a night to count')
                              : 'Of last night had heart rate',
                      style: t.label,
                    ),
                    const SizedBox(height: S.x4),
                    Text(
                      spread == null
                          ? 'Midpoint spread: —'
                          : 'Midpoint spread: ${_span(spread.spreadMin)}',
                      style: t.label.copyWith(color: t.ink),
                    ),
                    const SizedBox(height: S.x2),
                    _strip(t, nights, mids, spread),
                    const SizedBox(height: S.x2),
                    Text(
                      spread == null
                          ? 'Needs $kHsMinSpreadNights good nights of the last $kHsSleepNights'
                          : 'Earliest ${_clock(spread.startMin)}, latest '
                              '${_clock((spread.startMin + spread.spreadMin) % 1440)}',
                      style: t.label,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: S.x3),
              OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: t.ink),
                onPressed: () => Navigator.of(c)
                    .push(MaterialPageRoute<void>(builder: (_) => const HsDaybookScreen())),
                child: const Text('Daybook'),
              ),
            ],
          );
        },
      );

  /// One column a night; earlier midpoints sit higher.
  Widget _strip(OverlayTheme t, List<HsNight> nights, Map<String, int> mids,
      ({int spreadMin, int startMin})? spread) {
    const letters = 'MTWTFSS';
    return Row(
      children: [
        for (final n in nights)
          Expanded(
            child: Column(
              children: [
                SizedBox(
                  height: 56,
                  // No dot for a night that is not compared.
                  child: spread == null || !mids.containsKey(n.day)
                      ? null
                      : Align(
                          alignment: Alignment(0, _y(mids[n.day], spread)),
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(shape: BoxShape.circle, color: t.accent),
                          ),
                        ),
                ),
                Text(letters[(DateTime.parse(n.day).weekday - 1) % 7], style: t.label),
              ],
            ),
          ),
      ],
    );
  }

  /// Two hours of spread (or the spread itself, if wider) fills the height.
  static double _y(int? mid, ({int spreadMin, int startMin})? spread) {
    if (mid == null || spread == null) return 0;
    final offset = (mid - spread.startMin) % 1440 - spread.spreadMin / 2;
    final half = spread.spreadMin > 120 ? spread.spreadMin / 2 : 60;
    return (offset / half).clamp(-1.0, 1.0);
  }
}
