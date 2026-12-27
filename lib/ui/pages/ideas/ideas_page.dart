import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SliverConstraints;

import '../../../app_scope.dart';
import '../../../core/collection_selection.dart';
import '../../../core/ideas_engine.dart';
import '../../../core/ideas_sections.dart';
import '../../../core/models.dart';
import '../../../data/data.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_chip.dart';
import '../../widgets/ink_disclosure.dart';
import '../../widgets/ink_header_page.dart';
import '../../widgets/ink_search_field.dart';
import '../../widgets/ink_segmented.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/page_header.dart';
import '../../widgets/palette_strip.dart';
import '../collection/collection_page.dart';
import '../diary/artwork_diary_view.dart';
import '../diary/artwork_entry_page.dart';
import '../match/image_picker_service.dart';
import '../palette/palette_draft.dart';
import 'idea_deep_link.dart';
import 'idea_detail_sheet.dart';

/// Composition root above the page, or `null` in isolated previews/tests.
AppScope? _scopeOf(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<AppScope>();

/// The ideas browser.
///
/// Drawing exercises for alcohol markers, by category, with the idea of the
/// day on top. Every exercise picks its palette from the user's own markers
/// (with real light → dark roles); tapping one opens its detail sheet, and
/// "Use in Palette" hands the palette, roles included, to the Palette page
/// through [paletteDraft] and switches to that tab.
///
/// A segmented control switches between the ideas and the artwork diary
/// (a log of what the user painted); "Add to diary" in an idea's sheet starts
/// an entry titled after the idea.
class IdeasPage extends StatefulWidget {
  const IdeasPage({super.key, this.onOpenPalette, this.today, this.picker});

  /// Key of the page body, handy for tests and for state restoration.
  static const Key pageKey = Key('ideas-page');

  /// Opens the Palette tab after a palette was handed over (wired by the app
  /// shell; null in isolated previews and tests).
  final VoidCallback? onOpenPalette;

  /// The day of the "idea of the day"; defaults to now (tests pin it).
  final DateTime? today;

  /// Photo picker of the diary's entry form (tests inject a fake).
  final ImagePickerService? picker;

  @override
  State<IdeasPage> createState() => _IdeasPageState();
}

/// What the Ideas tab shows.
enum _IdeasView { ideas, diary }

class _IdeasPageState extends State<IdeasPage> {
  AppScope? _scope;
  StreamSubscription<AppSettingsState>? _settingsSubscription;
  StreamSubscription<void>? _catalogSubscription;
  StreamSubscription<Set<String>>? _driedSubscription;
  StreamSubscription<Set<String>>? _favoritesSubscription;
  StreamSubscription<List<String>>? _recentSubscription;
  String _collectionSignature = '';
  int _catalogVersion = 0;

  List<MarkerColor> _available = const <MarkerColor>[];

  /// The swatch pool of [_available]: every plan of the page reads it, so the
  /// collection is turned into CIELAB once, not once per idea.
  IdeaSwatchPool _pool = IdeasEngine.swatchPool(const <MarkerColor>[]);

  /// The markers the user owns, the dried-out ones included: they are in the
  /// collection, they just cannot be used to build anything.
  List<MarkerColor> _owned = const <MarkerColor>[];
  bool _loading = true;

  _IdeasView _view = _IdeasView.ideas;
  IdeaCategory? _category;

  /// The "Favourites" chip: only the ideas with a heart.
  bool _favoritesOnly = false;
  Set<String> _favorites = const <String>{};
  List<String> _recent = const <String>[];
  String _query = '';
  final TextEditingController _searchController = TextEditingController();

  /// Plans with the first pick of markers, one per preset, for the strips.
  final Map<String, IdeaPlan> _plans = <String, IdeaPlan>{};

  /// A new draw of random markers every time the page opens.
  final int _sessionSeed = DateTime.now().millisecondsSinceEpoch & 0x7fffffff;

  @override
  void initState() {
    super.initState();
    ideaDeepLink.addListener(_openIdeaFromLink);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = _scopeOf(context);
    if (scope == null || identical(scope, _scope)) return;
    _scope = scope;
    _settingsSubscription?.cancel();
    _collectionSignature = _signatureOf(scope.settings.state);
    _settingsSubscription = scope.settings.changes.listen(_onSettingsChanged);
    // The colours of the markers changed: an own colour set or reset, "Use my
    // colours" switched, or a custom marker changed.
    _catalogSubscription?.cancel();
    _driedSubscription?.cancel();
    _catalogSubscription = scope.markers.catalogChanges.listen(
      (_) => _onSettingsChanged(scope.settings.state),
    );
    // A marker was marked as dried out, or usable again.
    _driedSubscription?.cancel();
    _driedSubscription = scope.dried.changes.listen(
      (_) => _onSettingsChanged(scope.settings.state),
    );
    // The hearts and the ideas opened last.
    _favoritesSubscription?.cancel();
    _recentSubscription?.cancel();
    _favorites = scope.ideaFavorites.favorites;
    _recent = scope.ideaFavorites.recent;
    _favoritesSubscription = scope.ideaFavorites.favoriteChanges.listen((
      Set<String> favorites,
    ) {
      if (mounted) setState(() => _favorites = favorites);
    });
    _recentSubscription = scope.ideaFavorites.recentChanges.listen((
      List<String> recent,
    ) {
      if (mounted) setState(() => _recent = recent);
    });
    unawaited(_reload());
  }

  @override
  void dispose() {
    ideaDeepLink.removeListener(_openIdeaFromLink);
    _settingsSubscription?.cancel();
    _catalogSubscription?.cancel();
    _driedSubscription?.cancel();
    _favoritesSubscription?.cancel();
    _recentSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  String _signatureOf(AppSettingsState state) {
    final sets = state.settings.effectiveSetIds().toList()..sort();
    final owned = state.settings.ownedMarkerCodes.toList()..sort();
    return '${state.brand.id}|${state.scope.name}|${sets.join(',')}|${owned.join(',')}|'
        '${_scope?.markers.colorRevision}|${_scope?.dried.revision}';
  }

  void _onSettingsChanged(AppSettingsState state) {
    final signature = _signatureOf(state);
    if (signature == _collectionSignature) return;
    _collectionSignature = signature;
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final scope = _scope;
    if (scope == null) return;
    final version = ++_catalogVersion;
    final brand = scope.settings.brand;
    final settings = scope.settings.settings;
    final selectionScope = scope.settings.scope;
    setState(() => _loading = true);
    List<MarkerColor> catalog;
    try {
      catalog = await scope.markers.loadCollectionCatalog(
        brand: brand,
        settings: settings,
        scope: selectionScope,
      );
    } catch (_) {
      catalog = const <MarkerColor>[];
    }
    if (!mounted || version != _catalogVersion) return;
    setState(() {
      // Only the markers the user owns: an idea never shows a palette out of
      // the brand's range.
      _available = paletteCandidateColors(
        colors: catalog,
        scope: selectionScope,
        brand: brand,
        activeSetIds: settings.effectiveSetIds(),
        ownedMarkerCodes: settings.ownedMarkerCodes,
        driedColorIds: scope.dried.ids,
      );
      // The same collection with the dried-out markers in: what tells "all
      // dried out" from "you own nothing", with one brand or several.
      _owned = ownedCandidateColors(
        colors: catalog,
        scope: selectionScope,
        brand: brand,
        activeSetIds: settings.effectiveSetIds(),
        ownedMarkerCodes: settings.ownedMarkerCodes,
        driedColorIds: scope.dried.ids,
      );
      _pool = IdeasEngine.swatchPool(_available);
      _plans.clear();
      _loading = false;
    });
    // A widget tap that arrived while the page was loading.
    WidgetsBinding.instance.addPostFrameCallback((_) => _openIdeaFromLink());
  }

  /// Opens the idea the home-screen widget asked for ([ideaDeepLink]), once
  /// the page has its markers; an unknown id is dropped.
  void _openIdeaFromLink() {
    final String? id = ideaDeepLink.value;
    if (id == null || _loading || !mounted) return;
    ideaDeepLink.value = null;
    final IdeaPreset? preset = IdeasEngine.byId(id);
    if (preset == null) return;
    if (_view != _IdeasView.ideas) setState(() => _view = _IdeasView.ideas);
    unawaited(_open(preset));
  }

  /// The first seed of [preset]: random markers change every session, the
  /// others start from the best pick.
  int _seedFor(IdeaPreset preset) =>
      preset.id == 'random_colors' ? _sessionSeed : 0;

  IdeaPlan _planFor(IdeaPreset preset) => _plans.putIfAbsent(
    preset.id,
    () => IdeasEngine.generatePlan(
      preset,
      _available,
      seed: _seedFor(preset),
      pool: _pool,
    ),
  );

  List<IdeaPreset> get _filteredPresets {
    final query = _query.trim().toLowerCase();
    return IdeasEngine.presets.where((IdeaPreset preset) {
      if (_category != null && preset.category != _category) return false;
      if (_favoritesOnly && !_favorites.contains(preset.id)) return false;
      if (query.isEmpty) return true;
      return context.l10n.ideaTitle(preset).toLowerCase().contains(query) ||
          context.l10n.ideaSummary(preset).toLowerCase().contains(query);
    }).toList();
  }

  /// The ideas opened last that the catalogue knows, newest first.
  List<IdeaPreset> get _recentPresets => <IdeaPreset>[
    for (final String id in _recent.take(_recentShown))
      for (final IdeaPreset preset in IdeasEngine.presets)
        if (preset.id == id) preset,
  ];

  Future<void> _toggleFavorite(IdeaPreset preset) async {
    final AppScope? scope = _scope;
    if (scope == null) return;
    try {
      await scope.ideaFavorites.toggle(preset.id);
    } catch (_) {
      // The heart simply does not change when the store cannot write.
    }
  }

  Future<void> _open(IdeaPreset preset) async {
    final IdeaPlan initial = _planFor(preset);
    // Opening the sheet counts as viewing the idea.
    final IdeaFavoritesRepository? favorites = _scope?.ideaFavorites;
    if (favorites != null) {
      unawaited(favorites.recordViewed(preset.id).catchError((Object _) {}));
    }
    // Let go of the search field first: the route would give it the focus
    // back when the sheet closes (cursor and keyboard back on the page).
    FocusManager.instance.primaryFocus?.unfocus();
    final IdeaPlan? applied = await showInkDraggableSheet<IdeaPlan>(
      context: context,
      // A little above half height, so "Use in Palette" stays on view when
      // the title or the summary takes a few lines (de, fr).
      initial: ideaSheetHeight,
      snaps: const <double>[ideaSheetHeight],
      builder: (BuildContext context, ScrollController scroll) =>
          IdeaDetailSheet(
            initial: initial,
            candidates: _available,
            // A collection whose markers all ran dry is not an empty one:
            // the sheet says that, instead of asking for markers the user
            // already has.
            allMarkersDried: _available.isEmpty && _owned.isNotEmpty,
            favorites: favorites,
            onAddToDiary: _addToDiary,
            onOpenCollection: _openCollection,
            scrollController: scroll,
          ),
    );
    if (applied == null || !mounted) return;
    _applyToPalette(applied);
  }

  /// Opens a prefilled diary entry and confirms once it is saved.
  Future<void> _addToDiary(String title, List<String> markerIds) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final String notice = context.l10n.diaryAddedNotice;
    final bool saved = await ArtworkEntryPage.open(
      context,
      title: title,
      initialMarkerIds: markerIds,
      picker: widget.picker,
    );
    if (!saved) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const ValueKey<String>('ideas-diary-added'),
          content: Text(notice),
        ),
      );
  }

  /// Hands the palette (roles and reasons included) to the Palette page.
  void _applyToPalette(IdeaPlan plan) {
    if (plan.palette.isEmpty) return;
    final String title = context.l10n.ideaTitle(plan.preset);
    paletteDraft.value = PaletteDraft(suggestions: plan.palette, title: title);
    _openPaletteTab();
  }

  void _openPaletteTab() => widget.onOpenPalette?.call();

  /// Opens the collection, the way Settings does: from there the user can
  /// tick the markers they own.
  void _openCollection() => CollectionPage.open(context);

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scope = _scopeOf(context);
    if (scope == null) {
      return Center(
        key: IdeasPage.pageKey,
        child: Text(
          context.l10n.ideasTitle,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
      );
    }
    if (_loading) {
      return const Center(
        key: IdeasPage.pageKey,
        child: CircularProgressIndicator(),
      );
    }

    final bool diary = _view == _IdeasView.diary;
    final List<IdeaPreset> filtered = _filteredPresets;
    final bool browsing =
        _category == null && !_favoritesOnly && _query.trim().isEmpty;
    // Headed sections: a category tab or the overview, unless a search or the
    // favourites turned the list flat.
    final bool sectioned = !_favoritesOnly && _query.trim().isEmpty;
    final List<IdeaPreset> recent = browsing
        ? _recentPresets
        : const <IdeaPreset>[];
    final DateTime today = widget.today ?? DateTime.now();
    final IdeaPreset featured = IdeasEngine.featuredFor(today);
    final List<_Line> lines = <_Line>[
      if (browsing)
        _FixedLine(
          () => _inset(
            _FeaturedCard(
              key: ValueKey<String>('ideas-featured-${featured.id}'),
              preset: featured,
              plan: _planFor(featured),
              favorite: _favorites.contains(featured.id),
              onToggleFavorite: () => _toggleFavorite(featured),
              onOpen: () => _open(featured),
            ),
          ),
        ),
      if (recent.isNotEmpty)
        _FixedLine(
          () => _RecentSection(
            presets: recent,
            planFor: _planFor,
            onOpen: _open,
          ),
        ),
      if (filtered.isEmpty && _favoritesOnly && _query.trim().isEmpty)
        _FixedLine(
          () => EmptyState(
            key: const ValueKey<String>('ideas-favorites-empty'),
            icon: InkIcons.heart,
            title: context.l10n.ideasFavoritesEmptyTitle,
            message: context.l10n.ideasFavoritesEmptyMessage,
          ),
        )
      else if (filtered.isEmpty)
        _FixedLine(
          () => EmptyState(
            title: context.l10n.ideasEmptyTitle,
            message: context.l10n.ideasEmptySearch,
            actionLabel: context.l10n.ideasClearFilters,
            onAction: _clearFilters,
          ),
        )
      else if (sectioned && _category == null)
        ..._overviewLines(today)
      else if (sectioned)
        ..._categoryLines(_category!, filtered, today)
      else
        _RowsLine(filtered, showCategory: _category == null),
    ];

    // One width for both segments, so switching never moves the header: the
    // ideas and the diary entries go in columns on a wide page.
    //
    // The top of the page (title, segments, search, chips) sits above the
    // list while the window is tall and goes up with it while it is short (a
    // phone in landscape).
    _headerScrolls = InkLayout.isShortPage(context);
    return InkReadableWidth(
      maxWidth: InkLayout.wideWidth,
      child: InkHeaderPage(
        key: IdeasPage.pageKey,
        headerKey: _headerKey,
        slotKey: _slotKey,
        header: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            InkPageHeader(
              title: context.l10n.ideasTitle,
              subtitle: diary
                  ? context.l10n.ideasDiarySubtitle
                  : _available.isEmpty
                  ? context.l10n.ideasNoMarkers
                  : context.l10n.ideasHeaderSubtitle,
              // The control below must not jump when the segment (or the
              // collection) swaps the subtitle: reserve the tallest one.
              reserveSubtitleFor: <String>[
                context.l10n.ideasDiarySubtitle,
                context.l10n.ideasNoMarkers,
                context.l10n.ideasHeaderSubtitle,
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                InkSpacing.pageMargin,
                0,
                InkSpacing.pageMargin,
                InkSpacing.block,
              ),
              child: InkSegmented<_IdeasView>(
                key: const ValueKey<String>('ideas-view'),
                expand: true,
                semanticLabel: context.l10n.ideasTitle,
                segments: <InkSegment<_IdeasView>>[
                  InkSegment<_IdeasView>(
                    value: _IdeasView.ideas,
                    label: context.l10n.ideasTitle,
                  ),
                  InkSegment<_IdeasView>(
                    value: _IdeasView.diary,
                    label: context.l10n.ideasDiarySegment,
                  ),
                ],
                selected: _view,
                onChanged: _selectView,
              ),
            ),
            if (diary)
              ArtworkDiaryAddSlot(picker: widget.picker)
            else ...<Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  InkSpacing.pageMargin,
                  0,
                  InkSpacing.pageMargin,
                  InkSpacing.group,
                ),
                child: InkSearchField(
                  key: const ValueKey<String>('ideas-search'),
                  controller: _searchController,
                  hintText: context.l10n.ideasSearchHint,
                  semanticLabel: context.l10n.ideasSearchHint,
                  onChanged: (String value) => setState(() => _query = value),
                ),
              ),
              _buildCategoryChips(),
            ],
          ],
        ),
        slivers: <Widget>[
          if (diary)
            ArtworkDiaryView(picker: widget.picker)
          else
            // A new list per chip (the scroll view stays), so a chip does not
            // inherit the rows laid out for the one before; the scroll offset
            // goes back to the top in [_selectCategory].
            SliverPadding(
              key: ValueKey<String>(
                'ideas-list-${_category?.name}-$_favoritesOnly',
              ),
              padding: EdgeInsets.only(
                top: InkSpacing.block,
                bottom: InkSpacing.pageBottomOf(context),
              ),
              sliver: _ideasSliver(lines),
            ),
        ],
      ),
    );
  }

  /// The list of ideas: one line per child of the sliver, built when the list
  /// is about to show it, so a plan is picked only for the rows on screen.
  Widget _ideasSliver(List<_Line> lines) => SliverLayoutBuilder(
    builder: (BuildContext context, SliverConstraints constraints) {
      // The same columns [InkCardColumns] picks for the rows of the page
      // (the width inside the gutter), so the rows stay where they were; a
      // run of ideas is then cut in rows of that many columns.
      final int columns = InkLayout.columns(
        constraints.crossAxisExtent - 2 * InkSpacing.gutter,
        minExtent: InkLayout.cardColumnMinWidth,
        spacing: _rowSpacing,
        max: _rowMaxColumns,
      );
      final List<_Line> children = <_Line>[
        for (final _Line line in lines)
          if (line is _RowsLine)
            for (int start = 0; start < line.presets.length; start += columns)
              line.row(start, columns)
          else
            line,
      ];
      return SliverList(
        delegate: SliverChildBuilderDelegate(
          (BuildContext context, int index) => _buildLine(children[index]),
          childCount: children.length,
        ),
      );
    },
  );

  /// One line of the list.
  Widget _buildLine(_Line line) {
    if (line is _FixedLine) return line.build();
    final _RowsLine rows = line as _RowsLine;
    return _inset(
      InkColumns(
        columns: rows.columns,
        spacing: _rowSpacing,
        children: <Widget>[
          for (final IdeaPreset preset in rows.presets)
            _IdeaRow(
              key: ValueKey<String>('ideas-preset-${preset.id}'),
              preset: preset,
              // Picked now: the line is about to be shown.
              plan: _planFor(preset),
              showCategory: rows.showCategory,
              showDifficulty: rows.showDifficulty,
              favorite: _favorites.contains(preset.id),
              onToggleFavorite: () => _toggleFavorite(preset),
              onTap: () => _open(preset),
            ),
        ],
      ),
    );
  }

  String _sectionTitle(IdeaSection section) {
    final AppLocalizations l10n = context.l10n;
    if (section.difficulty != null) {
      return l10n.ideaDifficultyLabel(section.difficulty!);
    }
    if (section.season != null) return l10n.ideaSeasonLabel(section.season!);
    return l10n.ideasSectionAnyTime;
  }

  /// A category's tab: its ideas under Easy / Medium / Hard headings, or under
  /// the seasons (the current one first) and "Any time".
  List<_Line> _categoryLines(
    IdeaCategory category,
    List<IdeaPreset> presets,
    DateTime today,
  ) {
    final List<IdeaSection> sections = ideaSectionsFor(
      category,
      presets,
      today: today,
    );
    return <_Line>[
      for (int i = 0; i < sections.length; i++) ...<_Line>[
        _FixedLine(
          () => Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : InkSpacing.block),
            child: _SectionHead(
              key: ValueKey<String>('ideas-section-${sections[i].id}'),
              title: _sectionTitle(sections[i]),
            ),
          ),
        ),
        _RowsLine(
          sections[i].presets,
          showCategory: false,
          // The heading says it already.
          showDifficulty: sections[i].difficulty == null,
        ),
      ],
    ];
  }

  /// The overview ("All"): each category with its first [_overviewShown]
  /// ideas and a "See all" row that opens the category.
  List<_Line> _overviewLines(DateTime today) => <_Line>[
    for (final IdeaCategory category in IdeaCategory.values)
      ..._overviewLine(category, today),
  ];

  List<_Line> _overviewLine(IdeaCategory category, DateTime today) {
    final List<IdeaPreset> all = <IdeaPreset>[
      for (final IdeaPreset p in IdeasEngine.presets)
        if (p.category == category) p,
    ];
    // The same order as the category's own tab, so "See all" continues it.
    final List<IdeaPreset> ordered = <IdeaPreset>[
      for (final IdeaSection s in ideaSectionsFor(category, all, today: today))
        ...s.presets,
    ];
    final String label = context.l10n.ideaCategoryLabel(category);
    return <_Line>[
      _FixedLine(
        () => Padding(
          padding: const EdgeInsets.only(top: InkSpacing.section),
          child: _SectionHead(
            key: ValueKey<String>('ideas-section-category-${category.name}'),
            title: label,
            prominent: true,
          ),
        ),
      ),
      _RowsLine(ordered.take(_overviewShown).toList(), showCategory: false),
      _FixedLine(
        () => _SeeAllRow(
          key: ValueKey<String>('ideas-see-all-${category.name}'),
          label: context.l10n.commonSeeAll(all.length),
          semanticLabel: context.l10n.ideasSeeAllSemantic(all.length, label),
          onTap: () => _selectCategory(category, reveal: true),
        ),
      ),
    ];
  }

  /// The header column (title to chips): one identity, so it keeps its state
  /// (the search field) when it moves in and out of the scroll view.
  final GlobalKey _headerKey = GlobalKey();

  /// The permanent first row of the scroll view, to reach its position.
  final GlobalKey _slotKey = GlobalKey();

  /// Whether the header goes up with the list (a short window).
  bool _headerScrolls = false;

  /// Starts the list below the header again from its top (see
  /// [jumpToContentTop]); the one scroll view is shared by every chip and by
  /// both segments, so each of them does this explicitly.
  void _toContentTop() =>
      jumpToContentTop(_slotKey, _headerKey, headerScrolls: _headerScrolls);

  /// Swaps the segment; the new list starts at its top.
  void _selectView(_IdeasView view) {
    setState(() => _view = view);
    _toContentTop();
  }

  /// Selects a chip; the list below starts again from its top.
  ///
  /// [reveal] scrolls the chip row so the selected chip is on screen: a
  /// selection made from the list ("See all") must not leave the active chip
  /// hidden past the edge of the row.
  void _selectCategory(
    IdeaCategory? category, {
    bool favorites = false,
    bool reveal = false,
  }) {
    setState(() {
      _category = category;
      _favoritesOnly = favorites;
    });
    _toContentTop();
    if (!reveal) return;
    final GlobalKey key = _chipKeys.putIfAbsent(
      category?.name ?? (favorites ? 'favorites' : 'all'),
      GlobalKey.new,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? chip = key.currentContext;
      if (chip == null || !chip.mounted) return;
      Scrollable.ensureVisible(
        chip,
        alignment: 0.5,
        duration: MediaQuery.of(chip).disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// One key per chip, so [_selectCategory] can scroll it into view.
  final Map<String, GlobalKey> _chipKeys = <String, GlobalKey>{};

  Widget _chip(String id, Widget chip) =>
      KeyedSubtree(key: _chipKeys.putIfAbsent(id, GlobalKey.new), child: chip);

  Widget _inset(Widget child, {double top = 0}) => Padding(
    padding: EdgeInsets.fromLTRB(InkSpacing.gutter, top, InkSpacing.gutter, 0),
    child: child,
  );

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _category = null;
      _favoritesOnly = false;
    });
  }

  Widget _buildCategoryChips() {
    return InkChipRow(
      fadeEnds: true,
      semanticLabel: context.l10n.ideasCategoriesLabel,
      children: <Widget>[
        _chip(
          'all',
          InkChip(
            key: const ValueKey<String>('ideas-category-all'),
            label: context.l10n.ideasCategoryAll,
            selected: _category == null && !_favoritesOnly,
            onSelected: (_) => _selectCategory(null),
          ),
        ),
        _chip(
          'favorites',
          InkChip(
            key: const ValueKey<String>('ideas-category-favorites'),
            label: context.l10n.ideasFavoritesChip,
            icon: InkIcons.heart,
            selected: _favoritesOnly,
            onSelected: (_) => _selectCategory(null, favorites: true),
          ),
        ),
        for (final category in IdeaCategory.values)
          _chip(
            category.name,
            InkChip(
              key: ValueKey<String>('ideas-category-${category.name}'),
              label: context.l10n.ideaCategoryLabel(category),
              selected: _category == category,
              onSelected: (_) => _selectCategory(category),
            ),
          ),
      ],
    );
  }
}

