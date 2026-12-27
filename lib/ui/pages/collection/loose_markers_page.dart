import '../../../core/code_keys.dart';

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/collection_selection.dart';
import '../../../core/models.dart';
import '../../../data/data.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_search_field.dart';
import '../settings/dialogs.dart';
import 'collection_summary.dart';

/// "Add loose markers": every marker of the active brand with a search, a
/// tick per marker and "tick / untick what is in view". A marker that comes
/// with an owned set says "In your set" and cannot be ticked one by one.
///
/// For every brand but Ohuhu (no sets) it is the list of the markers
/// the user has. The list is the page's own scroll, never a scroll inside a
/// card.
class LooseMarkersPage extends StatefulWidget {
  const LooseMarkersPage({super.key, this.settings});

  /// Optional draft repository: onboarding only saves it when setup finishes.
  final AppSettingsRepository? settings;

  /// Key of the page body.
  static const Key pageKey = Key('loose-markers-page');

  /// "Tick all" asks first when it would tick more markers than this at once.
  static const int tickConfirmThreshold = 20;

  /// Pushes the page on the nearest navigator.
  static Future<void> open(BuildContext context) =>
      AppScope.push(context, const LooseMarkersPage());

  @override
  State<LooseMarkersPage> createState() => _LooseMarkersPageState();
}

