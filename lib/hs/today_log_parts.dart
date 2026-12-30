// Parts of the Today's log page (Wellness, Health Supreme build): the mood
// card, tick rows for habits and doses, and the two section states that are
// not "rows". Plain widgets that take values and callbacks, so a test can draw
// each one and check what a tap passes on.
library;

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;
import '../ui2/kit_icon.dart';

import '../l10n/app_localizations.dart';
import 'caps_text.dart';
import 'trend_chart.dart' show hsMonoLabel;
import '../theme/supreme_theme.dart';
import '../ui2/theme.dart';
import 'simple_parts.dart';

/// What a tick shows. [skipped] is a dose left out on purpose: its own mark
/// and its own word, so it is not read as done or as missed.
enum HsTickState { off, done, skipped }

/// "How are you?": five words over the journal's own scale, stored as its
/// `mood` field (1.0 worst to 5.0 best). The words are only labels; the stored
/// values are the journal's.
class HsMoodCard extends StatelessWidget {
  const HsMoodCard({
    super.key,
    required this.value,
    required this.onPick,
    required this.onNote,
    this.loading = false,
    this.failed = false,
    this.onRetry,
  });

  /// Today's mood 1 to 5, or null when not answered.
  final int? value;

  /// The tapped number, or null when the chosen one is tapped again (clear).
  final ValueChanged<int?> onPick;
  final VoidCallback onNote;

  /// The day has not been read yet: the words are shown but cannot be tapped.
  final bool loading;

  /// The read failed and there is nothing to show: say so, with a retry.
  final bool failed;
  final VoidCallback? onRetry;

  /// The words over the journal's stored 1 to 5 (values unchanged).
  static const words = ['Low', 'Flat', 'OK', 'Good', 'Great'];