/// How many ideas of each category the overview ("All") shows before its
/// "See all" row.
/// How high an idea sheet opens, as a share of the screen: enough for
/// "Use in Palette" to be on view on a 740 dp phone with the longest title
/// and summary in every language.
const double ideaSheetHeight = 0.6;

const int _overviewShown = 3;

/// The gap between the columns of idea rows, and the most columns however
/// wide the page: what [InkCardColumns] laid the rows out with.
const double _rowSpacing = InkSpacing.xl;
const int _rowMaxColumns = 3;

/// One line of the ideas list: what one child of the sliver shows.
///
/// A line is built when the list is about to show it, so the markers of an
/// idea are picked only for the rows on screen (and kept in the page's cache
/// once picked).
sealed class _Line {
  const _Line();
}

/// A line that is always the same widget (a heading, the idea of the day, a
/// "See all" row); [build] runs when the list shows it.
final class _FixedLine extends _Line {
  const _FixedLine(this.build);

  final Widget Function() build;
}

/// A run of ideas, laid out in rows of [columns] hairline rows.
final class _RowsLine extends _Line {
  const _RowsLine(
    this.presets, {
    required this.showCategory,
    this.showDifficulty = true,
    this.columns = 1,
  });

  final List<IdeaPreset> presets;
  final bool showCategory;
  final bool showDifficulty;

