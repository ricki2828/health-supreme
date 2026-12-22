// The weekly recap: four chapters (run, gym, sleep, together) and an end card,
// one swipe each. Opened from Activity; never on a daily screen. Everything
// shown comes from [HsRecap].
library;

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;
import '../ui2/kit_icon.dart';

import '../state/app_state.dart';
import '../ui2/theme.dart';
import 'activities.dart';
import 'sibling_index.dart';
import 'overlay_host.dart';
import 'progress_inputs.dart';
import 'recap_view.dart';
import 'session_detail.dart' show hsImportedWorkouts;
import 'timeline.dart';
import 'today_progress.dart' show hsReadProgressSeries;
import 'trend_chart.dart' show hsMonoLabel;

const List<String> kHsRecapArt = [
  'assets/recap/shoe.webp',
  'assets/recap/bell.webp',
  'assets/recap/moon.webp',
  'assets/recap/ring.webp',
];

const _pages = 5;
const _kickers = ['LAST 7 DAYS · RUN', 'GYM', 'SLEEP', 'TOGETHER'];
const _tabs = ['Run', 'Gym', 'Sleep'];

typedef HsRecapData = ({HsRecap recap, String? problem});

/// Reads what the phone and the server already hold; writes nothing.
Future<HsRecapData> hsLoadRecap(BuildContext context) async {
  final repo = context.read<AppState>().repo;
  final stored = hsReadProgressSeries(context);
  final model = HsActivities(
    host: HsOverlayHost.instance.value,
    strap: const HsLocalSessions(),
    watch: hsImportedWorkouts,
    phone: hsPhoneSiblingSessions,
    serverFilter: hsDropSiblingCopies,
    score: repo?.windowScore,
  );
  try {
    final series =
        await stored ??
        const HsProgressSeries(
          failed: {'readiness', 'strain', 'resting_hr', 'hrv', 'sleep'},
        );
    await model.load(takeRefused: false);
    final sessions = [
      for (final s in model.sessions) hsRecapSession(s, model.localRow(s), model.watchRows),
    ];
    return (
      recap: hsRecapOf(
        sessions: sessions,
        imported: model.watchRows,
        series: series,
        now: clock.now(),
        sessionsFailed: model.loadFailed,
      ),
      problem:
          model.problem ??
          (series.failed.isEmpty ? null : 'Could not load all your numbers.'),
    );
  } finally {
    model.dispose();
  }
}

/// The server has no kind for runs and lifts: the phone's own row does. A
/// strap session can have none either, and it hides the imported workout it
/// covers (see hsMergeTimeline), so that row names it.
HsSession hsRecapSession(
  HsSession s,
  Map<String, dynamic>? row,
  List<Map<String, dynamic>> imported,
) {
  if (s.kind != 'other') return s;
  HsSession as(String kind) =>
      HsSession(start: s.start, end: s.end, kind: kind, from: s.from);
  final own = row == null ? null : hsStrapSession(row)?.kind;
  if (own != null && own != 'other') return as(own);
  String? kind;
  var most = Duration.zero;
  for (final r in imported) {
    final w = hsWatchSession(r);
    if (w == null || w.kind == 'other' || !w.overlaps(s)) continue;
    final shared = (w.end.isBefore(s.end) ? w.end : s.end).difference(
      w.start.isAfter(s.start) ? w.start : s.start,
    );
    if (shared > most && shared * 2 >= s.length && shared * 2 >= w.length) {
      most = shared;
      kind = w.kind;
    }
  }
  return kind == null ? s : as(kind);
}

class HsRecapScreen extends StatefulWidget {
  const HsRecapScreen({super.key, this.loader, this.initialPage = 0});

  /// For tests and goldens.
  final Future<HsRecapData> Function()? loader;
  final int initialPage;

  @override
  State<HsRecapScreen> createState() => _HsRecapScreenState();
}

