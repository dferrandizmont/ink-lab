import '../../widgets/brand_label.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/brand_equivalents.dart';
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_chip.dart';
import '../../widgets/ink_disclosure.dart';
import '../../widgets/skeleton_block.dart';

/// Looks up the closest markers of the other brands for [marker].
///
/// [onlyMine] limits the search to the markers the user owns and has not run
/// dry. The lookup is asynchronous so the page can read the other brands'
/// catalogues and measure about a thousand colours off the build path.
typedef BrandEquivalentsLoader = Future<List<BrandEquivalentGroup>> Function(
  MarkerColor marker, {
  required bool onlyMine,
});

/// The ids of the brands the user owns at least one marker of.
typedef OwnedBrandsLoader = Future<Set<String>> Function();

/// "In other brands": the closest markers of every other brand to a marker,
/// with how close each one is, and a switch to keep only the user's own.
///
/// With fifteen brands the section does not list them all at once. The
/// brands the user owns markers of come first, each a closed group that shows
/// its best match (opening it shows the three closest); then one disclosure,
/// "All brands (N)", holds one compact row per brand, the closest brand
/// first. Which groups are open is kept here, and forgotten when the marker
/// changes.
///
/// The answer is computed once per marker (and per switch position): the
/// future is kept in the state, so rebuilding the sheet around the section
/// (a favourite toggled, a colour edited elsewhere) never measures again.
class BrandEquivalentsSection extends StatefulWidget {
  const BrandEquivalentsSection({
    super.key,
    required this.marker,
    required this.loader,
    required this.onSelect,
    this.ownedBrands,
    this.catalogChanges,
    this.catalogRevision,
    this.collectionSignature,
    this.driedRevision,
  });

  /// The marker the section is about.
  final MarkerColor marker;

  /// Where the answer comes from.
  final BrandEquivalentsLoader loader;

  /// Called when a result is tapped.
  final ValueChanged<MarkerColor> onSelect;

  /// Which brands the user owns markers of, to show those first. Without it
  /// every brand is in the list of all brands.
  final OwnedBrandsLoader? ownedBrands;

  /// Fires when the colours of the catalogue may have changed
  /// (`MarkerRepository.catalogChanges`); with [catalogRevision], the section
  /// measures again when the revision moved, even while its marker stays.
  final Stream<void>? catalogChanges;

  /// The catalogue revision now (`MarkerRepository.catalogRevision`).
  final int Function()? catalogRevision;

  /// Changes when the owned or usable markers used by the section change.
  final Object? collectionSignature;

  /// Changes when a marker runs dry or becomes usable again.
  final int? driedRevision;

  @override
  State<BrandEquivalentsSection> createState() =>
      _BrandEquivalentsSectionState();
}

