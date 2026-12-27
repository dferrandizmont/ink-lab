import '../../widgets/brand_label.dart';

import 'package:flutter/material.dart';

import '../../../core/color_vision.dart';
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_disclosure.dart';
import '../../widgets/ink_segmented.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/ink_switch.dart';
import '../../widgets/page_header.dart';
import 'page_try_highlight.dart';
import 'page_try_session.dart';
import 'page_try_view.dart';

Future<bool?> showPageTryDraftPrompt(BuildContext context) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (BuildContext context) => AlertDialog(
    // Scrolls when the words are larger than the room (a large text size).
    scrollable: true,
    title: Text(context.l10n.pageTryDraftTitle),
    actions: <Widget>[
      TextButton(
        key: const ValueKey<String>('page-try-discard-draft'),
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(context.l10n.pageTryDiscardDraft),
      ),
      FilledButton(
        key: const ValueKey<String>('page-try-resume-draft'),
        onPressed: () => Navigator.of(context).pop(true),
        child: Text(context.l10n.pageTryResumeDraft),
      ),
    ],
  ),
);

Future<List<String>?> showPageTryWishlistSheet(
  BuildContext context,
  List<MarkerColor> markers,
) {
  final Set<String> selected = <String>{};
  return showInkSheet<List<String>>(
    context: context,
    builder: (BuildContext context) => StatefulBuilder(
      builder: (BuildContext context, StateSetter setState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsetsDirectional.only(
              end: InkSpacing.sheetCloseClearance + InkSpacing.s8,
            ),
            child: InkSectionHeading(context.l10n.pageTryWishlistTitle),
          ),
          const SizedBox(height: InkSpacing.s8),
          Flexible(
            child: Material(
              type: MaterialType.transparency,
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  for (final MarkerColor marker in markers)
                    CheckboxListTile(
                      key: ValueKey<String>('page-try-wish-${marker.colorId}'),
                      title: Text(
                        '${brandLabel(context.l10n, MarkerBrand.fromId(marker.brandId))} '
                        '${marker.newCode} · ${marker.newName}',
                      ),
                      value: selected.contains(marker.colorId),
                      onChanged: (bool? checked) => setState(() {
                        if (checked == true) {
                          selected.add(marker.colorId);
                        } else {
                          selected.remove(marker.colorId);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.s8),
          InkButton(
            key: const ValueKey<String>('page-try-wishlist-add'),
            label: context.l10n.wishlistAdd,
            onPressed: selected.isEmpty
                ? null
                : () => Navigator.of(context).pop(selected.toList()),
          ),
        ],
      ),
    ),
  );
}

/// The words for the brightness and colour settings of the screen: the page
/// cannot correct what the screen does to colour, so it says so.
class PageTryBrightnessNote extends StatelessWidget {
  const PageTryBrightnessNote({super.key});

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Text(
            context.l10n.pageTryBrightness,
            key: const ValueKey<String>('page-try-brightness'),
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
        ),
      ],
    );
  }
}

/// The tips for photos that are hard to read, folded behind one header.
class PageTryTips extends StatefulWidget {
  const PageTryTips({super.key});

  @override
  State<PageTryTips> createState() => _PageTryTipsState();
}

class _PageTryTipsState extends State<PageTryTips> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    final List<String> tips = <String>[
      t.pageTryTipShadow,
      t.pageTryTipCurve,
      t.pageTryTipThin,
      t.pageTryTipMandala,
      t.pageTryTipGaps,
    ];
    return InkDisclosure(
      key: const ValueKey<String>('page-try-tips'),
      title: t.pageTryTipsTitle,
      expanded: _open,
      onToggle: () => setState(() => _open = !_open),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final String tip in tips)
            Padding(
              padding: const EdgeInsets.only(bottom: InkSpacing.s8),
              child: Text(
                tip,
                style: AppTypography.secondary.copyWith(color: ink.fg2),
              ),
            ),
        ],
      ),
    );
  }
}

