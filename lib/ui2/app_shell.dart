// The four-tab shell.
//
// Today · Sleep · Activity · Health. Stable: the contents personalise, the
// mental map does not. Each domain owns an accent, so colour tells you where
// you are before the label does. Profile is not a tab; every tab's header
// carries the avatar into it.
//
// There is no fifth tab, and the type system is what says so — [ShellDomain]
// is a closed enum and [AppShell] takes a builder keyed by it, so "just add a
// tab for X" is a change to this file with a reviewer attached, not something
// a screen can do on its own. Anything that feels like another destination is
// a section or a pushed screen inside the domain that owns it.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart'
    show LaneIconData, LaneIconLap, LaneIcons;

import '../l10n/app_localizations.dart';
import 'grammar.dart';
import 'theme.dart';

/// The four primary destinations, in bar order.
enum ShellDomain {
  today('Today', LaneIcons.home, C.domHome),
  sleep('Sleep', LaneIcons.sleep, C.domSleep),
  activity('Activity', LaneIcons.strength, C.domMove),
  health('Health', LaneIcons.recovery, C.domHealth);

  const ShellDomain(this.label, this.icon, this.accent);

  final String label;
  final LaneIconData icon;

  /// [label] in the user's language. Own keys rather than the screen titles,
  /// so two tabs can never end up with the same translated word.
  String title(BuildContext c) {
    final l = AppLocalizations.of(c);
    return switch (this) {
          ShellDomain.today => l?.tabToday,
          ShellDomain.sleep => l?.tabSleep,
          ShellDomain.activity => l?.tabActivity,
          ShellDomain.health => l?.tabHealth,
        } ??
        label;
  }

  /// The domain's pigment. Use `P.of(context).on(accent)` for text and
  /// `.fill(accent)` for a filled surface — the raw value is not AA-safe.
  final Color accent;
}

// There is no `Domain` InheritedWidget. There was one, promising that a screen
// "and anything it pushes" could pick up its accent without threading it — but
// nothing ever read it, and a pushed route could not have: `MaterialApp.home`
// is the gate, so `Navigator.of` pushes above the shell entirely. Screens take
// their accent as a parameter, which is honest about where it comes from.

class AppShell extends StatefulWidget {
  /// Builds the body of one domain. Called lazily — a tab is not built until
  /// it is first selected, then kept alive by the [IndexedStack].
  final Widget Function(BuildContext context, ShellDomain domain) builder;

  final ShellDomain initial;

  /// Notified on every tab change, including a re-tap of the current tab
  /// (which domains conventionally use to scroll to top) and a return via Back.
  final void Function(ShellDomain domain)? onSelect;

  /// Pinned between the domain and the tab bar, above every tab. This is not
  /// a general slot — it exists for state that is RUNNING and is not on
  /// screen, which today means a minimised workout. A domain's own content
  /// belongs inside the domain.
  final Widget? banner;

  /// External selection control. When provided, the shell follows changes to
  /// it and switches tabs WITHOUT being recreated, so a programmatic jump
  /// (a notification deep link) keeps every visited tab's state — scroll
  /// position included — alive in the [IndexedStack].
  final ValueNotifier<ShellDomain>? selection;

