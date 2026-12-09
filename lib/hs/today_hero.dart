// Today's one hero (Ledger spec, section 3): Health Age, sleep, recovery.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../ui2/theme.dart';
import 'health_age_tile.dart';
import 'overlay_host.dart';

const Color kHsHero = Color(0xFFDFD6FA);
const Color kHsHeroInk = Color(0xFF13101D);
const Color kHsHeroMuted = Color(0xFF4A4068);

/// A figure Today already has, as a slide. Never a made-up one.
typedef HsHeroFigure = ({String kicker, String value, String unit, String note, VoidCallback? onTap});

const _advance = Duration(seconds: 3), _resumeAfterTouch = Duration(seconds: 5);

class HsTodayHero extends StatefulWidget {
  const HsTodayHero({super.key, this.host, this.figures = const [], this.healthAge = true});
  final HsOverlayHost? host;

  /// False on a past day: the Health Age held is the current one, not that day's.
  final bool healthAge;
  final List<HsHeroFigure> figures;

  @override
  State<HsTodayHero> createState() => _HsTodayHeroState();
}

class _HsTodayHeroState extends State<HsTodayHero> with WidgetsBindingObserver {
  Timer? _timer;
  int _index = 0, _count = 0;
  bool _canTurn = false, _held = false;
  double _dragged = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  // Cancelled here, not only in build: no frames are drawn in the background.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _timer?.cancel();
    setState(() {});
  }

  /// No timer runs unless the hero can turn: build and this are the only
  /// starts, so a hidden tab or a covered route costs no wakeups.
  void _schedule([Duration after = _advance]) {
    _timer?.cancel();
    _timer = Timer(after, () {
      setState(() => _index = (_index + 1) % _count);
      _schedule();
    });
  }

  void _hold() {
    _held = true;
    _timer?.cancel();
  }

  void _release() {
    _held = false;
    if (_canTurn) _schedule(_resumeAfterTouch);
  }

  void _step(int by) => setState(() => _index = (_index + by) % _count);

  @override
  Widget build(BuildContext c) => ValueListenableBuilder(
        valueListenable: HsOverlayHost.instance,
        builder: (c, instance, _) {
          final h = widget.host ?? instance;
          if (h == null) return _hero(c, null);
          return ListenableBuilder(
            listenable: Listenable.merge([h, h.controller]),
            builder: (c, _) => _hero(c, h.loaded && h.controller.visible && widget.healthAge ? h : null),
          );
        },
      );

  Widget _hero(BuildContext c, HsOverlayHost? h) {
    final slides = <Widget>[
      if (h != null) HsHealthAgeTile(controller: h.controller, sources: h.factorSources, framed: false),
      for (final f in widget.figures) _Figure(f),
    ];
    final names = [if (h != null) 'Health Age', for (final f in widget.figures) f.kicker];
    // A slide arriving or leaving (Health Age loads late) starts over.
    if (slides.length != _count) _index = 0;
    _count = slides.length;
    if (_count == 0) {
      _canTurn = false;
      _timer?.cancel();
      return const SizedBox.shrink();
    }
    final reduce = MediaQuery.disableAnimationsOf(c);
    final life = WidgetsBinding.instance.lifecycleState;
    // Visibility.of: false in a tab the shell's IndexedStack is not showing.
    // All of these are read so that a change rebuilds the hero.
    final shown = Visibility.of(c);
    final ticking = TickerMode.valuesOf(c).enabled;
    final current = ModalRoute.of(c)?.isCurrent ?? true;
    final screenReader = MediaQuery.accessibleNavigationOf(c);
    _canTurn = _count > 1 &&
        !reduce &&
        !screenReader &&
        shown &&
        ticking &&
        current &&
        (life == null || life == AppLifecycleState.resumed);
    if (!_canTurn) {
      _timer?.cancel();
    } else if (!_held && !(_timer?.isActive ?? false)) {
      _schedule();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: S.x3),
      child: Listener(
        onPointerDown: (_) => _hold(),
        onPointerUp: (_) => _release(),
        onPointerCancel: (_) => _release(),
        child: GestureDetector(
          key: const ValueKey('hs-hero'),
          onHorizontalDragStart: (_) => _dragged = 0,
          onHorizontalDragUpdate: (d) => _dragged += d.delta.dx,
          onHorizontalDragEnd: (_) {
            if (_count > 1 && _dragged.abs() > 24) _step(_dragged < 0 ? 1 : -1);
          },
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(color: kHsHero, borderRadius: BorderRadius.circular(24), boxShadow: kLedgerShadowCard),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Every slide laid out, so the hero is as tall as the tallest
                // and nothing below it moves when it turns.
                Stack(children: [
                  for (var i = 0; i < _count; i++)
                    Visibility(
                      visible: i == _index,
                      maintainState: true,
                      maintainAnimation: true,
                      maintainSize: true,
                      child: AnimatedOpacity(
                        opacity: i == _index ? 1 : 0,
                        duration: reduce ? Duration.zero : const Duration(milliseconds: 270),
                        curve: const Cubic(0.22, 1, 0.36, 1),
                        child: SizedBox(width: double.infinity, child: slides[i]),
                      ),
                    ),
                ]),
                if (_count > 1) ...[
                  const SizedBox(height: S.x3),
                  Row(children: [
                    for (var i = 0; i < _count; i++)
                      Semantics(
                        button: true,
                        selected: i == _index,
                        label: '${names[i]}, slide ${i + 1} of $_count',
                        child: GestureDetector(
                          key: ValueKey('hs-hero-dot-$i'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _index = i),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(0, 8, 6, 8),
                            child: Container(
                              width: i == _index ? 18 : 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: i == _index ? kHsHeroInk : kHsHeroMuted.withValues(alpha: .4),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.f);
  final HsHeroFigure f;

  @override
  Widget build(BuildContext c) => Semantics(
        button: f.onTap != null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: f.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(f.kicker.toUpperCase(),
                  semanticsLabel: f.kicker,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: kHsHeroMuted)),
              const SizedBox(height: S.x2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text.rich(
                  TextSpan(
                    text: f.value,
                    children: [
                      if (f.unit.isNotEmpty) TextSpan(text: ' ${f.unit}', style: const TextStyle(fontSize: 29)),
                    ],
                  ),
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                      fontFamily: 'Saira Extra Condensed',
                      fontSize: 64,
                      height: 1,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: kHsHeroInk),
                ),
              ),
              if (f.note.isNotEmpty) ...[
                const SizedBox(height: S.x2),
                Text(f.note, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kHsHeroInk)),
              ],
            ],
          ),
        ),
      );
}