  /// How many rows sit side by side; set when the run is cut in rows.
  final int columns;

  /// The row of ideas that starts at [start], [count] wide at most (the last
  /// row of a run is shorter, and keeps its columns).
  _RowsLine row(int start, int count) => _RowsLine(
    presets.sublist(
      start,
      start + count > presets.length ? presets.length : start + count,
    ),
    showCategory: showCategory,
    showDifficulty: showDifficulty,
    columns: count,
  );
}

/// A caps heading above a run of ideas (a difficulty, a season, a category).
///
/// Its height depends only on the text scale: one line, cut with an ellipsis,
/// so no language or chip makes the list below jump.
class _SectionHead extends StatelessWidget {
  const _SectionHead({super.key, required this.title, this.prominent = false});

  final String title;

  /// Category headings of the overview: in the main text colour.
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final double line = MediaQuery.textScalerOf(context).scale(16);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        InkSpacing.gutter,
        0,
        InkSpacing.gutter,
        InkSpacing.group,
      ),
      child: Semantics(
        header: true,
        child: SizedBox(
          height: line,
          child: Text(
            AppTypography.caps(title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.capsStyle.copyWith(
              color: prominent ? ink.fg : ink.fg2,
            ),
          ),
        ),
      ),
    );
  }
}

/// "See all (28)" under a category of the overview: opens that category.
class _SeeAllRow extends StatelessWidget {
  const _SeeAllRow({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
  });

  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkGeometry.target),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: InkSpacing.gutter),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.button.copyWith(color: ink.action),
                  ),
                ),
                InkIcon(
                  InkIcons.chevronRight,
                  size: InkGeometry.mediumIcon,
                  color: ink.action,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `TECHNIQUES · EASY · 15 MIN` (the category is left out inside a tab, and the
/// difficulty under a heading that already says it).
String ideaMetaLine(
  BuildContext context,
  IdeaPreset preset, {
  bool withCategory = true,
  bool withDifficulty = true,
}) {
  final AppLocalizations l10n = context.l10n;
  return AppTypography.caps(
    <String>[
      if (withCategory) l10n.ideaCategoryLabel(preset.category),
      if (withDifficulty) l10n.ideaDifficultyLabel(preset.difficulty),
      l10n.ideasMinutes(preset.minutes),
    ].join(' · '),
  );
}

/// The idea of the day: the same preset all day, with its palette. The whole
/// card opens the idea (with an arrow as the affordance, design 0.9 §2.9);
/// the heart, top right, toggles the favourite.
class _FeaturedCard extends StatelessWidget {
  const _FeaturedCard({
    super.key,
    required this.preset,
    required this.plan,
    required this.favorite,
    required this.onToggleFavorite,
    required this.onOpen,
  });

  final IdeaPreset preset;
  final IdeaPlan plan;
  final bool favorite;
  final VoidCallback onToggleFavorite;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final String summary = l10n.ideaSummary(preset);
    final String eyebrow = AppTypography.caps(
      '${l10n.ideasFeaturedLabel} · ${l10n.ideasMinutes(preset.minutes)}',
    );
    return Card(
      child: Semantics(
        button: true,
        child: InkWell(
          key: ValueKey<String>('ideas-open-${preset.id}'),
          onTap: onOpen,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: InkGeometry.target),
            child: Padding(
              padding: InkSpacing.card,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Padding(
                          // The heart is 44 dp tall; this centres the caps
                          // line against it.
                          padding: const EdgeInsets.only(top: InkSpacing.s8),
                          child: Tooltip(
                            message: eyebrow,
                            child: Text(
                              eyebrow,
                              // Two lines at most: at large text the
                              // minutes would otherwise be cut off.
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.capsStyle.copyWith(
                                color: ink.action,
                              ),
                            ),
                          ),
                        ),
                      ),
                      IdeaHeartButton(
                        key: ValueKey<String>(
                          'ideas-heart-${preset.id}-featured',
                        ),
                        favorite: favorite,
                        onPressed: onToggleFavorite,
                      ),
                    ],
                  ),
                  const SizedBox(height: InkSpacing.group),
                  Semantics(
                    header: true,
                    child: Text(
                      l10n.ideaTitle(preset),
                      style: AppTypography.sheetTitle.copyWith(color: ink.fg),
                    ),
                  ),
                  const SizedBox(height: InkSpacing.group),
                  // The whole description, wrapped, like the list rows.
                  Text(
                    summary,
                    style: AppTypography.secondary.copyWith(color: ink.fg2),
                  ),
                  const SizedBox(height: InkSpacing.block),
                  Row(
                    children: <Widget>[
                      if (plan.palette.isNotEmpty)
                        Expanded(
                          child: PaletteStrip(
                            colors: <String>[
                              for (final s in plan.palette) s.color.hex,
                            ],
                            colorHeight: 32,
                            radius: InkRadii.control,
                          ),
                        )
                      else
                        const Spacer(),
                      const SizedBox(width: InkSpacing.s12),
                      InkIcon(
                        InkIcons.chevronRight,
                        size: InkGeometry.mediumIcon,
                        color: ink.fg2,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A hairline-separated list row: meta line with the mini strip of its
/// markers, title and summary.
class _IdeaRow extends StatelessWidget {
  const _IdeaRow({
    super.key,
    required this.preset,
    required this.plan,
    required this.showCategory,
    required this.showDifficulty,
    required this.favorite,
    required this.onToggleFavorite,
    required this.onTap,
  });

  final IdeaPreset preset;
  final IdeaPlan plan;
  final bool showCategory;
  final bool showDifficulty;
  final bool favorite;
  final VoidCallback onToggleFavorite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ink.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Semantics(
              button: true,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: InkSpacing.cardV,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              ideaMetaLine(
                                context,
                                preset,
                                withCategory: showCategory,
                                withDifficulty: showDifficulty,
                              ),
                              style: AppTypography.capsStyle.copyWith(
                                color: ink.fg2,
                              ),
                            ),
                          ),
                          if (plan.palette.isNotEmpty) ...<Widget>[
                            const SizedBox(width: InkSpacing.s12),
                            ExcludeSemantics(
                              child: SizedBox(
                                width: 72,
                                child: PaletteStrip(
                                  colors: <String>[
                                    for (final s in plan.palette) s.color.hex,
                                  ],
                                  colorHeight: 14,
                                  radius: InkRadii.xs,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: InkSpacing.s4),
                      Text(
                        context.l10n.ideaTitle(preset),
                        style: AppTypography.section.copyWith(color: ink.fg),
                      ),
                      const SizedBox(height: InkSpacing.s4),
                      Text(
                        context.l10n.ideaSummary(preset),
                        style: AppTypography.secondary.copyWith(color: ink.fg2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: InkSpacing.s4),
            child: IdeaHeartButton(
              key: ValueKey<String>('ideas-heart-${preset.id}'),
              favorite: favorite,
              onPressed: onToggleFavorite,
            ),
          ),
        ],
      ),
    );
  }
}

/// How many recently viewed ideas the Ideas tab shows (the repository keeps
/// more).
const int _recentShown = 6;

/// Title lines every recently viewed card reserves (longer titles end in an
/// ellipsis), so all the cards of the row are the same height.
const int _recentTitleLines = 3;

/// Height of the palette strip on a recently viewed card.
const double _recentStripHeight = 14;

/// The heart that marks an idea as a favourite: outlined, filled with the
/// action colour while the idea is a favourite. Shared by the cards and the
/// idea sheet.
class IdeaHeartButton extends StatelessWidget {
  const IdeaHeartButton({
    super.key,
    required this.favorite,
    required this.onPressed,
  });

  final bool favorite;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return InkIconButton(
      icon: InkIcons.heart,
      selected: favorite,
      color: favorite ? ink.action : ink.fg2,
      tooltip: favorite
          ? context.l10n.commonRemoveFromFavourites
          : context.l10n.commonAddToFavourites,
      onPressed: onPressed,
    );
  }
}

/// "Recently viewed": the ideas opened last, newest first, in a row of small
/// cards that scrolls sideways, folded away at the end of the list at first.
class _RecentSection extends StatefulWidget {
  const _RecentSection({
    required this.presets,
    required this.planFor,
    required this.onOpen,
  });

  final List<IdeaPreset> presets;
  final IdeaPlan Function(IdeaPreset) planFor;
  final ValueChanged<IdeaPreset> onOpen;

  @override
  State<_RecentSection> createState() => _RecentSectionState();
}

class _RecentSectionState extends State<_RecentSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: InkSpacing.block),
      child: InkDisclosure(
        key: const ValueKey<String>('ideas-recent'),
        title: context.l10n.ideasRecentTitle,
        expanded: _open,
        onToggle: () => setState(() => _open = !_open),
        padding: const EdgeInsets.symmetric(horizontal: InkSpacing.gutter),
        // Built when the block is opened: the markers of a card are picked
        // then, not while the row is folded away.
        child: Builder(
          builder: (BuildContext context) => Padding(
            padding: const EdgeInsets.only(top: InkSpacing.group),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: InkSpacing.gutter),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  for (int i = 0; i < widget.presets.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(width: InkSpacing.s8),
                    _RecentCard(
                      key: ValueKey<String>(
                        'ideas-recent-${widget.presets[i].id}',
                      ),
                      preset: widget.presets[i],
                      plan: widget.planFor(widget.presets[i]),
                      onTap: () => widget.onOpen(widget.presets[i]),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({
    super.key,
    required this.preset,
    required this.plan,
    required this.onTap,
  });

  final IdeaPreset preset;
  final IdeaPlan plan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    // Wider with the text scale, so a large font does not wrap the title into
    // a tall, narrow card.
    final double scale = MediaQuery.textScalerOf(context)
        .scale(1)
        .clamp(1.0, 1.3);
    return SizedBox(
      width: 168 * scale,
      child: Semantics(
        button: true,
        child: Material(
          color: ink.surface,
          shape: RoundedRectangleBorder(
            borderRadius: InkRadii.cardRadius,
            side: BorderSide(color: ink.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: InkSpacing.card,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _TitleSlot(
                    title: context.l10n.ideaTitle(preset),
                    style: AppTypography.section.copyWith(color: ink.fg),
                  ),
                  const SizedBox(height: InkSpacing.s8),
                  // The strip always takes its slot, with or without colours,
                  // so every card has the same height.
                  SizedBox(
                    key: const ValueKey<String>('ideas-recent-strip'),
                    height: _recentStripHeight,
                    child: plan.palette.isEmpty
                        ? null
                        : ExcludeSemantics(
                            child: PaletteStrip(
                              colors: <String>[
                                for (final s in plan.palette) s.color.hex,
                              ],
                              colorHeight: _recentStripHeight,
                              radius: InkRadii.xs,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A title that always takes [_recentTitleLines] lines of room, whatever its
/// length, language or the text scale: a hidden two-line text sets the height
/// and the real title sits at the top of it.
class _TitleSlot extends StatelessWidget {
  const _TitleSlot({required this.title, required this.style});

  final String title;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Stack(
        children: <Widget>[
          ExcludeSemantics(
            child: Opacity(
              opacity: 0,
              child: Text(
                '\n' * (_recentTitleLines - 1),
                style: style,
                maxLines: _recentTitleLines,
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Text(
              title,
              style: style,
              maxLines: _recentTitleLines,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
