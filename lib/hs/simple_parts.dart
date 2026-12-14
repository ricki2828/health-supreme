// Shared parts of the simplified pages (Today, Health): a solid hero card, a
// list of doors in one bordered card, and the section heading in the pictures.
// Lane C reuses this file; ask before changing it.
library;

import 'package:flutter/material.dart';

import '../ui2/theme.dart';
import 'caps_text.dart';

/// A solid-colour card with white text. [child] sets its own text styles; the
/// default text colour inside is white. Tappable when [onTap] is given.
class HsHeroCard extends StatelessWidget {
  const HsHeroCard({
    super.key,
    required this.color,
    required this.child,
    this.onTap,
    this.semanticLabel,
  });
  final Color color;
  final Widget child;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext c) {
    final body = DefaultTextStyle.merge(
      style: const TextStyle(color: Colors.white),
      child: IconTheme.merge(
        data: const IconThemeData(color: Colors.white),
        child: Padding(padding: const EdgeInsets.all(S.x5), child: child),
      ),
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(24),
    );
    return Semantics(
      container: true,
      button: onTap != null,
      label: semanticLabel,
      child: Material(
        color: color,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? SizedBox(width: double.infinity, child: body)
            : InkWell(
                onTap: onTap,
                child: SizedBox(width: double.infinity, child: body),
              ),
      ),
    );
  }
}

/// One row of an [HsDoorList].
class HsDoor {
  const HsDoor({
    required this.title,
    this.sub,
    this.onTap,
    this.trailing,
    this.key,
  });
  final String title;
  final String? sub;
  final VoidCallback? onTap;

  /// Replaces the chevron at the end when given.
  final Widget? trailing;

  /// Put on the row, so a test can find and tap it.
  final Key? key;
}

/// Doors in one bordered card with hairlines between rows and a chevron at the
/// end. Rows are at least 48 high; title and sub wrap, never ellipsis.
class HsDoorList extends StatelessWidget {
  const HsDoorList({super.key, required this.doors});
  final List<HsDoor> doors;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < doors.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: p.line),
            _row(c, p, doors[i]),
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext c, P p, HsDoor d) {
    final sub = d.sub;
    final inner = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: S.x4, vertical: S.x3),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    d.title,
                    style: F.head.copyWith(
                      color: p.ink,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (sub != null && sub.isNotEmpty)
                    Text(sub, style: F.body.copyWith(color: p.ink2)),
                ],
              ),
            ),
            const SizedBox(width: S.x3),
            d.trailing ?? Icon(Icons.chevron_right, size: 22, color: p.ink),
          ],
        ),
      ),
    );
    return Semantics(
      container: true,
      button: d.onTap != null,
      label: sub == null || sub.isEmpty ? d.title : '${d.title}, $sub',
      excludeSemantics: true,
      onTap: d.onTap,
      child: InkWell(key: d.key, onTap: d.onTap, child: inner),
    );
  }
}

/// The section heading: display face, capitals in Health Supreme.
class HsHeading extends StatelessWidget {
  const HsHeading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.only(top: S.x5, bottom: S.x2),
    child: Semantics(
      header: true,
      child: CapsText(
        text,
        style: F.title.copyWith(fontSize: 24, height: 1.1, color: P.of(c).ink),
      ),
    ),
  );
}