class _LooseMarkersPageState extends State<LooseMarkersPage> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  AppScope? _scope;
  Stream<AppSettingsState>? _changes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppScope scope = AppScope.of(context);
    if (!identical(scope, _scope)) {
      _scope = scope;
      _changes = (widget.settings ?? scope.settings).changes;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppScope scope = _scope!;
    return StreamBuilder<AppSettingsState>(
      stream: _changes,
      initialData: (widget.settings ?? scope.settings).state,
      builder: (BuildContext context, AsyncSnapshot<AppSettingsState> s) {
        final AppSettingsState state =
            s.data ?? (widget.settings ?? scope.settings).state;
        return Scaffold(
          appBar: AppBar(
            title: Text(
              state.brand.hasRetailSets
                  ? context.l10n.collectionExtrasAddTitle
                  : context.l10n.collectionDecoMarkersTitle,
            ),
          ),
          body: InkReadableWidth(
            child: FutureBuilder<List<MarkerColor>>(
              future: scope.markers.loadColors(state.brand),
              builder:
                  (BuildContext context, AsyncSnapshot<List<MarkerColor>> c) {
                    if (!c.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return _content(context, scope, state, c.data!);
                  },
            ),
          ),
        );
      },
    );
  }

  Widget _content(
    BuildContext context,
    AppScope scope,
    AppSettingsState state,
    List<MarkerColor> catalog,
  ) {
    final InkColors ink = InkColors.of(context);
    final MarkerBrand brand = state.brand;
    final AppSettings settings = state.settings;
    final List<MarkerColor> range = brandRangeColors(
      colors: catalog,
      brand: brand,
    );
    final Set<String> extras = scopedCodesForBrand(
      settings.extraMarkerIds,
      brand.id,
    );
    final Set<String> setIds = brand.hasRetailSets
        ? settings.ownedSetIds
        : const <String>{};
    bool viaSet(MarkerColor c) => c.sets.any(setIds.contains);
    bool owned(MarkerColor c) =>
        isOwnedColor(c, ownedSetIds: setIds, extraCodes: extras);
    final List<MarkerColor> visible = range
        .where(_matches)
        .toList(growable: false);
    final List<MarkerColor> tickable = visible
        .where((MarkerColor c) => !viaSet(c))
        .toList(growable: false);
    // The loose markers on screen that the user owns: "Untick all" has
    // nothing to take out when there are none.
    final Set<String> ownedVisible = <String>{
      for (final MarkerColor c in visible)
        if (extras.contains(c.newCode.toUpperCase())) c.colorId,
    };
    // What "Tick all" would add: the tickable markers not ticked yet.
    final List<MarkerColor> toTick = tickable
        .where((MarkerColor c) => !owned(c))
        .toList(growable: false);
    final int inSets = range.where(viaSet).length;
    final int looseTicked = range
        .where((MarkerColor c) => !viaSet(c) && owned(c))
        .length;

    final List<Widget> top = <Widget>[
      Text(
        brand.hasRetailSets
            ? context.l10n.collectionExtrasHint
            : context.l10n.individualMarkersHint(brand),
        style: AppTypography.secondary.copyWith(color: ink.fg2),
      ),
      const SizedBox(height: InkSpacing.block),
      InkSearchField(
        controller: _search,
        hintText: context.l10n.collectionSearchHint,
        semanticLabel: context.l10n.collectionSearchHint,
        onChanged: (String v) =>
            setState(() => _query = v.trim().toLowerCase()),
      ),
      const SizedBox(height: InkSpacing.block),
      Row(
        children: <Widget>[
          Expanded(
            child: InkButton.secondary(
              key: const ValueKey<String>('collection-tick-visible'),
              label: context.l10n.collectionTickVisible,
              onPressed: tickable.isEmpty
                  ? null
                  : () => _tickAll(scope, tickable, toTick.length),
            ),
          ),
          const SizedBox(width: InkSpacing.buttonGap),
          Expanded(
            child: InkButton.secondary(
              key: const ValueKey<String>('collection-untick-visible'),
              label: context.l10n.collectionUntickVisible,
              onPressed: ownedVisible.isEmpty
                  ? null
                  : () => _untickVisible(scope, visible),
            ),
          ),
        ],
      ),
      if (_query.isNotEmpty) ...<Widget>[
        const SizedBox(height: InkSpacing.group),
        Text(
          context.l10n.collectionVisibleScope,
          key: const ValueKey<String>('collection-visible-scope'),
          style: AppTypography.secondary.copyWith(color: ink.fg2),
        ),
      ],
      const SizedBox(height: InkSpacing.group),
      Text(
        // With sets, the sets are not what is ticked here: say the two apart.
        brand.hasRetailSets
            ? context.l10n.collectionLooseTicked(looseTicked, inSets)
            : context.l10n.collectionOwnedCount(
                range.where(owned).length,
                range.length,
              ),
        key: const ValueKey<String>('collection-owned-count'),
        style: AppTypography.data.copyWith(color: ink.fg2),
      ),
      const SizedBox(height: InkSpacing.group),
    ];

    return CustomScrollView(
      key: LooseMarkersPage.pageKey,
      slivers: <Widget>[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            InkSpacing.group,
            InkSpacing.gutter,
            0,
          ),
          sliver: SliverList.list(children: top),
        ),
        if (visible.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.all(InkSpacing.gutter),
            sliver: SliverToBoxAdapter(
              child: Text(
                context.l10n.collectionNoResults,
                style: AppTypography.secondary.copyWith(color: ink.fg2),
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.only(bottom: InkSpacing.pageBottomOf(context)),
            sliver: SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (BuildContext context, int index) {
                final MarkerColor color = visible[index];
                final bool inSet = viaSet(color);
                return _MarkerRow(
                  key: ValueKey<String>('collection-marker-${color.newCode}'),
                  color: color,
                  owned: owned(color),
                  inSet: inSet,
                  onChanged: inSet
                      ? null
                      : (bool on) =>
                            _setExtras(scope, <MarkerColor>[color], add: on),
                );
              },
            ),
          ),
      ],
    );
  }

  bool _matches(MarkerColor color) {
    if (_query.isEmpty) return true;
    return codeContainsQuery(color.newCode, _query) ||
        codeContainsQuery(color.oldCode, _query) ||
        color.newName.toLowerCase().contains(_query) ||
        color.oldName.toLowerCase().contains(_query);
  }

  /// Ticks [colors]; asks first when [adding] of them are new and that is
  /// more than [LooseMarkersPage.tickConfirmThreshold] (a whole range at once
  /// is easy to do by mistake).
  Future<void> _tickAll(
    AppScope scope,
    List<MarkerColor> colors,
    int adding,
  ) async {
    if (adding > LooseMarkersPage.tickConfirmThreshold) {
      final bool ok = await confirmAction(
        context,
        title: context.l10n.collectionTickManyTitle(adding),
        body: context.l10n.collectionTickManyBody,
        confirmLabel: context.l10n.collectionTickVisible,
      );
      if (!ok || !mounted) return;
    }
    await _setExtras(scope, colors, add: true);
  }

  /// Takes the markers on screen out of the collection.
  ///
  /// It asks first: the markers of a list are ticked one by one, and a tap
  /// on "Untick all" would take them all away at once.
  Future<void> _untickVisible(AppScope scope, List<MarkerColor> colors) async {
    final AppSettingsRepository repository = widget.settings ?? scope.settings;
    final Set<String> owned = _ownedNow(repository, colors);
    if (owned.isNotEmpty) {
      final bool ok = await confirmAction(
        context,
        title: context.l10n.collectionRemoveMarkersTitle(owned.length),
        body: context.l10n.collectionRemoveMarkersBody,
        confirmLabel: context.l10n.collectionRemoveConfirm,
      );
      if (!ok || !mounted) return;
    }
    await repository.removeExtraMarkerIds(owned);
  }

  /// Adds [colors] to the collection or takes them out of it.
  ///
  /// The change is applied to the collection the repository holds now, not
  /// to the copy this page was built with: markers the user imported in
  /// between are never lost.
  Future<void> _setExtras(
    AppScope scope,
    List<MarkerColor> colors, {
    required bool add,
  }) {
    final AppSettingsRepository repository = widget.settings ?? scope.settings;
    final Set<String> ids = <String>{
      for (final MarkerColor color in colors) color.colorId,
    };
    return add
        ? repository.addExtraMarkerIds(ids)
        : repository.removeExtraMarkerIds(ids);
  }

  /// The ids of [colors] the user owns right now: the collection of the
  /// repository at this moment, not the copy the page was built with.
  Set<String> _ownedNow(
    AppSettingsRepository repository,
    List<MarkerColor> colors,
  ) {
    if (colors.isEmpty) return const <String>{};
    final Set<String> extras = scopedCodesForBrand(
      repository.settings.extraMarkerIds,
      colors.first.brandId,
    );
    return <String>{
      for (final MarkerColor color in colors)
        if (extras.contains(color.newCode.toUpperCase())) color.colorId,
    };
  }
}

