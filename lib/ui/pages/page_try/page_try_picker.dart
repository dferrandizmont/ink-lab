import '../../widgets/brand_label.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/collection_selection.dart';
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/text_size.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_search_field.dart';
import '../../widgets/ink_segmented.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/page_header.dart';
import '../../widgets/palette_strip.dart';
import 'page_try_colors.dart';
import 'page_try_marker_grid.dart';
import 'page_try_metrics.dart';
import 'page_try_session.dart';

/// The marker chosen, with its code, brand and name, and the ones used last.
/// Everything that grows lives in the sheet behind "Colours".
class PageTryColorDock extends StatelessWidget {
  const PageTryColorDock({
    super.key,
    required this.session,
    required this.nameDisplay,
    required this.onOpen,
  });

  final PageTrySession session;
  final NameDisplayMode nameDisplay;
  final VoidCallback onOpen;

  /// How many recent markers the dock keeps.
  static const int slots = PageTrySession.recentLimit;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    final MarkerColor? marker = session.selected;
    // At the usual text size the dock is what it always was: the code on one
    // line and the name on two, cut with an ellipsis (the whole label is in
    // its semantics), in a box of exactly that height, so no marker, short or
    // long, changes anything. At a large size the label wraps whole.
    final bool normal = pageTryTextScale(context) <= _normalText;
    final int? codeLines = normal ? 1 : null;
    final int? nameLines = normal ? 2 : null;
    final TextOverflow overflow = normal
        ? TextOverflow.ellipsis
        : TextOverflow.clip;
    final Widget current = marker == null
        ? Text(
            t.pageTryNoColor,
            maxLines: nameLines,
            overflow: overflow,
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                marker.displayCode(nameDisplay),
                maxLines: codeLines,
                overflow: overflow,
                style: AppTypography.code.copyWith(color: ink.fg),
              ),
              // The brand and the name share the lines under the code.
              Text.rich(
                maxLines: nameLines,
                overflow: overflow,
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
                      text: '  ${marker.displayName(nameDisplay)}',
                      style: AppTypography.secondary.copyWith(color: ink.fg2),
                    ),
                  ],
                ),
              ),
            ],
          );
    final Widget swatch = Semantics(
      button: true,
      label: marker == null
          ? t.pageTryNoColor
          : t.pageTryCurrentColor(
              marker.displayCode(nameDisplay),
              marker.displayName(nameDisplay),
            ),
      child: InkWell(
        key: const ValueKey<String>('page-try-current'),
        onTap: onOpen,
        borderRadius: InkRadii.controlRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkGeometry.target),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SwatchBlock(
                key: const ValueKey<String>('page-try-current-swatch'),
                hex: marker?.hex ?? ink.unknownSwatchHex,
                size: InkGeometry.target,
                own: marker?.hasOwnColor ?? false,
              ),
              const SizedBox(width: InkSpacing.s12),
            ],
          ),
        ),
      ),
    );
    // The room of the worst case whether there is a colour or not: choosing
    // the first colour, or a longer name, moves nothing. At the usual size it
    // is the code on one line and the name on two, exactly. At a large size it
    // is that or what the longest labels of the catalogue need at this width,
    // whichever is more (within reason), and it does not depend on which
    // marker is chosen.
    final double usual =
        pageTryLinesHeight(context, AppTypography.code) +
        pageTryLinesHeight(context, AppTypography.secondary, lines: 2);
    Widget info(double width) => Expanded(
      child: normal
          ? SizedBox(
              key: const ValueKey<String>('page-try-current-info'),
              height: usual,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: current,
              ),
            )
          : ConstrainedBox(
              key: const ValueKey<String>('page-try-current-info'),
              constraints: BoxConstraints(
                minHeight: math.max(
                  usual,
                  math.min(
                    _catalogueLabels(
                      context,
                      session,
                      nameDisplay,
                      width,
                    ).height,
                    MediaQuery.sizeOf(context).height * 0.30,
                  ),
                ),
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: current,
              ),
            ),
    );
    Widget coloursButton({required bool expand}) => InkButton(
      key: const ValueKey<String>('page-try-open-colours'),
      variant: InkButtonVariant.smallSecondary,
      label: t.pageTryColours,
      icon: InkIcons.droplet,
      expand: expand,
      onPressed: onOpen,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) {
            // The button takes its label, the 16 dp glyph and its gap, and
            // 14 dp of padding on each side; what is left must hold the code
            // of a marker (up to six characters) beside the swatch, or the
            // button goes under them, across the whole width.
            final double button =
                pageTryTextWidth(
                  context,
                  t.pageTryColours,
                  AppTypography.button,
                ) +
                16 +
                8 +
                28 +
                2;
            // The least the words of the markers need beside the swatch: the
            // longest word of the longest labels of the catalogue (a label
            // wraps between words), and never less than a short code. At the
            // usual size the button is always beside them, as it always was.
            final double room =
                box.maxWidth -
                InkGeometry.target -
                InkSpacing.s12 -
                InkSpacing.s8 -
                button;
            final double code = normal
                ? 0
                : math.max(
                    pageTryTextWidth(context, '0000', AppTypography.code),
                    _catalogueLabels(
                      context,
                      session,
                      nameDisplay,
                      math.max(1, room),
                    ).word,
                  );
            if (room >= code) {
              return Row(
                children: <Widget>[
                  swatch,
                  info(room),
                  const SizedBox(width: InkSpacing.s8),
                  coloursButton(expand: false),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    swatch,
                    info(box.maxWidth - InkGeometry.target - InkSpacing.s12),
                  ],
                ),
                const SizedBox(height: InkSpacing.s8),
                coloursButton(expand: true),
              ],
            );
          },
        ),
        const SizedBox(height: InkSpacing.s8),
        // One row of fixed squares, as many as are kept: the row scrolls
        // when they do not all fit, and its last square shows only in part so
        // that it can be seen.
        SizedBox(
          height: InkGeometry.target,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.zero,
            itemCount: slots,
            separatorBuilder: (BuildContext context, int index) =>
                const SizedBox(width: InkSpacing.s8),
            itemBuilder: (BuildContext context, int index) => SizedBox.square(
              dimension: InkGeometry.target,
              child: _RecentSlot(session, index, nameDisplay),
            ),
          ),
        ),
      ],
    );
  }
}

