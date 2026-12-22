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

class _TabBar extends StatefulWidget {
  final ShellDomain current;
  final ValueChanged<ShellDomain> onTap;

  const _TabBar({required this.current, required this.onTap});

  @override
  State<_TabBar> createState() => _TabBarState();
}

class _TabBarState extends State<_TabBar> with SingleTickerProviderStateMixin {
  // The top hairline glides between tab slots as a paint translation (no
  // layout), tinted from the old domain's accent to the new one's.
  late final AnimationController _glide =
      AnimationController(vsync: this, value: 1);
  late double _from = widget.current.index.toDouble(), _to = _from;
  // Solved (AA-safe) inks, not raw accents: `p.on` is only ever fed the four
  // constant domain accents, never a per-frame lerp.
  Color? _fromInk, _toInk;
  static const _curve = Curves.easeOutCubic;

  double get _pos => _from + (_to - _from) * _curve.transform(_glide.value);

  @override
  void didUpdateWidget(covariant _TabBar old) {
    super.didUpdateWidget(old);
    if (old.current == widget.current) return;
    _from = _pos;
    final p = P.of(context);
    _toInk ??= p.on(old.current.accent);
    _fromInk = Color.lerp(
        _fromInk ?? _toInk, _toInk, _curve.transform(_glide.value))!;
    _to = widget.current.index.toDouble();
    _toInk = p.on(widget.current.accent);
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
    // Always solve the target against the live theme; at rest, drop the
    // start too, so a day/night flip never leaves a stale ink behind.
    _toInk = p.on(widget.current.accent);
    if (_glide.value == 1) _fromInk = _toInk;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.supreme ? p.card : p.bg,
        border: p.supreme ? Border(top: BorderSide(color: p.line)) : null,
      ),
      child: SafeArea(
        top: false,
        child: Stack(
        children: [
          IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final d in ShellDomain.values)
                    Expanded(
                      child: _Tab(
                        domain: d,
                        on: d == widget.current,
                        onTap: () => widget.onTap(d),
                      ),
                    ),
                ],
              ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 2,
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: FractionallySizedBox(
                      widthFactor: 1 / n,
                      child: AnimatedBuilder(
                        animation: _glide,
                        builder: (_, _) {
                          final slot = rtl ? (n - 1) - _pos : _pos;
                          final ink = Color.lerp(_fromInk, _toInk,
                              _curve.transform(_glide.value))!;
                          return FractionalTranslation(
                            translation: Offset(slot, 0),
                            child: Center(
                              child: FractionallySizedBox(
                                widthFactor: .4,
                                child: DecoratedBox(
                                  key: const ValueKey('shell-tab-indicator'),
                                  decoration: BoxDecoration(
                                    color: ink,
                                    borderRadius: R.rPill,
                                  ),
                                  child: const SizedBox(height: 2),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  final ShellDomain domain;
  final bool on;
  final VoidCallback onTap;

  const _Tab({required this.domain, required this.on, required this.onTap});

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    // Ledger: no pill and no domain colour; the active item is plain text ink.
    final ink = on ? (p.supreme ? p.on(C.health) : p.ink) : p.ink3;
    final label = domain.title(c);
    return Semantics(
      selected: on,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                // The outer lane stays in the page's ink; the inner one runs a
                // lap in the accent when the tab is chosen (none under reduced
                // motion). 26 + 2 + 2 keeps the bar's height.
                child: LaneIconLap(
                  domain.icon,
                  on: on,
                  size: 26,
                  color: on ? p.ink : p.ink3,
                  accent: ink,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                textAlign: TextAlign.center,
                style: F.cap.copyWith(
                  color: ink,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