/// One marker of the list: swatch, code and name, and a tick. A marker that
/// comes with an owned set says "In your set" instead of the tick.
class _MarkerRow extends StatelessWidget {
  const _MarkerRow({
    super.key,
    required this.color,
    required this.owned,
    required this.inSet,
    required this.onChanged,
  });

  final MarkerColor color;
  final bool owned;
  final bool inSet;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return MergeSemantics(
      child: InkWell(
        onTap: onChanged == null ? null : () => onChanged!(!owned),
        child: Container(
          constraints: const BoxConstraints(minHeight: InkGeometry.target),
          padding: const EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            InkSpacing.s4,
            InkSpacing.s8,
            InkSpacing.s4,
          ),
          child: Row(
            children: <Widget>[
              SwatchBlock(
                hex: color.hex,
                size: InkGeometry.swatchMd,
                radius: InkRadii.xs,
                own: color.hasOwnColor,
              ),
              const SizedBox(width: InkSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      color.newCode,
                      style: AppTypography.code.copyWith(color: ink.fg),
                    ),
                    Text(
                      color.newName,
                      style: AppTypography.secondary.copyWith(color: ink.fg2),
                    ),
                  ],
                ),
              ),
              if (inSet)
                Padding(
                  padding: const EdgeInsets.only(right: InkSpacing.s8),
                  child: Text(
                    context.l10n.collectionInYourSets,
                    key: ValueKey<String>('collection-in-set-${color.newCode}'),
                    maxLines: 1,
                    softWrap: false,
                    style: AppTypography.secondary.copyWith(color: ink.fg2),
                  ),
                )
              else
                Checkbox(
                  value: owned,
                  onChanged: (bool? v) => onChanged!(v ?? false),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
