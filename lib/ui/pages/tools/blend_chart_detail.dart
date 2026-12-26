import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/blend_chart.dart';
import '../../../core/gradient_preview.dart';
import '../../../core/models.dart';
import '../../../data/data.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand_label.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/gradient_strip.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_sheet.dart';
import 'blend_recipe_page.dart';
import 'tools_widgets.dart';

/// Height of the big strip of the detail.
const double _detailStripHeight = 112;

/// How much of each end of a strip is the pure colour of its marker.
const double _pureEnd = 0.04;

/// What tells one blend from another: its three markers, in order.
String blendKey(BlendChartEntry entry) =>
    entry.colors.map((MarkerColor c) => c.colorId).join('+');

/// "B111 Pool Blue" (with the brand in front when [mixed]), as the screen
/// reader says a marker.
String blendMarkerSpoken(
  AppLocalizations l10n,
  MarkerColor marker,
  NameDisplayMode names, {
  required bool mixed,
}) => <String>[
  if (mixed) brandLabel(l10n, MarkerBrand.fromId(marker.brandId)),
  marker.displayCode(names),
  marker.displayName(names),
].join(' ');

/// The strip of a blend: light to middle to dark without cuts, each marker
/// pure where its code is written (start, exact centre, end).
class BlendStrip extends StatelessWidget {
  const BlendStrip({
    super.key,
    required this.entry,
    required this.height,
    required this.names,
    required this.mixed,
  });

  final BlendChartEntry entry;
  final double height;
  final NameDisplayMode names;
  final bool mixed;

