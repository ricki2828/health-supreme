// Ledger capitals for titles and button labels.
library;

import 'package:flutter/material.dart';

import '../hs_flags.dart';

/// A screen title or button label: UPPERCASE in Health Supreme (dark-only
/// builds, like the other Ledger cuts). A screen reader hears it as written, so
/// short words are not spelled out.
class CapsText extends StatelessWidget {
  const CapsText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext c) => Text(
    kHsDarkOnly ? text.toUpperCase() : text,
    semanticsLabel: kHsDarkOnly ? text : null,
    style: style,
    textAlign: textAlign,
    maxLines: maxLines,
    overflow: overflow,
  );
}