/// "How it looks": the marker to highlight and the two explicit switches,
/// greys and colour blindness.
Future<void> showPageTryViewSheet(
  BuildContext context,
  PageTrySession session,
) async {
  final bool? highlight = await showInkSheet<bool>(
    context: context,
    // The list of markers opens when this sheet is gone, not over it.
    whenGone: true,
    builder: (BuildContext context) => ListenableBuilder(
      listenable: session,
      builder: (BuildContext context, _) {
        final AppLocalizations t = context.l10n;
        final PageTryView view = session.view;
        // The type the switch turns on: the one last chosen.
        final ColorVisionType type = view.vision ?? session.lastVision;
        // Large text on a small screen scrolls instead of overflowing.
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(
                  right: InkSpacing.sheetCloseClearance + InkSpacing.s8,
                ),
                child: InkSectionHeading(t.pageTryViewTitle),
              ),
              const SizedBox(height: InkSpacing.s8),
              PageTryHighlightRow(
                key: const ValueKey<String>('page-try-view-highlight'),
                session: session,
                onOpen: () => Navigator.of(context).pop(true),
              ),
              _SwitchRow(
                key: const ValueKey<String>('page-try-view-values'),
                label: t.pageTryViewValues,
                value: view.values,
                onChanged: (bool on) => session.setView(view.withValues(on)),
              ),
              _SwitchRow(
                key: const ValueKey<String>('page-try-view-vision'),
                label: t.pageTryViewVision,
                value: view.vision != null,
                onChanged: (bool on) =>
                    session.setView(view.withVision(on ? type : null)),
              ),
              const SizedBox(height: InkSpacing.group),
              // Always there, so turning the switch on moves nothing. Touching
              // a type turns the simulation on with it; with the simulation
              // off none is marked.
              InkSegmented<ColorVisionType>(
                key: const ValueKey<String>('page-try-view-type'),
                expand: true,
                stackIfCramped: true,
                semanticLabel: t.pageTryViewVision,
                segments: <InkSegment<ColorVisionType>>[
                  InkSegment<ColorVisionType>(
                    value: ColorVisionType.protanopia,
                    label: t.paletteVisionProtanopia,
                  ),
                  InkSegment<ColorVisionType>(
                    value: ColorVisionType.deuteranopia,
                    label: t.paletteVisionDeuteranopia,
                  ),
                  InkSegment<ColorVisionType>(
                    value: ColorVisionType.tritanopia,
                    label: t.paletteVisionTritanopia,
                  ),
                ],
                selected: view.vision,
                onChanged: (ColorVisionType next) =>
                    session.setView(view.withVision(next)),
              ),
              const SizedBox(height: InkSpacing.block),
              Text(
                t.pageTryViewNote,
                style: AppTypography.secondary.copyWith(
                  color: InkColors.of(context).fg2,
                ),
              ),
              const SizedBox(height: InkSpacing.group),
              const PageTryBrightnessNote(),
            ],
          ),
        );
      },
    ),
  );
  if (highlight != true || !context.mounted) return;
  await showPageTryHighlightSheet(context, session);
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return InkWell(
      onTap: () => onChanged(!value),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: AppTypography.body.copyWith(color: ink.fg),
              ),
            ),
            InkSwitch(value: value, onChanged: onChanged, semanticLabel: label),
          ],
        ),
      ),
    );
  }
}

/// How to use the page: the gestures, the tips for hard photos and what the
/// screen does to colour.
Future<void> showPageTryHelpSheet(BuildContext context) {
  return showInkSheet<void>(
    context: context,
    builder: (BuildContext context) {
      final AppLocalizations t = context.l10n;
      final InkColors ink = InkColors.of(context);
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(
                right: InkSpacing.sheetCloseClearance + InkSpacing.s8,
              ),
              child: InkSectionHeading(t.pageTryHelp),
            ),
            const SizedBox(height: InkSpacing.group),
            Text(
              t.pageTryHelpGestures,
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
            const SizedBox(height: InkSpacing.block),
            const PageTryBrightnessNote(),
            const SizedBox(height: InkSpacing.block),
            const PageTryTips(),
          ],
        ),
      );
    },
  );
}

/// "About zones": what the colours of the preview are (and are not), and when
/// to move the two sliders.
Future<void> showPageTryZonesInfoSheet(BuildContext context) {
  return showInkSheet<void>(
    context: context,
    builder: (BuildContext context) {
      final AppLocalizations t = context.l10n;
      final InkColors ink = InkColors.of(context);
      Widget item(Key key, String name, String text) => Column(
        key: key,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(name, style: AppTypography.button.copyWith(color: ink.fg)),
          const SizedBox(height: InkSpacing.s4),
          Text(text, style: AppTypography.secondary.copyWith(color: ink.fg2)),
        ],
      );
      // Large text on a small screen scrolls instead of overflowing.
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(
                right: InkSpacing.sheetCloseClearance + InkSpacing.s8,
              ),
              child: InkSectionHeading(t.pageTryZonesInfo),
            ),
            const SizedBox(height: InkSpacing.group),
            Text(
              t.pageTryZonesInfoColours(t.pageTryStartPainting),
              key: const ValueKey<String>('page-try-zones-info-colours'),
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
            const SizedBox(height: InkSpacing.block),
            item(
              const ValueKey<String>('page-try-zones-info-intensity'),
              t.pageTryIntensity,
              t.pageTryZonesInfoIntensity,
            ),
            const SizedBox(height: InkSpacing.block),
            item(
              const ValueKey<String>('page-try-zones-info-closing'),
              t.pageTryClosing,
              t.pageTryZonesInfoClosing,
            ),
          ],
        ),
      );
    },
  );
}
