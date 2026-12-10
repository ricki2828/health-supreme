// Last night's signal coverage and how steady the sleep midpoint has been.
library;

import 'package:flutter/material.dart';

import '../ui2/theme.dart';
import 'sleep_model.dart';
import 'today_section.dart';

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
  const HsSleepCard({super.key, required this.model, this.detail = false});
  final HsSleepModel model;

  /// On the Sleep tab: each night's midpoint, with the earliest and latest.
  final bool detail;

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
                decoration: BoxDecoration(color: t.surface, borderRadius: R.rLg, boxShadow: kLedgerShadowCard),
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
                    const SizedBox(height: S.x2),
                    Text(
                      spread == null
                          ? 'Midpoint spread: needs $kHsMinSpreadNights good nights'
                          : 'Midpoint spread: ${_span(spread.spreadMin)}',
                      style: t.label.copyWith(color: t.ink),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      );
}