/// Up to this much text scale the dock is the one it always was.
const double _normalText = 1.15;

/// The labels of the catalogue that need the most room in the dock, in [mode]:
/// the longest by their characters and those with the widest word (by its
/// characters). Found once per collection and mode.
final Expando<Map<NameDisplayMode, List<MarkerColor>>> _longestLabels =
    Expando<Map<NameDisplayMode, List<MarkerColor>>>();

List<MarkerColor> _longestMarkers(
  PageTrySession session,
  NameDisplayMode mode,
) {
  final PageTryCollection? collection = session.collection;
  if (collection == null) return const <MarkerColor>[];
  return (_longestLabels[collection] ??=
      <NameDisplayMode, List<MarkerColor>>{})[mode] ??= () {
    int size(MarkerColor c) =>
        c.displayCode(mode).length + c.displayName(mode).length;
    int word(MarkerColor c) {
      var longest = 0;
      for (final String w
          in '${c.displayCode(mode)} ${c.displayName(mode)}'.split(
            RegExp(r'\s+'),
          )) {
        longest = math.max(longest, w.length);
      }
      return longest;
    }

    final List<MarkerColor> all = <MarkerColor>[
      for (final List<MarkerColor> colors in collection.catalogues.values)
        ...colors,
    ];
    return <MarkerColor>{
      ...(List<MarkerColor>.of(
            all,
          )..sort((MarkerColor a, MarkerColor b) => size(b).compareTo(size(a))))
          .take(24),
      ...(List<MarkerColor>.of(
            all,
          )..sort((MarkerColor a, MarkerColor b) => word(b).compareTo(word(a))))
          .take(24),
    }.toList(growable: false);
  }();
}

/// What the longest labels of the catalogue need in the dock at [width]: the
/// height of the tallest and the width of the widest word. Measured once for
/// each collection, mode, width and text setting, not on every rebuild.
final Expando<Map<Object, ({double height, double word})>> _labelCache =
    Expando<Map<Object, ({double height, double word})>>();

({double height, double word}) _catalogueLabels(
  BuildContext context,
  PageTrySession session,
  NameDisplayMode mode,
  double width,
) {
  final PageTryCollection? collection = session.collection;
  if (collection == null) return (height: 0, word: 0);
  final Map<Object, ({double height, double word})> cache =
      _labelCache[collection] ??= <Object, ({double height, double word})>{};
  return cache[(mode, width, pageTryMeasureScope(context))] ??= () {
    double height = 0;
    double word = 0;
    for (final MarkerColor c in _longestMarkers(session, mode)) {
      height = math.max(
        height,
        pageTryMarkerLabelHeight(context, c, mode, width),
      );
      word = math.max(
        word,
        math.max(
          pageTryLongestWord(context, c.displayCode(mode), AppTypography.code),
          pageTryLongestWord(
            context,
            c.displayName(mode),
            AppTypography.secondary,
          ),
        ),
      );
    }
    return (height: height, word: word);
  }();
}

class _RecentSlot extends StatelessWidget {
  const _RecentSlot(this.session, this.index, this.nameDisplay);

