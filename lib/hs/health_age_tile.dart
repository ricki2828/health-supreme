// The hub's own Health Age tile (level first, trend second), on the shared
// controller. The vendored tile is left alone so Run Supreme does not change.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import '../theme/supreme_theme.dart';
import '../ui2/theme.dart' show Motion, P, motion;

const _ink = Color(0xFF13101D), _lilac = Color(0xFFEFEAFF);
const _cyan = Color(0xFF12799F), _amber = Color(0xFFBE8500);
const _self = Color(0xFF7A5FD6), _slate = Color(0xFF565C6B);

TextStyle _text(double size, [FontWeight w = FontWeight.w500, Color c = _ink]) =>
    TextStyle(fontSize: size, fontWeight: w, color: c, height: 1.3);

String _signed(double v) {
  final r = (v * 10).round() / 10;
  final s = r.abs().toStringAsFixed(1);
  return r < 0 ? '−$s y' : (r > 0 ? '+$s y' : '$s y');
}

String factorName(String key) => switch (key) {
      'vo2' => 'Fitness (VO2)',
      'z13' => 'Easy and steady running',
      'z45' => 'Hard running',
      'alcohol' => 'Alcohol',
      'sleep' => 'Enough sleep',
      'food' => 'Ate healthy',
      'rhr' => 'Resting heart rate',
      'hrv' => 'Heart rate variability',
      'sleep_dur' => 'Sleep length',
      'sleep_reg' => 'Sleep regularity',
      'steps' => 'Steps',
      'strength' => 'Strength training',
      _ => 'Other',
    };

/// The shared wording says a "recent" VO2 is needed, but an old one still
/// counts (marked estimated): this is only missing when none was ever sent.
String hsNeedText(String why) => why == 'need_vo2'
    ? 'A fitness (VO2) estimate from a run or a Cooper test'
    : HealthAgeTile.needText(why);

/// Entry in the sources map holding the VO2 figure's date (not a factor key).
const String kHsVo2AsOf = 'vo2_as_of';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// 'from 27 Sep', with the year when it is not the year the number was
/// computed. Null when the server sent no date.
String? hsVo2From(String? asOf, DateTime? computedOn) {
  final d = DateTime.tryParse(asOf ?? '');
  if (d == null) return null;
  final year = computedOn != null && computedOn.year != d.year ? ' ${d.year}' : '';
  return 'from ${d.day} ${_months[d.month - 1]}$year';
}

/// 'as of 23 Nov', with the year when it is not this year. The number outlives
/// the day it was computed on, so it says which day that was.
String? hsAsOf(DateTime? computedOn) {
  if (computedOn == null) return null;
  final d = computedOn.isUtc ? computedOn.toLocal() : computedOn;
  final year = clock.now().year != d.year ? ' ${d.year}' : '';
  return 'as of ${d.day} ${_months[d.month - 1]}$year';
}

/// Where a factor's value came from. [source] is the server's
/// `measured | self | estimate`. Unknown means no chip: never a guess.
({String label, Color dot})? factorChip(FactorStatus status, String? source) {
  if (status == FactorStatus.missing) return (label: 'missing', dot: _slate);
  return switch (source) {
    'measured' => (label: 'measured', dot: _cyan),
    'self' => (label: 'self', dot: _self),
    'estimate' => (label: 'estimated', dot: _amber),
    _ => null,
  };
}

class HsHealthAgeTile extends StatelessWidget {
  const HsHealthAgeTile({super.key, required this.controller, this.sources = const {}});
  final OverlayController controller;