  const AppShell({
    super.key,
    required this.builder,
    this.initial = ShellDomain.today,
    this.onSelect,
    this.banner,
    this.selection,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with SingleTickerProviderStateMixin {
  // One-shot reveal of the tab that just became current. Opacity only, so the
  // IndexedStack and its lazy-build contract are untouched; at rest it is 1.0
  // and paints no layer.
  late final AnimationController _reveal =
      AnimationController(vsync: this, value: 1);
  late final Animation<double> _fade = _reveal.drive(
      Tween<double>(begin: .55, end: 1)
          .chain(CurveTween(curve: Curves.easeOutCubic)));

  void _revealTab() {
    if (!Motion.enabled(context)) {
      _reveal.value = 1;
      return;
    }
    _reveal.duration = Motion.tab;
    _reveal.forward(from: 0);
  }

  late ShellDomain _current = widget.initial;
  late final Set<ShellDomain> _built = {widget.initial};
  // Tabs are kept alive, not pushed onto the Navigator. Keep their history
  // here so Android Back can return to the previous tab. A restored tab or
  // cold-launch deep link has Today as its way back into the app.
  late final List<ShellDomain> _history = [
    if (widget.initial != ShellDomain.today) ShellDomain.today,
  ];

  @override
  void initState() {
    super.initState();
    widget.selection?.addListener(_followSelection);
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selection != oldWidget.selection) {
      oldWidget.selection?.removeListener(_followSelection);
      widget.selection?.addListener(_followSelection);
      // Reconcile with the new notifier's current value. didUpdateWidget
      // runs during the build phase, so the onSelect callback is deferred
      // to after the frame — it may setState on the parent.
      final s = widget.selection;
      if (s != null && s.value != _current) {
        final d = s.value;
        _select(d, notify: false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          // Discard the callback if the shell was unmounted, the notifier
          // was swapped, or the selection moved on since scheduling —
          // reporting the stale domain would write it back via onSelect.
          if (mounted && widget.selection == s && s.value == d) {
            widget.onSelect?.call(d);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    widget.selection?.removeListener(_followSelection);
    _reveal.dispose();
    super.dispose();
  }

  void _followSelection() {
    final s = widget.selection;
    if (s == null) return;
    if (s.value != _current) _select(s.value);
  }

  void _select(ShellDomain d, {bool notify = true}) {
    setState(() {
      // Each tab at most once, most recent last, so switching back and forth
      // between two tabs does not add a Back press per switch. Today stays in
      // as the way back into the app even while it is the tab on screen.
      if (d != _current) {
        _history.remove(_current);
        // Leaving Today puts it back at the bottom, never on top: it is the
        // last stop before Back leaves the app.
        if (_current == ShellDomain.today) {
          _history.insert(0, _current);
        } else {
          _history.add(_current);
        }
        if (d != ShellDomain.today) _history.remove(d);
      }
      if (d != _current) _revealTab();
      _current = d;
      _built.add(d);
    });
    if (notify) widget.onSelect?.call(d);
  }

  void _back() {
    if (_history.isEmpty) return;
    setState(() {
      _revealTab();
      _current = _history.removeLast();
      _built.add(_current);
    });
    widget.onSelect?.call(_current);
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return PopScope<Object?>(
      canPop: _history.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: p.bg,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Expanded(
                child: FadeTransition(
                  opacity: _fade,
                  child: IndexedStack(
                  index: _current.index,
                  children: [
                    // An unvisited tab is an empty box, not a built screen — the
                    // old shell built all forty screens' worth of state on launch.
                    for (final d in ShellDomain.values)
                      if (_built.contains(d))
                        widget.builder(c, d)
                      else
                        const SizedBox.shrink(),
                  ],
                  ),
                ),
              ),
              if (widget.banner != null) widget.banner!,
            ],
          ),
        ),
        bottomNavigationBar: _TabBar(current: _current, onTap: _select),
      ),
    );
  }
}

/// The bottom bar Run, Gym and Health share (the owner's choice, card
/// b_12ede96f2764): a grey pill behind the picked tab, ordinary letters, and
/// the app's colour in the icon only. Sizes are Gym's (its tab_glide.dart).
class _TabBar extends StatefulWidget {
  final ShellDomain current;
  final ValueChanged<ShellDomain> onTap;

  const _TabBar({required this.current, required this.onTap});

  static const double height = 80;
  static const double pillHeight = 56;
  static const double pillInset = 10;

  static TextStyle style({required bool on}) =>
      F.cap.copyWith(
          letterSpacing: 0,
          fontWeight: on ? FontWeight.w700 : FontWeight.w600);

  /// Room for the words: Gym's pill where they fit, a wider one where the
  /// language or the text size needs it, and only then smaller letters, the
  /// same size on all four tabs. Large text grows to 1.3.
  static ({double inset, TextScaler scaler}) fit(BuildContext c, double slot) {
    const clear = 2.0, least = 2.0;
    final full = MediaQuery.textScalerOf(c).clamp(maxScaleFactor: 1.3);
    // Measured as Text will draw it, inherited spacing included.
    final drawn = DefaultTextStyle.of(c).style.merge(style(on: true));
    var widest = 0.0;
    for (final d in ShellDomain.values) {
      final word = TextPainter(
        text: TextSpan(text: d.title(c), style: drawn),
        textDirection: Directionality.of(c),
        textScaler: full,
      )..layout();
      if (word.width > widest) widest = word.width;
      word.dispose();
    }
    final inset = ((slot - widest) / 2 - clear).clamp(least, pillInset);
    final room = math.max(0.0, slot - 2 * (inset + clear));
    final size = F.cap.fontSize!;
    return (
      inset: inset,
      scaler: widest <= room
          ? full
          : TextScaler.linear(full.scale(size) / size * room / widest),
    );
  }

  @override
  State<_TabBar> createState() => _TabBarState();
}

class _TabBarState extends State<_TabBar> with SingleTickerProviderStateMixin {
  // The pill glides between tab slots as a paint translation (no layout).
  late final AnimationController _glide =
      AnimationController(vsync: this, value: 1);
  late double _from = widget.current.index.toDouble(), _to = _from;
  static const _curve = Curves.easeOutCubic;

  double get _pos => _from + (_to - _from) * _curve.transform(_glide.value);

  @override
  void didUpdateWidget(covariant _TabBar old) {
    super.didUpdateWidget(old);
    if (old.current == widget.current) return;
    _from = _pos;
    _to = widget.current.index.toDouble();
    if (Motion.enabled(context)) {
      _glide.duration = Motion.tab;
      _glide.forward(from: 0);
    } else {
      _glide.value = 1;
    }
  }

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final n = ShellDomain.values.length;
    final rtl = Directionality.of(c) == TextDirection.rtl;
    return ColoredBox(
      color: p.card,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: _TabBar.height,
          child: LayoutBuilder(builder: (c, box) {
            final fit = _TabBar.fit(c, box.maxWidth / n);
            return Stack(
              children: [
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: 1 / n,
                            child: AnimatedBuilder(
                              animation: _glide,
                              builder: (_, pill) => FractionalTranslation(
                                translation:
                                    Offset(rtl ? (n - 1) - _pos : _pos, 0),
                                child: pill,
                              ),
                              child: Padding(
                                padding:
                                    EdgeInsets.symmetric(horizontal: fit.inset),
                                child: DecoratedBox(
                                  key: const ValueKey('shell-tab-indicator'),
                                  decoration: BoxDecoration(
                                    color: p.card2,
                                    borderRadius: R.rLg,
                                  ),
                                  child: const SizedBox(
                                    width: double.infinity,
                                    height: _TabBar.pillHeight,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final d in ShellDomain.values)
                      Expanded(
                        child: _Tab(
                          domain: d,
                          on: d == widget.current,
                          scaler: fit.scaler,
                          onTap: () => widget.onTap(d),
                        ),
                      ),
                  ],
                ),
              ],
            );
          }),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  final ShellDomain domain;
  final bool on;
  final TextScaler scaler;
  final VoidCallback onTap;

  const _Tab({
    required this.domain,
    required this.on,
    required this.scaler,
    required this.onTap,
  });

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    // The app's colour is in the icon's inner lane only; the word is ink.
    final ink = on ? p.ink : p.ink3;
    final label = domain.title(c);
    return Semantics(
      selected: on,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // The inner lane runs a lap in the accent when the tab is chosen
              // (none under reduced motion).
              LaneIconLap(
                domain.icon,
                on: on,
                size: 28,
                color: ink,
                accent: p.on(C.health),
              ),
              const SizedBox(height: 2),
              // One line, already sized to its pill by [_TabBar.fit].
              Text(
                label,
                softWrap: false,
                textScaler: scaler,
                style: _TabBar.style(on: on).copyWith(color: ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