  final PageTrySession session;
  final int index;
  final NameDisplayMode nameDisplay;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final List<MarkerColor> recents = session.recents;
    final MarkerColor? marker = index < recents.length ? recents[index] : null;
    if (marker == null) {
      // Empty slots keep their place, so the row never changes size.
      return ExcludeSemantics(
        child: AspectRatio(
          aspectRatio: 1,
          child: Padding(
            padding: const EdgeInsets.all(InkSpacing.s2),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: InkRadii.cellRadius,
                border: Border.all(color: ink.line),
              ),
            ),
          ),
        ),
      );
    }
    final bool selected = session.selected?.colorId == marker.colorId;
    return Semantics(
      button: true,
      selected: selected,
      label: context.l10n.pageTryRecentSlot(
        marker.displayCode(nameDisplay),
        marker.displayName(nameDisplay),
      ),
      child: InkWell(
        key: ValueKey<String>('page-try-recent-$index'),
        onTap: () => session.selectColor(marker),
        borderRadius: InkRadii.cellRadius,
        child: AspectRatio(
          aspectRatio: 1,
          // The same padding selected or not: the selection is a border drawn
          // over the swatch, so the swatch never changes size.
          child: Padding(
            padding: const EdgeInsets.all(InkSpacing.s2),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: InkRadii.cellRadius,
                border: selected
                    ? Border.all(color: ink.action, width: 2)
                    : null,
              ),
              child: SwatchBlock(
                hex: marker.hex,
                radius: InkRadii.cell,
                own: marker.hasOwnColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How much of the screen the sheet opens at: three quarters, or all of it
/// on a short screen (a phone on its side) with large text, where three
/// quarters would leave no room for the markers under the fields. At the
/// usual size it opens as it always did.
double _sheetStart(BuildContext context) =>
    MediaQuery.sizeOf(context).height < 500 &&
        inkLargeText(MediaQuery.textScalerOf(context))
    ? 1.0
    : 0.75;

/// Opens the sheet to choose the marker: where they come from, a brand and a
/// set or range to narrow them, and a search.
Future<void> showPageTryColorSheet(
  BuildContext context,
  PageTrySession session,
) {
  final AppScope scope = AppScope.of(context);
  return showInkDraggableSheet<void>(
    context: context,
    initial: _sheetStart(context),
    snaps: const <double>[0.75, 1.0],
    builder: (BuildContext context, ScrollController scroll) =>
        _ColourSheet(session: session, scope: scope, scroll: scroll),
  );
}

/// The same sheet, to choose the marker of one zone: touching a marker closes
/// the sheet and returns it, and the marker chosen for painting is left as it
/// was. [currentId] is the marker the zone has now, marked in the grid.
Future<MarkerColor?> showPageTryMarkerPicker(
  BuildContext context,
  PageTrySession session, {
  String? currentId,
}) {
  final AppScope scope = AppScope.of(context);
  return showInkDraggableSheet<MarkerColor>(
    context: context,
    initial: _sheetStart(context),
    snaps: const <double>[0.75, 1.0],
    builder: (BuildContext context, ScrollController scroll) => _ColourSheet(
      session: session,
      scope: scope,
      scroll: scroll,
      pick: true,
      currentId: currentId,
    ),
  );
}

class _ColourSheet extends StatefulWidget {
  const _ColourSheet({
    required this.session,
    required this.scope,
    required this.scroll,
    this.pick = false,
    this.currentId,
  });

  final PageTrySession session;
  final AppScope scope;
  final ScrollController scroll;

  /// Whether touching a marker returns it instead of choosing it to paint
  /// with.
  final bool pick;
  final String? currentId;

  @override
  State<_ColourSheet> createState() => _ColourSheetState();
}

class _ColourSheetState extends State<_ColourSheet> {
  final TextEditingController _query = TextEditingController();
  final MarkerGridCache _gridCache = MarkerGridCache();

  PageTrySession get session => widget.session;

  late PageTrySource _pickSource = session.source;
  late PageTryFilter _pickMine = session.mineFilter;
  late PageTryFilter _pickRange = session.rangeFilter;
  late PageTryPalette? _pickPalette = session.palette;

  PageTrySource get _source => widget.pick ? _pickSource : session.source;
  PageTryPalette? get _palette => widget.pick ? _pickPalette : session.palette;
  PageTryFilter get _rangeFilter {
    if (!widget.pick) return session.rangeFilter;
    final brand = session.collection?.defaultRangeBrand;
    return _pickRange.brand == null && brand != null
        ? _pickRange.withBrand(brand)
        : _pickRange;
  }

  PageTryFilter get _mineFilter => widget.pick ? _pickMine : session.mineFilter;

  void _setSource(PageTrySource source) {
    if (widget.pick) {
      setState(() => _pickSource = source);
    } else {
      session.setSource(source);
    }
  }

  void _setFilter(PageTryFilter filter, {required bool mine}) {
    if (widget.pick) {
      setState(() {
        if (mine) {
          _pickMine = filter;
        } else {
          _pickRange = filter;
        }
      });
    } else if (mine) {
      session.setMineFilter(filter);
    } else {
      session.setRangeFilter(filter);
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<MarkerColor> _listed() => pageTryFilterColors(
    widget.pick
        ? pageTrySourceColors(
            session.collection,
            _source,
            _mineFilter,
            _rangeFilter,
            _palette,
          )
        : session.sourceColors,
    PageTryFilter.all,
    query: _query.text,
  );

  PageTryFilter get _filter => switch (_source) {
    PageTrySource.mine => _mineFilter,
    PageTrySource.range => _rangeFilter,
    PageTrySource.palette => PageTryFilter.all,
  };

  // The brands a filter can choose from, with how many markers each holds.
  List<({MarkerBrand brand, int count})> _brandOptions() {
    final PageTryCollection? collection = session.collection;
    if (collection == null) return const <({MarkerBrand brand, int count})>[];
    final bool mine = _source == PageTrySource.mine;
    return <({MarkerBrand brand, int count})>[
      for (final MarkerBrand brand in MarkerBrand.values)
        // Custom markers are never a whole range.
        if (mine || !brand.isCustom)
          if ((mine
                  ? collection.mineOf(brand).length
                  : collection.rangeOf(brand).length)
              case final int count when count > 0)
            (brand: brand, count: count),
    ];
  }

  List<PageTryGroup> _groups() {
    final PageTryCollection? collection = session.collection;
    final MarkerBrand? brand = _filter.brand;
    if (collection == null || brand == null) return const <PageTryGroup>[];
    final bool mine = _source == PageTrySource.mine;
    return pageTryGroups(
      brand,
      mine ? collection.mineOf(brand) : collection.rangeOf(brand),
      onlySets: mine ? collection.ownedSetIds : null,
      customCatalog: widget.scope.markers.customCatalog,
    );
  }

  /// Whether the groups of [brand] are called sets (Ohuhu's retail sets, the
  /// user's own sets) and not ranges.
  bool _namesSets(MarkerBrand? brand) =>
      brand != null && (brand.hasRetailSets || brand.isCustom);

  String _groupLabel(AppLocalizations t, PageTryGroup group) =>
      group.set != null
      ? t.packSetFullLabel(group.set!)
      : group.lineLabel ?? group.id;

  Future<void> _chooseBrand() async {
    final AppLocalizations t = context.l10n;
    final bool mine = _source == PageTrySource.mine;
    final List<({MarkerBrand brand, int count})> options = _brandOptions();
    final PageTryChoice<MarkerBrand?>? picked =
        await showPageTryChoice<MarkerBrand?>(
          context: context,
          title: t.pageTryBrandField,
          selected: _filter.brand,
          options: <PageTryChoice<MarkerBrand?>>[
            if (mine)
              PageTryChoice<MarkerBrand?>(
                value: null,
                label: t.pageTryAllMyBrands,
                detail: t.collectionMarkers(
                  session.collection?.mine.length ?? 0,
                ),
              ),
            for (final ({MarkerBrand brand, int count}) o in options)
              PageTryChoice<MarkerBrand?>(
                value: o.brand,
                label: brandLabel(t, o.brand),
                detail: t.collectionMarkers(o.count),
              ),
          ],
        );
    if (picked == null || !mounted) return;
    _setFilter(_filter.withBrand(picked.value), mine: mine);
  }

  Future<void> _chooseGroup() async {
    final AppLocalizations t = context.l10n;
    final MarkerBrand? brand = _filter.brand;
    if (brand == null) return;
    final List<PageTryGroup> groups = _groups();
    final PageTryChoice<String?>? picked = await showPageTryChoice<String?>(
      context: context,
      title: _namesSets(brand) ? t.pageTrySetField : t.pageTryLineField,
      selected: _filter.group,
      options: <PageTryChoice<String?>>[
        PageTryChoice<String?>(
          value: null,
          label: _namesSets(brand) ? t.pageTryAllSets : t.pageTryAllRanges,
        ),
        for (final PageTryGroup group in groups)
          PageTryChoice<String?>(
            value: group.id,
            label: _groupLabel(t, group),
            detail: t.collectionMarkers(group.count),
          ),
      ],
    );
    if (picked == null || !mounted) return;
    _setFilter(
      _filter.withGroup(picked.value),
      mine: _source == PageTrySource.mine,
    );
  }

  Future<void> _choosePalette() async {
    final AppLocalizations t = context.l10n;
    final List<SavedPalette> saved = pageTrySavedPalettes(widget.scope);
    final PageTryPalette? tab = session.tabPalette;
    final Map<String, Future<PageTryPalette>> resolved =
        <String, Future<PageTryPalette>>{
          for (final SavedPalette p in saved)
            p.id: resolveSavedPalette(widget.scope, p),
        };
    final PageTryChoice<String?>? picked = await showPageTryChoice<String?>(
      context: context,
      title: t.pageTryPalettePick,
      selected: _palette?.id,
      empty: t.pageTryPaletteNone,
      options: <PageTryChoice<String?>>[
        if (tab != null)
          PageTryChoice<String?>(
            value: '',
            label: tab.name,
            detail: t.collectionMarkers(tab.colors.length),
            strip: <String>[for (final MarkerColor c in tab.colors) c.hex],
          ),
        for (final SavedPalette p in saved)
          PageTryChoice<String?>(
            value: p.id,
            label: p.name,
            detail: t.paletteSavedSubtitle(
              p.mixed
                  ? t.pageTryMixedBrands
                  : brandLabel(t, p.brandOf(p.colorCodes.first)),
              p.paletteSize,
            ),
            strip: <String>[
              for (final String code in p.colorCodes) ?_hexOfSaved(p, code),
            ],
          ),
      ],
    );
    if (picked == null || !mounted) return;
    final palette = picked.value == '' ? tab : await resolved[picked.value];
    if (palette == null || !mounted) return;
    if (widget.pick) {
      setState(() {
        _pickSource = PageTrySource.palette;
        _pickPalette = palette;
      });
    } else {
      session.loadPalette(palette);
    }
  }

  // The strip of a saved palette needs the catalogue; the rows use the colours
  // the session already holds, or a neutral when it has not read them yet.
  String? _hexOfSaved(SavedPalette palette, String code) {
    final PageTryCollection? collection = session.collection;
    if (collection == null) return null;
    final String id = palette.colorIdFor(code).toUpperCase();
    for (final MarkerColor c
        in collection.catalogues[palette.brandOf(code)] ??
            const <MarkerColor>[]) {
      if (c.colorId.toUpperCase() == id) return c.hex;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (BuildContext context, _) {
        final AppLocalizations t = context.l10n;
        final InkColors ink = InkColors.of(context);
        final NameDisplayMode names = widget.scope.settings.nameDisplayMode;
        final List<MarkerColor> listed = _listed();
        final bool mixed = hasMixedBrands(listed);
        final PageTrySource source = _source;
        final MarkerBrand? brand = _filter.brand;
        final bool hasGroups = brand != null && _groups().isNotEmpty;
        final TextScaler scaler = MediaQuery.textScalerOf(context);
        final bool large = inkLargeText(scaler);
        // Every language's own words, for what must not depend on the
        // language (stacked or not); only needed with large text.
        final List<AppLocalizations> languages = large
            ? <AppLocalizations>[
                for (final Locale locale in AppLocalizations.supportedLocales)
                  lookupAppLocalizations(locale),
              ]
            : const <AppLocalizations>[];
        // What the grid measures, taken once per build (not per scroll); the
        // usual grid needs only whether the brands are mixed.
        final MarkerGridInputs gridInputs = large
            ? MarkerGridInputs.of(listed, mixed: mixed)
            : MarkerGridInputs(
                mixed: mixed,
                widest: '',
                longestOfBrand: const <String, String>{},
              );
        final double noteHeight =
            scaler.scale(AppTypography.secondary.fontSize!) *
            AppTypography.secondary.height! *
            2;
        final String note = switch (source) {
          PageTrySource.mine => t.collectionMarkers(listed.length),
          PageTrySource.range => t.pageTryRangeNote,
          PageTrySource.palette =>
            _palette == null
                ? t.pageTryPaletteNone
                : t.collectionMarkers(_palette!.colors.length),
        };
        // The sheet, for a list [width] wide. With large text the cells depend
        // on the width, so it is built inside a [_WidthMemo]: scrolling and
        // dragging the sheet do not build it (nor its cells) again. At the
        // usual size the grid needs no width at all.
        Widget scrollView(double width) {
          final MarkerGridLayout? grid = listed.isEmpty
              ? null
              : _gridCache.of(
                  crossAxisExtent: width,
                  inputs: gridInputs,
                  text: MarkerGridText.of(context),
                );
          return CustomScrollView(
            controller: widget.scroll,
            slivers: <Widget>[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(
                    right: InkSpacing.sheetCloseClearance + InkSpacing.s8,
                  ),
                  child: InkSectionHeading(
                    widget.pick ? t.pageTryChangeMarker : t.pageTryColours,
                  ),
                ),
              ),
              const SliverToBoxAdapter(
                child: SizedBox(height: InkSpacing.headingGap),
              ),
              SliverToBoxAdapter(
                child: InkSegmented<PageTrySource>(
                  key: const ValueKey<String>('page-try-source'),
                  expand: true,
                  stackIfCramped: true,
                  stackAlsoFor: <List<String>>[
                    for (final AppLocalizations l in languages)
                      <String>[
                        l.pageTrySourceMine,
                        l.pageTrySourceRange,
                        l.pageTrySourcePalette,
                      ],
                  ],
                  semanticLabel: t.pageTryColours,
                  segments: <InkSegment<PageTrySource>>[
                    InkSegment<PageTrySource>(
                      value: PageTrySource.mine,
                      label: t.pageTrySourceMine,
                    ),
                    InkSegment<PageTrySource>(
                      value: PageTrySource.range,
                      label: t.pageTrySourceRange,
                    ),
                    InkSegment<PageTrySource>(
                      value: PageTrySource.palette,
                      label: t.pageTrySourcePalette,
                    ),
                  ],
                  selected: source,
                  onChanged: _setSource,
                ),
              ),
              const SliverToBoxAdapter(
                child: SizedBox(height: InkSpacing.group),
              ),
              SliverToBoxAdapter(
                // The hint is one line: at a large text size the field makes
                // it smaller instead of dropping it (it also keeps its
                // spoken label).
                child: InkSearchField(
                  key: const ValueKey<String>('page-try-search'),
                  controller: _query,
                  hintText: t.pageTrySearch,
                  semanticLabel: t.pageTrySearch,
                  onChanged: (_) => setState(() {}),
                  onClear: () => setState(() {}),
                ),
              ),
              const SliverToBoxAdapter(
                child: SizedBox(height: InkSpacing.group),
              ),
              SliverToBoxAdapter(
                // Two equal fields in every source, so the row is the same
                // height whatever the source or the language says. When a word
                // of one would not fit its half, they go one above the other.
                child: _FieldPair(
                  probes: <({String label, String value})>[
                    for (final AppLocalizations l
                        in languages) ...<({String label, String value})>[
                      (
                        label: l.pageTrySourcePalette,
                        value: l.pageTryPalettePick,
                      ),
                      (label: l.pageTryColours, value: l.collectionMarkers(0)),
                      (label: l.pageTryBrandField, value: l.pageTryAllMyBrands),
                      (label: l.pageTrySetField, value: l.pageTryAllSets),
                      (label: l.pageTryLineField, value: l.pageTryAllRanges),
                    ],
                  ],
                  first: source == PageTrySource.palette
                      ? _FieldSpec(
                          key: const ValueKey<String>('page-try-palette-field'),
                          label: t.pageTrySourcePalette,
                          value: _palette?.name ?? t.pageTryPalettePick,
                          onTap: _choosePalette,
                        )
                      : _FieldSpec(
                          key: const ValueKey<String>('page-try-brand-field'),
                          label: t.pageTryBrandField,
                          value: brand == null
                              ? t.pageTryAllMyBrands
                              : brandLabel(t, brand),
                          onTap: _chooseBrand,
                        ),
                  second: source == PageTrySource.palette
                      ? _FieldSpec(
                          key: const ValueKey<String>('page-try-count-field'),
                          label: t.pageTryColours,
                          value: t.collectionMarkers(listed.length),
                          onTap: null,
                        )
                      : _FieldSpec(
                          key: const ValueKey<String>('page-try-group-field'),
                          label: _namesSets(brand)
                              ? t.pageTrySetField
                              : t.pageTryLineField,
                          value: _filter.group == null || !hasGroups
                              ? (_namesSets(brand)
                                    ? t.pageTryAllSets
                                    : t.pageTryAllRanges)
                              : _groupLabel(
                                  t,
                                  _groups().firstWhere(
                                    (PageTryGroup g) => g.id == _filter.group,
                                    orElse: () => PageTryGroup(
                                      id: _filter.group!,
                                      count: 0,
                                      lineLabel: _filter.group,
                                    ),
                                  ),
                                ),
                          onTap: hasGroups ? _chooseGroup : null,
                        ),
                ),
              ),
              const SliverToBoxAdapter(
                child: SizedBox(height: InkSpacing.group),
              ),
              SliverToBoxAdapter(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: noteHeight),
                  child: Text(
                    note,
                    key: const ValueKey<String>('page-try-note'),
                    style: AppTypography.secondary.copyWith(color: ink.fg2),
                  ),
                ),
              ),
              const SliverToBoxAdapter(
                child: SizedBox(height: InkSpacing.group),
              ),
              if (listed.isEmpty)
                SliverToBoxAdapter(
                  child: _NothingToShow(
                    source: _source,
                    palette: _palette,
                    noneOwned: session.collection?.mine.isEmpty ?? true,
                    openRange: () => _setSource(PageTrySource.range),
                    searching: _query.text.trim().isNotEmpty,
                  ),
                )
              else
                SliverGrid.builder(
                  gridDelegate: grid!.delegate,
                  itemCount: listed.length,
                  itemBuilder: (BuildContext context, int index) => _MarkerCell(
                    marker: listed[index],
                    mixed: mixed,
                    adaptive: grid.adaptive,
                    names: names,
                    selected: widget.pick
                        ? widget.currentId == listed[index].colorId
                        : session.selected?.colorId == listed[index].colorId,
                    onTap: () {
                      if (widget.pick) {
                        Navigator.of(context).pop(listed[index]);
                        return;
                      }
                      session.selectColor(listed[index]);
                      Navigator.of(context).maybePop();
                    },
                  ),
                ),
              SliverToBoxAdapter(
                child: SizedBox(height: InkSpacing.pageBottomOf(context)),
              ),
            ],
          );
        }

        return large ? _WidthMemo(builder: scrollView) : scrollView(0);
      },
    );
  }
}

/// Builds [builder] for the width it is given, and again only when that
/// width changes or the parent builds it again; a change in the height only
/// (the sheet being dragged) hands back the same widget, so nothing below it
/// is built.
class _WidthMemo extends StatefulWidget {
  const _WidthMemo({required this.builder});

  final Widget Function(double width) builder;

  @override
  State<_WidthMemo> createState() => _WidthMemoState();
}

class _WidthMemoState extends State<_WidthMemo> {
  double? _width;
  Widget? _built;

  @override
  void didUpdateWidget(_WidthMemo oldWidget) {
    super.didUpdateWidget(oldWidget);
    _built = null;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (_built == null || _width != constraints.maxWidth) {
          _width = constraints.maxWidth;
          _built = widget.builder(constraints.maxWidth);
        }
        return _built!;
      },
    );
  }
}