  /// Factor key to source, from the last server reply.
  final Map<String, String> sources;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          if (!controller.visible) return const SizedBox.shrink();
          final snap = controller.snapshot!;
          final h = snap.healthAge;
          return Container(
            key: const ValueKey('hs-health-age-tile'),
            width: double.infinity,
            padding: const EdgeInsets.all(SupremeShapes.heroPad),
            decoration: BoxDecoration(
                color: P.of(context).card, borderRadius: BorderRadius.circular(20), boxShadow: P.of(context).cardEdge),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('HEALTH AGE', style: _text(12, FontWeight.w700).copyWith(letterSpacing: 1)),
                const SizedBox(height: 4),
                ...(h == null || !h.hasNumber) ? _empty(snap.why) : _number(context, h),
                const SizedBox(height: 12),
                Text(HealthAgeTile.disclaimer, style: _text(12)),
              ],
            ),
          );
        },
      );

  List<Widget> _empty(List<String> why) => [
        Text('Not enough yet', style: _text(22, FontWeight.w800)),
        const SizedBox(height: 8),
        Text('Still needed:', style: _text(13, FontWeight.w700)),
        for (final w in why.isEmpty ? const ['other'] : why)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('•  ${hsNeedText(w)}', style: _text(14)),
          ),
      ];

  List<Widget> _number(BuildContext context, HealthAge h) {
    final value = h.value, offset = h.offsetY, change = h.changeVs28d;
    final hero = _text(44, FontWeight.w800).copyWith(fontFamily: 'Barlow Condensed', height: 1);
    final against = value != null
        ? [
            if (offset != null) _signed(offset),
            h.chronoAge == null ? 'vs your age' : 'vs your age ${h.chronoAge}',
          ].join(' ')
        : 'vs your age';
    return [
      HsRollNumber(
        key: ValueKey(value != null ? 'hs-health-age-number' : 'hs-health-age-offset'),
        value: value ?? offset!,
        format: value != null ? (v) => v.toStringAsFixed(1) : _signed,
        style: hero,
      ),
      const SizedBox(height: 2),
      Text(against, style: _text(15, FontWeight.w700)),
      if (hsAsOf(h.computedOn) case final asOf?) Text(asOf, style: _text(13)),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: Text(
              change == null ? 'Trend from week 4' : '${_signed(change)} in 28 days',
              style: _text(15, FontWeight.w700),
            ),
          ),
          if (h.factors.isNotEmpty)
            TextButton(
              key: const ValueKey('hs-why-button'),
              onPressed: () => showHsWhy(context, h, sources),
              style: TextButton.styleFrom(foregroundColor: _lilac, backgroundColor: _ink),
              child: const Text('Why this number'),
            ),
        ],
      ),
    ];
  }
}

/// A figure that counts to its new value once when it changes (stepping to
/// another day), calm ease-out, then rests as plain text. The first build and
/// reduced motion show the exact value at once.
class HsRollNumber extends StatelessWidget {
  const HsRollNumber({super.key, required this.value, required this.format, this.style});
  final double value;
  final String Function(double) format;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween<double>(end: value),
        duration: motion(context, Motion.slow),
        curve: Curves.easeOutCubic,
        builder: (_, v, _) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            format(v),
            style: style,
            semanticsLabel: format(value),
            maxLines: 1,
          ),
        ),
      );
}

/// How far the figure could be out, shown with the factors behind it.
String? hsRange(HealthAge h) {
  final value = h.value, offset = h.offsetY;
  if (value != null) return 'rough range ${(value - h.bandY).round()}-${(value + h.bandY).round()}';
  if (offset == null) return null;
  return 'rough range ${_signed(offset - h.bandY)} to ${_signed(offset + h.bandY)}';
}

Future<void> showHsWhy(BuildContext context, HealthAge h, Map<String, String> sources) {
  final p = P.of(context), surface = p.card2, ink = p.ink;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: surface,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Why this number', style: _text(18, FontWeight.w800, ink)),
            if (hsRange(h) case final range?) Text(range, style: _text(13, FontWeight.w500, ink)),
            const SizedBox(height: 12),
            for (final f in h.factors)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(factorName(f.key), style: _text(15, FontWeight.w500, ink)),
                          if (f.key == 'vo2' && f.status != FactorStatus.missing)
                            if (hsVo2From(sources[kHsVo2AsOf], h.computedOn) case final from?)
                              Text(from, style: _text(12, FontWeight.w500, p.ink3)),
                        ],
                      ),
                    ),
                    Text(
                      f.status == FactorStatus.missing ? '—' : _signed(f.years),
                      style: _text(15, FontWeight.w800, ink),
                    ),
                    const SizedBox(width: 10),
                    if (factorChip(f.status, sources[f.key]) case final chip?)
                      _Chip(chip)
                    else
                      const SizedBox(width: 104),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Text(HealthAgeTile.disclaimer, style: _text(12, FontWeight.w500, ink)),
          ],
        ),
      ),
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip(this.chip);
  final ({String label, Color dot}) chip;

  @override
  Widget build(BuildContext context) => Container(
        width: 104,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: P.of(context).card, borderRadius: BorderRadius.circular(10)),
        child: Row(
          children: [
            Container(width: 7, height: 7, decoration: BoxDecoration(color: chip.dot, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(chip.label, style: _text(12, FontWeight.w600, P.of(context).ink)),
          ],
        ),
      );
}