  /// The stops and where they sit: the two legs of the OKLab path, with a
  /// short stretch of the pure colour at both ends.
  static ({List<String> stops, List<double> positions}) sample(
    BlendChartEntry entry,
  ) {
    final List<String> path = gradientStopsThrough(<String>[
      for (final MarkerColor c in entry.colors) c.hex,
    ]);
    final int last = path.length - 1;
    return (
      stops: <String>[path.first, ...path, path.last],
      positions: <double>[
        0,
        for (int i = 0; i <= last; i++)
          _pureEnd + (1 - 2 * _pureEnd) * i / last,
        1,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final ({List<String> stops, List<double> positions}) s = sample(entry);
    String say(MarkerColor c) =>
        blendMarkerSpoken(l10n, c, names, mixed: mixed);
    return Semantics(
      image: true,
      label: l10n.blendChartStripSemantics(
        say(entry.light),
        say(entry.middle),
        say(entry.dark),
      ),
      child: GradientStrip(
        stops: s.stops,
        positions: s.positions,
        height: height,
        swatchEdges: true,
      ),
    );
  }
}

/// One blend up close: the big strip, its three markers, "Save to My
/// recipes" and "Open in Palette". The content of the bottom sheet of a phone
/// and of the fixed pane of a tablet in landscape.
class BlendDetail extends StatefulWidget {
  const BlendDetail({
    super.key,
    required this.scope,
    required this.entry,
    required this.mixed,
    required this.ownedIds,
    required this.onOpenPalette,
    this.inSheet = false,
  });

  final AppScope scope;
  final BlendChartEntry entry;

  /// Whether the chart mixes brands, so every marker is named with its own.
  final bool mixed;

  /// The ids of the markers the user owns.
  final Set<String> ownedIds;

  final VoidCallback onOpenPalette;

  /// Whether a close button floats over the top right corner.
  final bool inSheet;

  @override
  State<BlendDetail> createState() => _BlendDetailState();
}

class _BlendDetailState extends State<BlendDetail> {
  bool _saving = false;
  bool _failed = false;

  List<String> get _markerIds => <String>[
    for (final MarkerColor c in widget.entry.colors)
      scopedColorId(c.colorId) ?? c.colorId,
  ];

  /// The recipe that already holds this blend, in this order.
  BlendRecipe? _savedAs(List<BlendRecipe> recipes) {
    final List<String> ids = _markerIds;
    for (final BlendRecipe recipe in recipes) {
      if (listEquals(recipe.markerIds, ids)) return recipe;
    }
    return null;
  }

  @override
  void didUpdateWidget(BlendDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (blendKey(oldWidget.entry) != blendKey(widget.entry)) _failed = false;
  }

  Future<void> _save() async {
    final BlendRecipeRepository recipes = widget.scope.blendRecipes;
    if (_saving || _savedAs(recipes.recipes) != null) return;
    _saving = true;
    final NameDisplayMode names = widget.scope.settings.nameDisplayMode;
    String title = context.l10n.blendChartRecipeName(
      widget.entry.colors
          .map((MarkerColor c) => c.displayCode(names))
          .join(' → '),
    );
    if (title.length > BlendRecipe.maxTitleLength) {
      title = title.substring(0, BlendRecipe.maxTitleLength);
    }
    final DateTime now = DateTime.now();
    var failed = false;
    try {
      await recipes.save(
        BlendRecipe(
          id: now.microsecondsSinceEpoch.toString(),
          title: title,
          markerIds: _markerIds,
          createdAtEpochMs: now.millisecondsSinceEpoch,
        ),
      );
    } catch (_) {
      failed = true;
    }
    _saving = false;
    if (mounted) setState(() => _failed = failed);
  }

  void _showMarker(MarkerColor marker) {
    showInkSheet<void>(
      context: context,
      builder: (BuildContext context) => ToolsMarkerInfoSheet(
        marker: marker,
        owned: widget.ownedIds.contains(marker.colorId),
        nameDisplay: widget.scope.settings.nameDisplayMode,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final NameDisplayMode names = widget.scope.settings.nameDisplayMode;
    final BlendChartEntry entry = widget.entry;
    final List<String> roles = <String>[
      l10n.blendChartRoleLight,
      l10n.blendChartRoleMid,
      l10n.blendChartRoleDark,
    ];
    return Column(
      key: const ValueKey<String>('blend-chart-detail'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.only(
            right: widget.inSheet ? InkSpacing.sheetCloseClearance : 0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                AppTypography.caps(l10n.compactFamilyLabel(entry.family)),
                style: AppTypography.capsStyle.copyWith(color: ink.fg2),
              ),
              const SizedBox(height: InkSpacing.s4),
              Semantics(
                header: true,
                child: Text(
                  l10n.blendChartDetailTitle,
                  style: AppTypography.section.copyWith(color: ink.fg),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: InkSpacing.block),
        BlendStrip(
          entry: entry,
          height: _detailStripHeight,
          names: names,
          mixed: widget.mixed,
        ),
        const SizedBox(height: InkSpacing.s12),
        const Divider(height: 1),
        for (int i = 0; i < entry.colors.length; i++) ...<Widget>[
          _MarkerRow(
            key: ValueKey<String>(
              'blend-chart-marker-${entry.colors[i].colorId}',
            ),
            marker: entry.colors[i],
            role: roles[i],
            names: names,
            mixed: widget.mixed,
            onTap: () => _showMarker(entry.colors[i]),
          ),
          const Divider(height: 1),
        ],
        const SizedBox(height: InkSpacing.block),
        StreamBuilder<List<BlendRecipe>>(
          stream: widget.scope.blendRecipes.changes,
          initialData: widget.scope.blendRecipes.recipes,
          builder: (BuildContext context, AsyncSnapshot<List<BlendRecipe>> s) {
            final BlendRecipe? saved = _savedAs(
              s.data ?? const <BlendRecipe>[],
            );
            // One button in every state, so nothing moves when it changes.
            return InkButton(
              key: ValueKey<String>(
                saved == null ? 'blend-chart-save' : 'blend-chart-saved',
              ),
              label: saved != null
                  ? l10n.blendChartSaved
                  : _failed
                  ? l10n.blendChartSaveFailed
                  : l10n.blendChartSave,
              icon: saved != null ? InkIcons.check : InkIcons.bookmark,
              expand: true,
              onPressed: saved == null
                  ? _save
                  : () => BlendRecipePage.open(context, recipe: saved),
            );
          },
        ),
        const SizedBox(height: InkSpacing.s10),
        InkButton.secondary(
          key: const ValueKey<String>('blend-chart-open-palette'),
          label: l10n.blendChartOpenPalette,
          expand: true,
          onPressed: widget.onOpenPalette,
        ),
      ],
    );
  }
}

/// One marker of the blend: colour, code, name (and brand) and its role.
class _MarkerRow extends StatelessWidget {
  const _MarkerRow({
    super.key,
    required this.marker,
    required this.role,
    required this.names,
    required this.mixed,
    required this.onTap,
  });

  final MarkerColor marker;
  final String role;
  final NameDisplayMode names;
  final bool mixed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final String brand = brandLabel(
      context.l10n,
      MarkerBrand.fromId(marker.brandId),
    );
    return Semantics(
      button: true,
      excludeSemantics: true,
      onTap: onTap,
      label:
          '$role: ${marker.displayCode(names)}, '
          '${marker.displayName(names)}${mixed ? ', $brand' : ''}',
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkGeometry.rowTall),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
            child: Row(
              children: <Widget>[
                SwatchBlock(
                  hex: marker.hex,
                  size: InkGeometry.swatchRow,
                  own: marker.hasOwnColor,
                ),
                const SizedBox(width: InkSpacing.s12),
                Expanded(
                  // The name goes under the code when the two do not fit
                  // side by side: neither is ever cut.
                  child: Wrap(
                    spacing: InkSpacing.s10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 72),
                        child: Text(
                          marker.displayCode(names),
                          style: AppTypography.code.copyWith(color: ink.fg),
                        ),
                      ),
                      Text(
                        mixed
                            ? '${marker.displayName(names)} · $brand'
                            : marker.displayName(names),
                        style: AppTypography.secondary.copyWith(color: ink.fg2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: InkSpacing.s8),
                Text(
                  AppTypography.caps(role),
                  style: AppTypography.capsStyle.copyWith(color: ink.fg2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
