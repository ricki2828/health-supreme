// GUIDE #5: fix your sleep times.
//
// All on the Sleep tab, in the night's window card (sleep_detail.dart:977):
//   "Change the times" (once the times are yours; "Set the times myself" on an
//   automatic night) opens two time pickers, bed then wake; "Back to automatic"
//   appears only after the user set times.
// Step 1 accepts either label of the first button. The pickers are dialogs: the
// caption describes them. Step 2 requires a tap on step 1 in this run, because
// an existing manual night can already show its undo control.
// One 'any' variant.

import '../../hs_flags.dart';
import '../../l10n/app_localizations.dart';
import 'guide.dart';
import 'guide_navigation.dart';
import 'guide_copy.dart';
import 'guide_labels.dart';
import 'guide_target.dart';

/// The button's text flips with the source, so both labels.
final _timesButton = GuideTarget.anyLabel([
  ScreenLabel.sleepDetailChangeTimes,
  ScreenLabel.sleepDetailSetTimesMyself,
]);
final _backToAutomatic = GuideTarget.label(
  ScreenLabel.sleepDetailBackToAutomatic,
);

/// Words the shipped Health Supreme Sleep page prints (plain English, like the
/// page itself), quoted in the guide.
class _HsWords implements GuideText {
  const _HsWords(this.text);
  final String text;
  @override
  String of(AppLocalizations l) => text;
}

/// The first button names what the night needs: Fix times, or Undo on a night
/// marked not sleep, or I was asleep on a night nothing was found for. The
/// guide points at whichever is there.
final _fixTimes = GuideTarget.anyLabel(const [
  _HsWords('Fix times'),
  _HsWords('Undo'),
  _HsWords('I was asleep'),
]);

/// Health Supreme: the times are fixed from the FIX TIMES button, which opens
/// the card with the buttons the old tab carried.
Guide get _hsFixSleepTimesGuide => Guide(
  id: 'fix-sleep-times',
  title: GuideCopy.fixTimesTitle,
  start: GuideStart.sleep,
  variants: [
    GuideVariant(
      steps: [
        GuideStep(
          id: 'open-fix-times',
          node: GuideNode.sleep,
          target: _fixTimes,
          anchor: _fixTimes,
          action: GuideAction.tap,
          caption: const _HsWords(
            'On the **Sleep** tab, tap **Fix times** under your night. On a night marked not sleep the same button reads **Undo**, and on a night with none it reads **I was asleep**.',
          ),
        ),
        GuideStep(
          id: 'change-times',
          node: GuideNode.sleep,
          target: _timesButton,
          anchor: _timesButton,
          action: GuideAction.tap,
          caption: const _HsWords(
            'Tap **Change the times**. It reads **Set the times myself** until you have set them yourself. You are asked when you went to bed, then when you got up.',
          ),
        ),
        GuideStep(
          id: 'back-to-automatic',
          node: GuideNode.sleep,
          target: _backToAutomatic,
          anchor: _backToAutomatic,
          requiresPreviousTap: true,
          action: GuideAction.tap,
          caption: GuideCopy.fixTimesCaptionBackToAutomatic,
        ),
      ],
    ),
  ],
  footers: [
    GuideFooter(
      kind: GuideFooterKind.missingTarget,
      title: GuideCopy.fixTimesFooter0Title,
      body: GuideCopy.fixTimesFooter0Body,
    ),
    GuideFooter(
      kind: GuideFooterKind.note,
      title: GuideCopy.fixTimesFooter1Title,
      body: GuideCopy.fixTimesFooter1Body,
    ),
  ],
);

Guide get fixSleepTimesGuide =>
    kHsDarkOnly ? _hsFixSleepTimesGuide : _upstreamFixSleepTimesGuide;

Guide get _upstreamFixSleepTimesGuide => Guide(
  id: 'fix-sleep-times',
  title: GuideCopy.fixTimesTitle,
  start: GuideStart.sleep,
  variants: [
    GuideVariant(
      steps: [
        GuideStep(
          id: 'change-times',
          node: GuideNode.sleep,
          target: _timesButton,
          anchor: _timesButton,
          action: GuideAction.tap,
          caption: GuideCopy.fixTimesCaptionChangeTimes,
        ),
        GuideStep(
          id: 'back-to-automatic',
          node: GuideNode.sleep,
          target: _backToAutomatic,
          anchor: _backToAutomatic,
          requiresPreviousTap: true,
          action: GuideAction.tap,
          caption: GuideCopy.fixTimesCaptionBackToAutomatic,
        ),
      ],
    ),
  ],
  footers: [
    GuideFooter(
      kind: GuideFooterKind.missingTarget,
      title: GuideCopy.fixTimesFooter0Title,
      body: GuideCopy.fixTimesFooter0Body,
    ),
    GuideFooter(
      kind: GuideFooterKind.note,
      title: GuideCopy.fixTimesFooter1Title,
      body: GuideCopy.fixTimesFooter1Body,
    ),
  ],
);
