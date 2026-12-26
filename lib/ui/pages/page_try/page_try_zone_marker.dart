import '../../widgets/brand_label.dart';

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/page_header.dart';
import 'page_try_picker.dart';
import 'page_try_session.dart';

/// What can be asked of the marker of one zone.
enum PageTryZoneAction { change, highlight }

/// What a long press, lifted without sliding, does on the page: says which
/// marker painted the zone under the finger and offers to change it or to
/// highlight its zones. A zone with nothing on it says nothing.
///
/// Changing the marker opens the colour sheet in its choosing mode and paints
/// the zone with the one picked, as one step of the undo.
Future<void> inspectPageTryZone(
  BuildContext context,
  PageTrySession session,
  int x,
  int y,
) async {
  final PageTryZoneMarker? zone = await session.markerAt(x, y);
  if (zone == null || !context.mounted) return;
  final bool highlighted = session.highlightedMarkerId == zone.markerId;
  final PageTryZoneAction? action = await showInkSheet<PageTryZoneAction>(
    context: context,
    // The colour sheet opens when this one is gone, not over it.
    whenGone: true,
    builder: (BuildContext context) =>
        PageTryZoneMarkerSheet(zone: zone, highlighted: highlighted),
  );
  if (!context.mounted) return;
  if (action == PageTryZoneAction.highlight) {
    await session.setHighlight(highlighted ? null : zone.markerId);
    return;
  }
  if (action != PageTryZoneAction.change) return;
  final MarkerColor? picked = await showPageTryMarkerPicker(
    context,
    session,
    currentId: zone.markerId,
  );
  if (picked == null || !context.mounted) return;
  // Choosing the marker it already has is an answer too: the zone stops being
  // an automatic match.
  await session.replaceMarkerAt(zone, picked);
}

/// The marker of one painted zone: its swatch, code, brand and name, whether
/// it was matched by the app, and the ways to change it and to highlight its
/// zones.
class PageTryZoneMarkerSheet extends StatelessWidget {
  const PageTryZoneMarkerSheet({
    super.key,
    required this.zone,
    this.highlighted = false,
  });

  final PageTryZoneMarker zone;

  /// Whether the marker of this zone is the highlighted one.
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    final NameDisplayMode names = AppScope.of(context).settings.nameDisplayMode;
    final MarkerColor? marker = zone.marker;
    // A marker the catalogue no longer has still has its ID, which is all
    // there is to show of it.
    final Widget words = marker == null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                zone.markerId,
                key: const ValueKey<String>('page-try-zone-marker-code'),
                style: AppTypography.code.copyWith(color: ink.fg),
              ),
              Text(
                t.pageTryZoneMarkerUnknown,
                style: AppTypography.secondary.copyWith(color: ink.fg2),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                marker.displayCode(names),
                key: const ValueKey<String>('page-try-zone-marker-code'),
                style: AppTypography.code.copyWith(color: ink.fg),
              ),
              Text.rich(
                TextSpan(
                  children: <InlineSpan>[
                    TextSpan(
                      text: brandShortLabel(
                        context.l10n,
                        MarkerBrand.fromId(marker.brandId),
                      ),
                      style: AppTypography.data.copyWith(color: ink.fg2),
                    ),
                    TextSpan(
                      text: '  ${marker.displayName(names)}',
                      style: AppTypography.secondary.copyWith(color: ink.fg2),
                    ),
                  ],
                ),
              ),
            ],
          );
    // Large text on a small screen scrolls instead of overflowing.
    return SingleChildScrollView(
      child: Column(
        key: const ValueKey<String>('page-try-zone-marker'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsetsDirectional.only(
              end: InkSpacing.sheetCloseClearance + InkSpacing.s8,
            ),
            child: InkSectionHeading(t.pageTryZoneMarkerTitle),
          ),
          const SizedBox(height: InkSpacing.headingGap),
          Semantics(
            container: true,
            child: Row(
              children: <Widget>[
                SwatchBlock(
                  key: const ValueKey<String>('page-try-zone-marker-swatch'),
                  hex: marker?.hex ?? ink.unknownSwatchHex,
                  size: InkGeometry.swatchBlockHeight,
                  radius: InkRadii.cell,
                  own: marker?.hasOwnColor ?? false,
                ),
                const SizedBox(width: InkSpacing.block),
                Expanded(child: words),
              ],
            ),
          ),
          if (zone.automaticallyMatched) ...<Widget>[
            const SizedBox(height: InkSpacing.block),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DecoratedBox(
                key: const ValueKey<String>('page-try-zone-marker-auto'),
                decoration: BoxDecoration(
                  color: ink.pale,
                  borderRadius: InkRadii.controlRadius,
                  border: Border.all(color: ink.line),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: InkSpacing.s10,
                    vertical: InkSpacing.s4,
                  ),
                  child: Text(
                    AppTypography.caps(t.pageTryZoneMarkerAuto),
                    style: AppTypography.capsStyle.copyWith(color: ink.action),
                  ),
                ),
              ),
            ),
            const SizedBox(height: InkSpacing.group),
            Text(
              t.pageTryZoneMarkerAutoNote,
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
          ],
          const SizedBox(height: InkSpacing.section),
          InkButton(
            key: const ValueKey<String>('page-try-zone-marker-change'),
            label: t.pageTryChangeMarker,
            icon: InkIcons.droplet,
            expand: true,
            onPressed: () =>
                Navigator.of(context).pop(PageTryZoneAction.change),
          ),
          const SizedBox(height: InkSpacing.s8),
          InkButton.secondary(
            key: const ValueKey<String>('page-try-zone-marker-highlight'),
            label: highlighted
                ? t.pageTryHighlightOff
                : t.pageTryHighlightZones,
            icon: highlighted ? InkIcons.x : InkIcons.eye,
            expand: true,
            maxLines: 2,
            onPressed: () =>
                Navigator.of(context).pop(PageTryZoneAction.highlight),
          ),
        ],
      ),
    );
  }
}