class _BrandEquivalentsSectionState extends State<BrandEquivalentsSection>
    with AutomaticKeepAliveClientMixin {
  bool _expanded = false;
  bool _onlyMine = false;
  Future<_Loaded?>? _future;

  /// The catalogue revision [_future] was started at.
  int? _revision;
  StreamSubscription<void>? _catalogWatch;

  @override
  bool get wantKeepAlive => _expanded;

  /// Starts measuring, and remembers the catalogue revision it starts from.
  void _measure() {
    _revision = widget.catalogRevision?.call();
    _future = _load();
  }

  @override
  void dispose() {
    unawaited(_catalogWatch?.cancel());
    super.dispose();
  }

  void _watchCatalog() {
    unawaited(_catalogWatch?.cancel());
    _catalogWatch = widget.catalogChanges?.listen((_) {
      final int? revision = widget.catalogRevision?.call();
      if (!mounted || !_expanded || revision == _revision) return;
      setState(_measure);
    });
  }

  void _toggleExpanded() {
    setState(() {
      _expanded = !_expanded;
      if (_expanded) {
        _measure();
        _watchCatalog();
      } else {
        unawaited(_catalogWatch?.cancel());
        _catalogWatch = null;
        _future = null;
      }
    });
    updateKeepAlive();
  }

  /// The brands whose group is open.
  final Set<String> _open = <String>{};

  /// Whether the list of all brands is open.
  bool _allOpen = false;

  Future<Set<String>> _loadOwnedBrands() async {
    try {
      return await widget.ownedBrands?.call() ?? <String>{};
    } catch (_) {
      return <String>{};
    }
  }

  Future<_Loaded?> _load() async {
    final Future<Set<String>> owned = _loadOwnedBrands();
    try {
      final List<BrandEquivalentGroup> groups = await widget.loader(
        widget.marker,
        onlyMine: _onlyMine,
      );
      return _Loaded(groups, await owned);
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(BrandEquivalentsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool markerChanged =
        oldWidget.marker.colorId != widget.marker.colorId ||
        oldWidget.marker.hex != widget.marker.hex;
    if (markerChanged) {
      // The groups of the old marker are closed: the new ones start closed.
      _open.clear();
      _allOpen = false;
    }
    if (!_expanded) return;
    final bool sourceChanged = !identical(
      oldWidget.catalogChanges,
      widget.catalogChanges,
    );
    if (sourceChanged) _watchCatalog();
    if (markerChanged ||
        sourceChanged ||
        _revision != widget.catalogRevision?.call() ||
        oldWidget.collectionSignature != widget.collectionSignature ||
        (_onlyMine && oldWidget.driedRevision != widget.driedRevision)) {
      _measure();
    }
  }

  void _setOnlyMine(bool value) {
    setState(() {
      _onlyMine = value;
      _measure();
    });
  }

  void _toggle(String brandId) {
    setState(() {
      if (!_open.remove(brandId)) _open.add(brandId);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return InkDisclosure(
      headerKey: const ValueKey<String>('swatch-equivalents-disclosure'),
      title: context.l10n.swatchesOtherBrandsTitle,
      expanded: _expanded,
      onToggle: _toggleExpanded,
      padding: EdgeInsets.zero,
      child: _expanded ? _buildContent(context) : const SizedBox.shrink(),
    );
  }

  Widget _buildContent(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Column(
      key: const ValueKey<String>('swatch-brand-equivalents'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: InkChip(
            key: const ValueKey<String>('swatch-equivalents-only-mine'),
            label: context.l10n.swatchesOtherBrandsOnlyMine,
            selected: _onlyMine,
            onSelected: _setOnlyMine,
          ),
        ),
        const SizedBox(height: InkSpacing.block),
        FutureBuilder<_Loaded?>(
          future: _future,
          builder: (BuildContext context, AsyncSnapshot<_Loaded?> snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SkeletonBlock(height: InkGeometry.skeletonList);
            }
            final _Loaded? loaded = snapshot.data;
            if (loaded == null) {
              return _note(
                context,
                ink,
                'swatch-equivalents-failed',
                context.l10n.swatchesOtherBrandsFailed,
              );
            }
            final List<BrandEquivalentGroup> groups = <BrandEquivalentGroup>[
              for (final BrandEquivalentGroup g in loaded.groups)
                if (g.matches.isNotEmpty) g,
            ];
            if (groups.isEmpty) {
              return _note(
                context,
                ink,
                'swatch-equivalents-empty',
                _onlyMine
                    ? context.l10n.swatchesOtherBrandsNoneMine
                    : context.l10n.swatchesOtherBrandsNone,
              );
            }
            // The user's brands first, the closest one first.
            final List<BrandEquivalentGroup> yours = <BrandEquivalentGroup>[
              for (final BrandEquivalentGroup g in groups)
                if (loaded.ownedBrandIds.contains(g.brandId)) g,
            ]..sort(_byDistance);
            // With "Only mine" every brand is the user's: the list of all
            // brands would only repeat them.
            final bool showAll = !_onlyMine;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (yours.isNotEmpty && showAll)
                  Padding(
                    padding: const EdgeInsets.only(bottom: InkSpacing.s4),
                    child: Text(
                      AppTypography.caps(context.l10n.swatchesOtherBrandsYours),
                      style: AppTypography.capsStyle.copyWith(color: ink.fg2),
                    ),
                  ),
                for (final BrandEquivalentGroup group in yours)
                  _BrandGroup(
                    group: group,
                    expanded: _open.contains(group.brandId),
                    onToggle: () => _toggle(group.brandId),
                    onSelect: widget.onSelect,
                  ),
                if (showAll) ...<Widget>[
                  if (yours.isNotEmpty)
                    const SizedBox(height: InkSpacing.group),
                  _AllBrands(
                    groups: <BrandEquivalentGroup>[...groups]
                      ..sort(_byDistance),
                    expanded: _allOpen,
                    onToggle: () => setState(() => _allOpen = !_allOpen),
                    onSelect: widget.onSelect,
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _note(BuildContext context, InkColors ink, String key, String text) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
        child: Text(
          text,
          key: ValueKey<String>(key),
          style: AppTypography.secondary.copyWith(color: ink.fg2),
        ),
      );
}

/// What the section reads: the groups and the brands the user owns.
final class _Loaded {
  const _Loaded(this.groups, this.ownedBrandIds);

  final List<BrandEquivalentGroup> groups;
  final Set<String> ownedBrandIds;
}

/// Closest brand first; the brands keep the app's order among equals.
int _byDistance(BrandEquivalentGroup a, BrandEquivalentGroup b) =>
    a.matches.first.deltaE.compareTo(b.matches.first.deltaE);

/// "All brands (N)": one closed disclosure with one compact row per brand,
/// the closest first. A row is the brand, the closest marker of it, its
/// colour and how close it is; tapping it opens that marker.
class _AllBrands extends StatelessWidget {
  const _AllBrands({
    required this.groups,
    required this.expanded,
    required this.onToggle,
    required this.onSelect,
  });

  final List<BrandEquivalentGroup> groups;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<MarkerColor> onSelect;

  @override
  Widget build(BuildContext context) {
    return InkDisclosure(
      key: const ValueKey<String>('swatch-equivalents-all'),
      title: context.l10n.swatchesAllBrands(groups.length),
      expanded: expanded,
      onToggle: onToggle,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final BrandEquivalentGroup group in groups)
            _BrandRow(group: group, onSelect: onSelect),
        ],
      ),
    );
  }
}

/// One brand of the list of all brands: swatch, brand, code and distance.
class _BrandRow extends StatelessWidget {
  const _BrandRow({required this.group, required this.onSelect});

  final BrandEquivalentGroup group;
  final ValueChanged<MarkerColor> onSelect;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final BrandEquivalent best = group.matches.first;
    final MarkerColor color = best.color;
    final String quality = l10n.matchQualityLabel(best.deltaE);
    return Semantics(
      button: true,
      excludeSemantics: true,
      label:
          '${brandLabel(context.l10n, group.brand)}, ${color.newCode}, '
          '${l10n.commonDeltaE(best.deltaE)}, $quality',
      child: InkWell(
        key: ValueKey<String>('swatch-equivalents-row-${group.brandId}'),
        onTap: () => onSelect(color),
        borderRadius: InkRadii.cellRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkGeometry.target),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: InkSpacing.s4),
            child: Row(
              children: <Widget>[
                SwatchBlock(
                  hex: color.hex,
                  size: InkGeometry.swatchRow,
                  own: color.hasOwnColor,
                ),
                const SizedBox(width: InkSpacing.s10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        brandLabel(context.l10n, group.brand),
                        style: AppTypography.secondary.copyWith(color: ink.fg),
                      ),
                      Wrap(
                        spacing: InkSpacing.s8,
                        children: <Widget>[
                          Text(
                            color.newCode,
                            style: AppTypography.code.copyWith(color: ink.fg),
                          ),
                          Text(
                            l10n.commonDeltaE(best.deltaE),
                            style: AppTypography.data.copyWith(color: ink.fg2),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The closest markers of one brand: a closed group that shows its best
/// match, and the three of them when it is opened.
class _BrandGroup extends StatelessWidget {
  const _BrandGroup({
    required this.group,
    required this.expanded,
    required this.onToggle,
    required this.onSelect,
  });

  final BrandEquivalentGroup group;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<MarkerColor> onSelect;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final BrandEquivalent best = group.matches.first;
    final MarkerColor color = best.color;
    return InkDisclosure(
      key: ValueKey<String>('swatch-equivalents-${group.brandId}'),
      title: AppTypography.caps(brandLabel(context.l10n, group.brand)),
      leading: SwatchBlock(
        hex: color.hex,
        size: InkGeometry.swatchInline,
        radius: InkRadii.xs,
      ),
      subtitleWidget: Row(
        children: <Widget>[
          Text(
            color.newCode,
            style: AppTypography.code.copyWith(color: ink.fg),
          ),
          const SizedBox(width: InkSpacing.s8),
          Expanded(child: InkQualityText(best.deltaE)),
        ],
      ),
      semanticLabel:
          '${brandLabel(context.l10n, group.brand)}, ${color.newCode}, '
          '${l10n.commonDeltaE(best.deltaE)}',
      expanded: expanded,
      onToggle: onToggle,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final BrandEquivalent match in group.matches.take(3))
            _EquivalentRow(match: match, onTap: () => onSelect(match.color)),
        ],
      ),
    );
  }
}

/// One result: swatch, code, name and distance, at least 48 high.
class _EquivalentRow extends StatelessWidget {
  const _EquivalentRow({required this.match, required this.onTap});

  final BrandEquivalent match;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final MarkerColor color = match.color;
    final String quality = context.l10n.matchQualityLabel(match.deltaE);
    return Semantics(
      button: true,
      excludeSemantics: true,
      label:
          '${brandLabel(context.l10n, MarkerBrand.fromId(color.brandId))}, '
          '${context.l10n.swatchesAlternativeSemantics(color.newCode, color.newName, match.deltaE)}, '
          '$quality',
      child: InkWell(
        key: ValueKey<String>('swatch-equivalent-${color.colorId}'),
        onTap: onTap,
        borderRadius: InkRadii.cellRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkGeometry.target),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: InkSpacing.s4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                SwatchBlock(
                  hex: color.hex,
                  size: InkGeometry.swatchRow,
                  own: color.hasOwnColor,
                ),
                const SizedBox(width: InkSpacing.s10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        color.newCode,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.code.copyWith(color: ink.fg),
                      ),
                      Text(
                        color.newName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.secondary.copyWith(color: ink.fg2),
                      ),
                      const SizedBox(height: InkSpacing.s2),
                      InkQualityText(match.deltaE),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