class _HsRecapScreenState extends State<HsRecapScreen>
    with SingleTickerProviderStateMixin {
  late final PageController _pageController = PageController(
    initialPage: widget.initialPage,
  );
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final Future<HsRecapData> _data =
      widget.loader?.call() ?? hsLoadRecap(context);
  late int _at = widget.initialPage;
  late int _buzzed = widget.initialPage;
  bool _still = false, _open = false;
  int _tab = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) _intro.value = 1;
  }

  @override
  void dispose() {
    _pageController.dispose();
    _intro.dispose();
    super.dispose();
  }

  double get _page =>
      _pageController.hasClients && _pageController.position.haveDimensions
      ? _pageController.page ?? _at.toDouble()
      : _at.toDouble();

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: FutureBuilder<HsRecapData>(
          future: _data,
          builder: (c, snap) {
            final data = snap.data;
            if (data != null && _intro.value == 0) _intro.forward();
            return Column(
              children: [
                _header(p, data?.problem),
                Expanded(
                  child: data != null
                      ? _story(p, data.recap)
                      : Center(
                          child: snap.hasError
                              ? Text(
                                  'Could not load your week.',
                                  style: F.body.copyWith(color: p.ink2),
                                )
                              : const CircularProgressIndicator(),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _header(P p, String? problem) => Column(
    children: [
      Row(
        children: [
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.maybePop(context),
            icon: LaneGlyph(LaneIcons.close, color: p.ink),
          ),
          Expanded(child: Text('YOUR LAST 7 DAYS', style: hsMonoLabel(p.ink3))),
        ],
      ),
      if (problem != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(problem, style: F.cap.copyWith(color: p.ink2)),
        ),
    ],
  );

  Widget _story(P p, HsRecap r) {
    final chapters = [r.run, r.gym, r.sleep, r.together];
    return LayoutBuilder(
      builder: (c, box) => Stack(
        children: [
          for (var i = 0; i < kHsRecapArt.length; i++) _art(i, box.biggest),
          // Buzz where the swipe lands, not at each crossing of the middle.
          NotificationListener<ScrollEndNotification>(
            onNotification: (n) {
              // Depth 0: the pages, not the end card's own scrolling.
              final landed = _page.round();
              if (n.depth == 0 && landed != _buzzed) {
                _buzzed = landed;
                HapticFeedback.selectionClick();
              }
              return false;
            },
            child: PageView(
              controller: _pageController,
              scrollDirection: Axis.vertical,
              onPageChanged: (i) => setState(() => _at = i),
              children: [
                for (var i = 0; i < chapters.length; i++)
                  _chapter(p, i, chapters[i], box.maxHeight),
                _end(p, r, box.maxHeight),
              ],
            ),
          ),
          // An open card reaches up under the dots.
          if (!(_at == _pages - 1 && _open))
            Positioned(
              right: 12,
              top: box.maxHeight * .34,
              child: ExcludeSemantics(child: _dots(p)),
            ),
        ],
      ),
    );
  }

  Widget _dots(P p) => Column(
    children: [
      for (var i = 0; i < _pages; i++)
        AnimatedContainer(
          duration: _still ? Duration.zero : const Duration(milliseconds: 350),
          curve: Curves.easeOutBack,
          width: 6,
          height: i == _at ? 22 : 6,
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: i == _at ? p.ink : p.ink.withValues(alpha: .2),
            borderRadius: BorderRadius.circular(9),
          ),
        ),
    ],
  );

  /// One object per chapter, turning and blurring away as the next arrives.
  /// The ring stays and rises over the end card.
  Widget _art(int i, Size box) {
    final side = math.min(box.width, 430.0);
    return Positioned(
      left: (box.width - side) / 2,
      top: box.height * .36 - side / 2,
      width: side,
      height: side,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: AnimatedBuilder(
            animation: _pageController,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => const RadialGradient(
                colors: [Colors.black, Colors.black, Colors.transparent],
                stops: [0, .78, 1],
              ).createShader(rect),
              child: Image.asset(kHsRecapArt[i], fit: BoxFit.contain),
            ),
            builder: (c, image) {
              final page = _still ? _page.roundToDouble() : _page;
              final last = i == kHsRecapArt.length - 1;
              final lift = last ? (page - i).clamp(0.0, 1.0) : 0.0;
              final d = last && page > i ? 0.0 : page - i;
              final a = math.min(d.abs(), 1.0);
              final turning = !_still && a > 0;
              Widget art = Transform.translate(
                offset: Offset(0, -d * 130 - lift * box.height * .24),
                child: Transform.rotate(
                  angle: turning ? d * 70 * math.pi / 180 : 0,
                  child: Transform.scale(
                    scale: (1 - (turning ? a * .45 : 0)) * (1 - lift * .5),
                    child: image,
                  ),
                ),
              );
              if (turning) {
                art = ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: a * 10, sigmaY: a * 10),
                  child: art,
                );
              }
              return Opacity(
                opacity: (1.35 - d.abs() * 2).clamp(0.0, 1.0),
                child: art,
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _chapter(P p, int i, HsRecapChapter ch, double height) => Padding(
    padding: EdgeInsets.fromLTRB(24, 0, 32, height * .06),
    child: Align(
      alignment: Alignment.bottomLeft,
      child: AnimatedBuilder(
        animation: Listenable.merge([_pageController, _intro]),
        builder: (c, _) {
          final away = (_page - i).abs();
          final seen = _still ? 1.0 : (1 - away * 1.2).clamp(0.0, 1.0);
          final count = Curves.easeOutCubic.transform(
            i == 0 ? math.min(seen, _intro.value) : seen,
          );
          return Opacity(
            opacity: _still ? 1 : (1 - away * 2.4).clamp(0.0, 1.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_kickers[i], style: hsMonoLabel(p.ink3)),
                const SizedBox(height: S.x2),
                _number(p, i, ch, count),
                const SizedBox(height: S.x2),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${ch.lead} ',
                        style: TextStyle(color: p.ink),
                      ),
                      TextSpan(
                        text: ch.rest,
                        style: TextStyle(color: p.ink2),
                      ),
                    ],
                  ),
                  style: F.body.copyWith(
                    fontSize: 19,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );

  Widget _number(P p, int i, HsRecapChapter ch, double count) {
    final value = ch.value;
    var shown = '–';
    if (value != null) {
      final dot = value.indexOf('.');
      final places = dot < 0 ? 0 : value.length - dot - 1;
      shown = (double.parse(value) * count).toStringAsFixed(places);
    }
    return Semantics(
      label: value == null ? 'No figure' : '$value ${ch.unit}',
      child: ExcludeSemantics(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                shown,
                key: ValueKey('recap-number-$i'),
                // Already display size: the phone's text scale adds nothing.
                textScaler: TextScaler.noScaling,
                style: F.n48.copyWith(
                  fontSize: 112,
                  height: .95,
                  fontWeight: FontWeight.w800,
                  color: value == null ? p.ink3 : p.ink,
                ),
              ),
              const SizedBox(width: 8),
              Text(ch.unit, style: F.n34.copyWith(color: p.ink3)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _end(P p, HsRecap r, double height) {
    final ch = [r.run, r.gym, r.sleep][_tab];
    final move = _still ? Duration.zero : const Duration(milliseconds: 450);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          constraints: BoxConstraints(maxHeight: height * .74),
          decoration: BoxDecoration(
            color: p.card,
            borderRadius: BorderRadius.circular(24),
            boxShadow: P.of(context).cardEdge,
          ),
          child: SingleChildScrollView(
            primary: false,
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _segmented(p, move),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _Rolling(ch.value, color: p.ink, duration: move),
                ),
                Text(ch.unit.toUpperCase(), style: hsMonoLabel(p.ink3)),
                const SizedBox(height: S.x2),
                AnimatedSize(
                  duration: move,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _open ? _days(p, ch) : const SizedBox(width: 1),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.ink,
                    foregroundColor: p.card,
                    padding: const EdgeInsets.all(14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () => setState(() => _open = !_open),
                  child: Text(_open ? 'Hide the days' : 'Show the days'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _segmented(P p, Duration move) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: p.card2,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Stack(
      children: [
        Positioned.fill(
          child: AnimatedAlign(
            duration: move,
            curve: Curves.easeOutBack,
            alignment: Alignment(_tab - 1.0, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / 3,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: p.card,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: P.of(context).cardEdge,
                ),
              ),
            ),
          ),
        ),
        Row(
          children: [
            for (var i = 0; i < _tabs.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: _tab == i,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _tab = i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _tabs[i],
                        textAlign: TextAlign.center,
                        style: F.cap.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: p.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _days(P p, HsRecapChapter ch) {
    if (ch.rows.isEmpty) {
      return Text(
        '${ch.lead} ${ch.rest}',
        style: F.body.copyWith(color: p.ink2),
      );
    }
    return Column(
      children: [
        for (final row in ch.rows)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: p.line)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(row.day, style: F.cap.copyWith(color: p.ink2)),
                Text(
                  row.value,
                  style: F.cap.copyWith(
                    color: p.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The end card's figure: each digit rolls to its new value.
class _Rolling extends StatelessWidget {
  const _Rolling(this.value, {required this.color, required this.duration});
  final String? value;
  final Color color;
  final Duration duration;

  static const double _h = 84, _w = 40;

  @override
  Widget build(BuildContext context) {
    final text = value ?? '–';
    final style = F.n48.copyWith(
      fontSize: _h,
      height: 1,
      fontWeight: FontWeight.w800,
      color: color,
    );
    Widget glyph(String s) => Text(
      s,
      style: style,
      textAlign: TextAlign.center,
      textScaler: TextScaler.noScaling,
    );
    return Semantics(
      key: const ValueKey('recap-total'),
      label: value ?? 'No figure',
      child: ExcludeSemantics(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < text.length; i++)
                if (int.tryParse(text[i]) case final n?)
                  SizedBox(
                    // Counted from the right, so units stay units.
                    key: ValueKey(text.length - i),
                    width: _w,
                    height: _h,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: n.toDouble()),
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      builder: (c, v, _) => Stack(
                        children: [
                          for (var k = 0; k < 10; k++)
                            if ((k - v).abs() < 1)
                              Positioned(
                                top: (k - v) * _h,
                                left: 0,
                                right: 0,
                                child: glyph('$k'),
                              ),
                        ],
                      ),
                    ),
                  )
                else
                  glyph(text[i]),
            ],
          ),
        ),
      ),
    );
  }
}