class _NothingToShow extends StatelessWidget {
  const _NothingToShow({
    required this.source,
    required this.palette,
    required this.noneOwned,
    required this.openRange,
    required this.searching,
  });

  final PageTrySource source;
  final PageTryPalette? palette;
  final bool noneOwned;
  final VoidCallback openRange;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    // A palette not chosen yet says so in the note above; nothing more here.
    if (source == PageTrySource.palette && palette == null) {
      return const SizedBox.shrink();
    }
    final bool emptyMine = source == PageTrySource.mine && noneOwned;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: InkSpacing.block),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            key: const ValueKey<String>('page-try-empty'),
            searching
                ? t.pageTryNoMatches
                : emptyMine
                ? t.pageTryNoMarkersOwned
                : t.pageTryNoMatches,
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
          if (emptyMine && !searching) ...<Widget>[
            const SizedBox(height: InkSpacing.block),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: InkButton.secondary(
                key: const ValueKey<String>('page-try-open-range'),
                label: t.pageTrySourceRange,
                onPressed: openRange,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MarkerCell extends StatelessWidget {
  const _MarkerCell({
    required this.marker,
    required this.mixed,
    required this.adaptive,
    required this.names,
    required this.selected,
    required this.onTap,
  });

  final MarkerColor marker;
  final bool mixed;

  /// Large text: the cell is as tall as the whole code needs. Otherwise the
  /// code may end in an ellipsis.
  final bool adaptive;
  final NameDisplayMode names;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: context.l10n.pageTryRecentSlot(
        markerCodeLabel(
          marker,
          mixed: mixed,
          brandLabel: (brand) => brandLabel(context.l10n, brand),
        ),
        marker.displayName(names),
      ),
      child: InkWell(
        key: ValueKey<String>('page-try-marker-${marker.colorId}'),
        onTap: onTap,
        borderRadius: InkRadii.cellRadius,
        child: Padding(
          padding: const EdgeInsets.all(markerCellPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: InkRadii.cellRadius,
                  border: selected
                      ? Border.all(color: ink.action, width: 2)
                      : null,
                ),
                child: SwatchBlock(
                  hex: marker.hex,
                  height: InkGeometry.pickerSwatch,
                  radius: InkRadii.cell,
                  own: marker.hasOwnColor,
                ),
              ),
              const SizedBox(height: InkSpacing.s4),
              ExcludeSemantics(
                child: Text(
                  markerCodeLabel(
                    marker,
                    mixed: mixed,
                    brandLabel: (brand) => brandLabel(context.l10n, brand),
                  ),
                  textAlign: TextAlign.center,
                  maxLines: adaptive ? null : 2,
                  overflow: adaptive ? null : TextOverflow.ellipsis,
                  style: AppTypography.data.copyWith(
                    color: selected ? ink.action : ink.fg2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What one [_FieldButton] of a [_FieldPair] says and does.
class _FieldSpec {
  const _FieldSpec({
    required this.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final Key key;
  final String label;
  final String value;
  final VoidCallback? onTap;

  Widget button() =>
      _FieldButton(key: key, label: label, value: value, onTap: onTap);
}

/// Two fields side by side, or one above the other when a word of what the
/// fields of any source say (the label in capitals, or the usual value) is
/// wider than the room its half of the row leaves, so no word is ever broken
/// in the middle. Decided from [probes] and not from what is chosen (a
/// brand, a palette), so choosing something never moves the fields.
class _FieldPair extends StatelessWidget {
  const _FieldPair({
    required this.first,
    required this.second,
    required this.probes,
  });

  final _FieldSpec first;
  final _FieldSpec second;

  /// A label and a value each field of each source can show.
  final List<({String label, String value})> probes;

  static double _widest(
    Iterable<String> words,
    TextStyle style,
    TextScaler scaler,
    TextDirection direction,
  ) {
    var widest = 0.0;
    for (final String word in words) {
      if (word.isEmpty) continue;
      final TextPainter painter = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: direction,
        textScaler: scaler,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    return widest;
  }

  @override
  Widget build(BuildContext context) {
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    final TextDirection direction = Directionality.of(context);
    double need(({String label, String value}) f) => math.max(
      _widest(
        f.label.toUpperCase().split(RegExp(r'\s+')),
        AppTypography.capsStyle,
        scaler,
        direction,
      ),
      _widest(
        f.value.split(RegExp(r'\s+')),
        AppTypography.secondary,
        scaler,
        direction,
      ),
    );
    // At the usual size the fields are always side by side, as they were.
    if (!inkLargeText(scaler)) {
      return Row(
        children: <Widget>[
          Expanded(child: first.button()),
          const SizedBox(width: InkSpacing.buttonGap),
          Expanded(child: second.button()),
        ],
      );
    }
    final double widest = probes.fold<double>(
      0,
      (double w, ({String label, String value}) f) => math.max(w, need(f)),
    );
    // Whether a value is longer than the two lines it has.
    bool tooLong(String value, double room) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: value, style: AppTypography.secondary),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 2,
      )..layout(maxWidth: room);
      final bool exceeded = painter.didExceedMaxLines;
      painter.dispose();
      return exceeded;
    }

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // The room of a half: its padding, its border and the chevron are
        // not for words.
        final double room =
            (constraints.maxWidth - InkSpacing.buttonGap) / 2 -
            2 * InkSpacing.s12 -
            2 * InkGeometry.border -
            16;
        if (widest + 1 <= room &&
            !probes.any(
              (({String label, String value}) f) => tooLong(f.value, room),
            )) {
          return Row(
            children: <Widget>[
              Expanded(child: first.button()),
              const SizedBox(width: InkSpacing.buttonGap),
              Expanded(child: second.button()),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            first.button(),
            const SizedBox(height: InkSpacing.buttonGap),
            second.button(),
          ],
        );
      },
    );
  }
}

/// A selector field: a small label over the value, with a chevron.
///
/// Not [PaletteChoiceField] on purpose (docs/DESIGN_SPEC.md, "Try on a page"):
/// the colour sheet is short and its fields sit two by two, so the label goes
/// inside the box instead of above it, and a field with nothing to choose (the
/// count of a palette) is shown dimmed, without the chevron.
class _FieldButton extends StatelessWidget {
  const _FieldButton({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final bool enabled = onTap != null;
    // Room for the label and two lines of value, always: the fields of the
    // three sources are the same height, whatever they say.
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    final double height =
        2 * InkSpacing.s6 +
        2 * InkGeometry.border +
        1 +
        scaler.scale(AppTypography.capsStyle.fontSize!) *
            AppTypography.capsStyle.height! +
        2 *
            scaler.scale(AppTypography.secondary.fontSize!) *
            AppTypography.secondary.height!;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '$label: $value',
      child: InkWell(
        onTap: onTap,
        borderRadius: InkRadii.inputRadius,
        child: Container(
          constraints: BoxConstraints(minHeight: height),
          padding: const EdgeInsets.symmetric(
            horizontal: InkSpacing.s12,
            vertical: InkSpacing.s6,
          ),
          decoration: BoxDecoration(
            borderRadius: InkRadii.inputRadius,
            border: Border.all(color: enabled ? ink.strong : ink.line),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        label.toUpperCase(),
                        style: AppTypography.capsStyle.copyWith(color: ink.fg2),
                      ),
                      Text(
                        value,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.secondary.copyWith(
                          color: enabled ? ink.fg : ink.fg2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (enabled)
                InkIcon(InkIcons.chevronDown, size: 16, color: ink.fg2),
            ],
          ),
        ),
      ),
    );
  }
}

/// One row of [showPageTryChoice].
@immutable
final class PageTryChoice<T> {
  const PageTryChoice({
    required this.value,
    required this.label,
    this.detail,
    this.strip,
  });

  final T value;
  final String label;
  final String? detail;

  /// The colours of a palette, as hex strings, drawn under the label.
  final List<String>? strip;
}

/// A list to choose one entry from, in a draggable sheet. Returns the entry
/// chosen (so a `null` value can still be a choice), or `null` when the sheet
/// is closed without one.
Future<PageTryChoice<T>?> showPageTryChoice<T>({
  required BuildContext context,
  required String title,
  required List<PageTryChoice<T>> options,
  required T selected,
  String? empty,
}) {
  return showInkDraggableSheet<PageTryChoice<T>>(
    context: context,
    initial: 0.5,
    snaps: const <double>[0.5, 1.0],
    builder: (BuildContext context, ScrollController scroll) {
      final InkColors ink = InkColors.of(context);
      return ListView(
        controller: scroll,
        padding: EdgeInsets.zero,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(
              right: InkSpacing.sheetCloseClearance + InkSpacing.s8,
            ),
            child: InkSectionHeading(title),
          ),
          const SizedBox(height: InkSpacing.group),
          if (options.isEmpty && empty != null)
            Text(
              empty,
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
          for (final PageTryChoice<T> option in options)
            _ChoiceRow<T>(
              option: option,
              selected: option.value == selected,
              onTap: () => Navigator.of(context).pop(option),
            ),
          SizedBox(height: InkSpacing.pageBottomOf(context)),
        ],
      );
    },
  );
}

class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final PageTryChoice<T> option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final List<String>? strip = option.strip;
    // The selection is marked as in the palette sheets: a pale fill, the
    // title in the action colour and a check in a slot that is always there.
    return Padding(
      padding: const EdgeInsets.only(bottom: InkSpacing.s4),
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? ink.pale : Colors.transparent,
          shape: const RoundedRectangleBorder(
            borderRadius: InkRadii.controlRadius,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: InkGeometry.target),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: InkSpacing.s12,
                  vertical: InkSpacing.s8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            option.label,
                            style: AppTypography.button.copyWith(
                              color: selected ? ink.action : ink.fg,
                            ),
                          ),
                        ),
                        if (option.detail != null) ...<Widget>[
                          const SizedBox(width: InkSpacing.s8),
                          Text(
                            option.detail!,
                            style: AppTypography.data.copyWith(color: ink.fg2),
                          ),
                        ],
                        const SizedBox(width: InkSpacing.s8),
                        SizedBox.square(
                          dimension: InkGeometry.smallIcon,
                          child: selected
                              ? InkIcon(
                                  InkIcons.check,
                                  size: InkGeometry.smallIcon,
                                  color: ink.action,
                                )
                              : null,
                        ),
                      ],
                    ),
                    if (strip != null && strip.isNotEmpty) ...<Widget>[
                      const SizedBox(height: InkSpacing.s8),
                      PaletteStrip(colors: strip, colorHeight: 24),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