  @override
  Widget build(BuildContext c) {
    final enabled = !loading && !failed;
    final caption = failed
        ? 'Today\'s mood could not be read'
        : loading
        ? 'Reading your day'
        : value == null
        ? 'Not answered yet'
        : null;
    final l = AppLocalizations.of(c);
    return HsHeroCard(
      color: SupremeColors.health,
      padding: const EdgeInsets.fromLTRB(S.x4, S.x5, S.x4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: CapsText('How are you?', style: hsMonoLabel(Colors.white)),
          ),
          if (caption != null) ...[
            const SizedBox(height: S.x2),
            Text(caption, style: F.cap.copyWith(color: Colors.white)),
          ],
          const SizedBox(height: S.x3),
          Row(
            children: [
              for (var i = 0; i < 5; i++) ...[
                if (i > 0) const SizedBox(width: S.x1),
                Expanded(child: _moodButton(i + 1, enabled)),
              ],
            ],
          ),
          const SizedBox(height: S.x1),
          // Side by side while they fit; under each other at large text.
          Wrap(
            spacing: S.x5,
            children: [
              if (failed && onRetry != null)
                _link(
                  const Key('hs-log-mood-retry'),
                  l?.homeTryAgain ?? 'Try again',
                  onRetry!,
                ),
              _link(
                const Key('hs-log-note'),
                'Add a note ›',
                onNote,
                label: 'Add a note',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _link(Key key, String text, VoidCallback onTap, {String? label}) {
    return Semantics(
      container: true,
      button: true,
      label: label ?? text,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: Text(
              text,
              style: F.body.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _moodButton(int n, bool enabled) {
    final selected = value == n;
    final word = words[n - 1];
    final label = selected
        ? '$word, mood $n of 5, selected'
        : '$word, mood $n of 5';
    final ink = selected ? SupremeColors.ink900 : Colors.white;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      hint: selected ? 'Tap again to clear' : null,
      excludeSemantics: true,
      onTap: enabled ? () => onPick(selected ? null : n) : null,
      child: InkWell(
        key: Key('hs-log-mood-$n'),
        borderRadius: BorderRadius.circular(14),
        onTap: enabled ? () => onPick(selected ? null : n) : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: selected ? Colors.white : Colors.white.withValues(alpha: .2),
          ),
          alignment: Alignment.center,
          child: Text(
            word,
            maxLines: 1,
            softWrap: false,
            style: F.cap.copyWith(color: ink, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}

/// A bordered card holding rows with hairlines between them (habits, doses).
class HsLogCard extends StatelessWidget {
  const HsLogCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: p.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: S.x4,
                  endIndent: S.x4,
                  color: p.line,
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// One habit or one dose: its words on the left (tap for options), the tick on
/// the right (tap to tick, tap again to undo). Both targets are at least 48.
class HsTickRow extends StatelessWidget {
  const HsTickRow({
    super.key,
    required this.title,
    this.sub,
    required this.state,
    required this.stateWord,
    required this.onTick,
    this.onOpen,
    this.openLabel,
  });

  final String title;
  final String? sub;
  final HsTickState state;

  /// The state in words, spoken with the title ("done", "not done", "skipped").
  final String stateWord;

  /// Null while a save is in flight: a second tap does nothing.
  final VoidCallback? onTick;
  final VoidCallback? onOpen;

  /// Spoken for the words side, e.g. "Options for Vitamin D".
  final String? openLabel;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final s = sub;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: F.head.copyWith(color: p.ink, fontWeight: FontWeight.w500),
        ),
        if (s != null && s.isNotEmpty)
          Text(s, style: F.body.copyWith(color: p.ink2)),
      ],
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Semantics(
            container: true,
            button: onOpen != null,
            label: openLabel ?? title,
            excludeSemantics: true,
            onTap: onOpen,
            child: InkWell(
              onTap: onOpen,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: S.x4,
                    top: S.x3,
                    bottom: S.x3,
                  ),
                  child: Align(alignment: Alignment.centerLeft, child: words),
                ),
              ),
            ),
          ),
        ),
        Semantics(
          container: true,
          button: true,
          enabled: onTick != null,
          checked: state == HsTickState.done,
          label: '$title, $stateWord',
          excludeSemantics: true,
          onTap: onTick,
          child: InkWell(
            key: Key('hs-tick-$title'),
            onTap: onTick,
            child: SizedBox(
              width: 56,
              height: 56,
              child: Center(child: _mark(p)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _mark(P p) {
    final off = state == HsTickState.off;
    final skipped = state == HsTickState.skipped;
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: off
            ? null
            : skipped
            ? p.card2
            : SupremeColors.activity,
        border: off
            ? Border.all(color: p.ink3, width: 2)
            : skipped
            ? Border.all(color: p.ink2, width: 2)
            : null,
      ),
      child: off
          ? null
          : LaneGlyph(
              skipped ? LaneIcons.block : LaneIcons.check,
              size: 16,
              color: skipped ? p.ink2 : Colors.white,
            ),
    );
  }
}

/// "+ Add a habit" at the foot of a list, one 48-high row.
class HsAddRow extends StatelessWidget {
  const HsAddRow({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: S.x4,
              vertical: S.x3,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: F.head.copyWith(
                      color: p.ink,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                LaneGlyph(LaneIcons.plus, size: 22, color: p.ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A section that is still being read: words and a spinner, never an empty box.
class HsSectionLoading extends StatelessWidget {
  const HsSectionLoading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Semantics(
      container: true,
      liveRegion: true,
      label: text,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Row(
          children: [
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: S.x3),
            Expanded(
              child: Text(text, style: F.body.copyWith(color: p.ink2)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rows are on screen from an earlier read and the latest read failed: say so,
/// keep the rows, offer a retry.
class HsStaleNote extends StatelessWidget {
  const HsStaleNote({super.key, required this.text, required this.onRetry});
  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    return Semantics(
      container: true,
      button: true,
      label: '$text ${l?.homeTryAgain ?? 'Try again'}',
      excludeSemantics: true,
      onTap: onRetry,
      child: InkWell(
        key: const Key('hs-stale-retry'),
        onTap: onRetry,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: S.x2),
            child: Text(
              '$text ${l?.homeTryAgain ?? 'Try again'}',
              style: F.body.copyWith(
                color: p.ink,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A row that only gives information and opens something: a medication time
/// that is not due today. No tick; the words wrap and the target is 56 high.
class HsInfoRow extends StatelessWidget {
  const HsInfoRow({
    super.key,
    required this.title,
    required this.sub,
    required this.onTap,
  });
  final String title;
  final String sub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Semantics(
      container: true,
      button: true,
      label: '$title, $sub',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: S.x4,
              vertical: S.x3,
            ),
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: F.head.copyWith(
                      color: p.ink,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(sub, style: F.body.copyWith(color: p.ink2)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
