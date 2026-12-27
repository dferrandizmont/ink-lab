import 'package:flutter/material.dart';

import '../../../core/collection_selection.dart';
import '../../../core/color_utils.dart';
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand_label.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_chip.dart';

String _semanticsOf(
  BuildContext context,
  ColorDistanceMatch match, {
  bool notOwned = false,
}) {
  final MarkerColor color = match.color;
  final String code = markerCodeLabel(
    color,
    mixed: true,
    brandLabel: (brand) => brandLabel(context.l10n, brand),
  );
  final String owned = notOwned ? '${context.l10n.matchNotOwnedLine}, ' : '';
  return '$code, ${color.newName}, $owned'
      '${context.l10n.matchQualityLabel(match.deltaE)}, '
      '${context.l10n.commonDeltaE(match.deltaE)}. ${context.l10n.matchSaveButton}.';
}

/// The closest marker of a match, shown large and tappable to save it.
///
/// Design G "Best match": an 88 hero swatch beside the code, the old code, the
/// name in the sheet-title style, the distance and the quality badge.
class BestMatchTile extends StatelessWidget {
  const BestMatchTile({
    super.key,
    required this.match,
    required this.onRecord,
    this.notOwned = false,
    this.showBrand = false,
    this.action,
  });

  /// The marker is not in the user's collection ("You don't own it").
  final bool notOwned;

  /// The winning match, with its marker and CIELAB76 distance.
  final ColorDistanceMatch match;

  /// Called when the tile is tapped.
  final VoidCallback onRecord;
  final bool showBrand;

  /// A separate target alongside the record gesture.
  final Widget? action;

  static const double _actionTop = InkGeometry.heroSwatch + InkSpacing.s4;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        _recordTile(context),
        PositionedDirectional(
          start: (InkGeometry.heroSwatch - InkGeometry.androidTarget) / 2,
          top: _actionTop,
          width: InkGeometry.androidTarget,
          height: InkGeometry.androidTarget,
          child: action ?? const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _recordTile(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final MarkerColor color = match.color;
    final TextStyle nameStyle = AppTypography.sheetTitle.copyWith(
      color: ink.fg,
    );
    final TextPainter nameLine = TextPainter(
      text: TextSpan(text: 'M', style: nameStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final double reservedNameHeight = nameLine.height * 2;
    nameLine.dispose();
    final bool hasOldCode =
        color.oldCode.isNotEmpty &&
        color.oldCode.toUpperCase() != color.newCode.toUpperCase();
    return Semantics(
      container: true,
      button: true,
      label: _semanticsOf(context, match, notOwned: notOwned),
      excludeSemantics: true,
      onTap: onRecord,
      child: InkWell(
        onTap: onRecord,
        borderRadius: InkRadii.cardRadius,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: InkGeometry.heroSwatch,
              height: _actionTop + InkGeometry.androidTarget,
              child: Align(
                alignment: Alignment.topCenter,
                child: SwatchBlock(
                  hex: color.hex,
                  size: InkGeometry.heroSwatch,
                  radius: InkRadii.card,
                  own: color.hasOwnColor,
                ),
              ),
            ),
            const SizedBox(width: InkSpacing.s16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Wrap(
                    spacing: InkSpacing.s8,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    children: <Widget>[
                      Text(
                        color.newCode,
                        style: AppTypography.code.copyWith(color: ink.fg),
                      ),
                      if (hasOldCode)
                        Text(
                          context.l10n.commonOldCode(color.oldCode),
                          style: AppTypography.data.copyWith(color: ink.fg2),
                        ),
                    ],
                  ),
                  if (showBrand) MatchBrandLine(brandId: color.brandId),
                  const SizedBox(height: InkSpacing.s4),
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: reservedNameHeight),
                    child: Text(color.newName, style: nameStyle),
                  ),
                  const SizedBox(height: InkSpacing.group),
                  Wrap(
                    spacing: InkSpacing.s8,
                    runSpacing: InkSpacing.s4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(
                        context.l10n.commonDeltaE(match.deltaE),
                        style: AppTypography.data.copyWith(color: ink.fg),
                      ),
                      QualityBadge(
                        context.l10n.matchQualityLabel(match.deltaE),
                      ),
                    ],
                  ),
                  if (notOwned) ...<Widget>[
                    const SizedBox(height: InkSpacing.s4),
                    // Not a badge: the marker is simply not in the collection.
                    Text(
                      context.l10n.matchNotOwnedLine,
                      style: AppTypography.secondary.copyWith(color: ink.fg2),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One alternate match, tappable to save it.
///
/// Design G "Alternatives": a 32 high swatch above the code and the distance,
/// at least 44 high so it stays an easy target.
class MatchResultTile extends StatelessWidget {
  const MatchResultTile({
    super.key,
    required this.match,
    required this.onRecord,
    this.showBrand = false,
  });

  /// The match, with its marker and CIELAB76 distance.
  final ColorDistanceMatch match;

  /// Called when the tile is tapped.
  final VoidCallback onRecord;
  final bool showBrand;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final MarkerColor color = match.color;
    return Semantics(
      button: true,
      label: _semanticsOf(context, match),
      excludeSemantics: true,
      onTap: onRecord,
      child: InkWell(
        onTap: onRecord,
        borderRadius: InkRadii.cellRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: InkGeometry.androidTarget,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SwatchBlock(hex: color.hex, height: 32, own: color.hasOwnColor),
              const SizedBox(height: InkSpacing.group),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  color.newCode,
                  maxLines: 1,
                  softWrap: false,
                  style: AppTypography.code.copyWith(color: ink.fg),
                ),
              ),
              if (showBrand) MatchBrandLine(brandId: color.brandId),
              Text(
                context.l10n.commonDeltaE(match.deltaE),
                maxLines: 1,
                softWrap: false,
                style: AppTypography.data.copyWith(color: ink.fg2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A separate line keeps long brand names from squeezing the marker code.
class MatchBrandLine extends StatelessWidget {
  const MatchBrandLine({super.key, required this.brandId});

  final String brandId;

  @override
  Widget build(BuildContext context) {
    return Text(
      brandShortLabel(context.l10n, MarkerBrand.fromId(brandId)),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTypography.caption.copyWith(color: InkColors.of(context).fg2),
    );
  }
}
