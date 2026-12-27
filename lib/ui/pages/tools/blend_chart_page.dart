import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/blend_chart.dart';
import '../../../core/blending_chain.dart' show isColourlessBlender;
import '../../../core/collection_selection.dart' show hasMixedBrands;
import '../../../core/compact_chart_layout.dart' show CompactFamily;
import '../../../core/models.dart';
import '../../../core/palette_advisor.dart' show PaletteSuggestion;
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand_label.dart';
import '../../widgets/choice_semantics.dart';
import '../../widgets/color_swatch_tile.dart' show swatchColor;
import '../../widgets/empty_state.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_segmented.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/section_card.dart';
import '../../widgets/skeleton_block.dart';
import '../collection/collection_page.dart';
import '../palette/palette_draft.dart';
import '../palette/palette_reasons.dart';
import 'blend_chart_detail.dart';
import 'collection_snapshot.dart';

/// Which markers the chart is made of.
enum _Source { mine, brand }

/// Computes a chart from a list of markers.
typedef BlendChartBuilder = Future<BlendChart> Function(List<MarkerColor>);

BlendChart _build(List<MarkerColor> markers) => buildBlendChart(markers);

/// Off the UI thread: 30 to 150 ms for 500 markers.
Future<BlendChart> _buildInBackground(List<MarkerColor> markers) =>
    compute(_build, markers, debugLabel: 'blend-chart');

/// The last charts computed, by their exact input, so that coming back to the
/// page (or to a segment) is instant.
final LinkedHashMap<String, BlendChart> _cache =
    LinkedHashMap<String, BlendChart>();
const int _cacheSize = 4;

/// Everything of a marker that can change a chart or what it shows.
String _signature(List<MarkerColor> markers) => <String>[
  for (final MarkerColor c in markers)
    '${c.colorId}|${c.hex}|${c.newCode}|${c.newName}|${c.oldCode}|'
        '${c.oldName}|${c.blender}',
].join('\n');

/// The markers of one segment, ready to compute.
class _Pool {
  _Pool(this.markers)
    : signature = _signature(markers),
      mixed = hasMixedBrands(markers),
      // A blender or an unreadable colour never takes part.
      blendable = <String>{
        for (final MarkerColor c in markers)
          if (!isColourlessBlender(c)) c.colorId,
      }.length;

  final List<MarkerColor> markers;
  final String signature;
  final bool mixed;
  final int blendable;
}

/// What was read from the collection.
class _Data {
  _Data(this.snapshot)
    : mine = _Pool(snapshot.usable),
      brand = _Pool(snapshot.rangeOf(snapshot.activeBrand)),
      ownedIds = snapshot.ownedIds;

  final CollectionSnapshot snapshot;
  final _Pool mine;
  final _Pool brand;
  final Set<String> ownedIds;

  _Pool pool(_Source source) => source == _Source.mine ? mine : brand;
}

/// "Blend chart": every smooth light-to-dark blend of three markers, of the
/// user's own or of the whole brand, grouped by colour family.
///
/// A phone lists the strips and opens one in a bottom sheet; a tablet in
/// landscape keeps the list on the left and the detail fixed on the right.
/// The segments, the family field and the count stay put; only the list under
/// them scrolls and changes.
class BlendChartPage extends StatefulWidget {
  const BlendChartPage({super.key});

  /// Key of the page body.
  static const Key pageKey = Key('blend-chart-page');

  /// Replaces the computation in tests, where an isolate never finishes under
  /// the fake clock.
  @visibleForTesting
  static BlendChartBuilder? debugBuilder;

  /// Forgets the computed charts.
  @visibleForTesting
  static void debugClearCache() => _cache.clear();

  /// Pushes the page on the nearest navigator.
  static Future<void> open(BuildContext context) =>
      AppScope.push(context, const BlendChartPage());

  @override
  State<BlendChartPage> createState() => _BlendChartPageState();
}

class _BlendChartPageState extends State<BlendChartPage> {
  AppScope? _scope;
  final List<StreamSubscription<Object?>> _subscriptions =
      <StreamSubscription<Object?>>[];
  _Data? _data;
  int _loadToken = 0;
  final Set<String> _computing = <String>{};
  _Source _source = _Source.mine;

  /// The family shown; `null` is all of them.
  CompactFamily? _family;

  /// The blend of the detail pane (tablet landscape), and the last one opened
  /// in a sheet: turning the tablet keeps it on screen.
  String? _selected;

  /// The open sheet with a blend, if any.
  ModalRoute<dynamic>? _sheet;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppScope scope = AppScope.of(context);
    if (identical(scope, _scope)) return;
    _scope = scope;
    _cancel();
    void reload(Object? _) => unawaited(_load());
    // The collection, the brand, "Mix my brands", a dried-out mark, an own
    // colour or a custom marker: the chart follows them all.
    _subscriptions.addAll(<StreamSubscription<Object?>>[
      scope.settings.changes.listen(reload),
      scope.dried.changes.listen(reload),
      scope.markers.catalogChanges.listen(reload),
    ]);
    unawaited(_load());
  }

  void _cancel() {
    for (final StreamSubscription<Object?> s in _subscriptions) {
      s.cancel();
    }
    _subscriptions.clear();
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final int token = ++_loadToken;
    final CollectionSnapshot snapshot = await CollectionSnapshot.load(
      _scope!,
      respectScope: true,
    );
    if (!mounted || token != _loadToken) return;
    setState(() => _data = _Data(snapshot));
    _ensureChart();
  }

  /// Computes the chart of the segment on screen unless it is already there.
  void _ensureChart() {
    final _Data? data = _data;
    if (data == null) return;
    final _Pool pool = data.pool(_source);
    final String key = pool.signature;
    if (_cache.containsKey(key) || !_computing.add(key)) return;
    final BlendChartBuilder build =
        BlendChartPage.debugBuilder ?? _buildInBackground;
    build(pool.markers)
        .catchError((Object _) => BlendChart.empty)
        .then((BlendChart chart) {
          _computing.remove(key);
          _cache[key] = chart;
          while (_cache.length > _cacheSize) {
            _cache.remove(_cache.keys.first);
          }
          if (mounted) setState(() {});
        });
  }

  void _setSource(_Source source) {
    setState(() => _source = source);
    _ensureChart();
  }

  void _setFamily(CompactFamily? family) => setState(() => _family = family);

  Future<void> _pickFamily(BlendChart chart) async {
    final _FamilyChoice? choice = await showInkSheet<_FamilyChoice>(
      context: context,
      builder: (BuildContext context) =>
          _FamilySheet(chart: chart, selected: _family),
    );
    if (choice != null && mounted) _setFamily(choice.family);
  }

  void _openInPalette(BlendChartEntry entry) {
    final String title = context.l10n.blendChartTitle;
    final PaletteDraft draft = PaletteDraft(
      title: title,
      useTitleForSave: false,
      suggestions: <PaletteSuggestion>[
        for (final (int i, String role) in const <String>[
          'Light',
          'Base',
          'Shadow',
        ].indexed)
          PaletteSuggestion(
            color: entry.colors[i],
            reason: PaletteReasons.blendChart,
            role: role,
          ),
      ],
    );
    // Back to the shell first: the question "Replace this palette?" the
    // Palette tab may ask must not be popped with these pages.
    Navigator.of(context).popUntil((Route<dynamic> route) => route.isFirst);
    paletteDraft.value = draft;
  }

  void _openCollection() {
    final NavigatorState navigator = Navigator.of(context);
    if (navigator.canPop()) {
      // The page is a tool of My collection.
      navigator.pop();
    } else {
      CollectionPage.open(context);
    }
  }

  Widget _detail(_Data data, BlendChartEntry entry, {required bool inSheet}) =>
      BlendDetail(
        scope: _scope!,
        entry: entry,
        mixed: data.pool(_source).mixed,
        ownedIds: data.ownedIds,
        inSheet: inSheet,
        onOpenPalette: () => _openInPalette(entry),
      );

  Future<void> _openSheet(_Data data, BlendChartEntry entry) async {
    _selected = blendKey(entry);
    await showInkSheet<void>(
      context: context,
      builder: (BuildContext context) {
        _sheet = ModalRoute.of(context);
        return SingleChildScrollView(
          child: _detail(data, entry, inSheet: true),
        );
      },
    );
    _sheet = null;
  }

  /// The pane shows the blend now: its sheet would only cover it.
  void _closeSheet() {
    final ModalRoute<dynamic>? sheet = _sheet;
    if (sheet == null) return;
    _sheet = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (sheet.isActive) sheet.navigator?.removeRoute(sheet);
    });
  }

  @override
  Widget build(BuildContext context) {
    final _Data? data = _data;
    final BlendChart? chart = data == null
        ? null
        : _cache[data.pool(_source).signature];
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.blendChartTitle)),
      body: KeyedSubtree(
        key: BlendChartPage.pageKey,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            if (!InkLayout.isSplit(constraints.biggest)) {
              return InkReadableWidth(
                child: _list(context, data, chart, split: false),
              );
            }
            _closeSheet();
            final List<BlendChartEntry> shown = _shown(chart);
            final BlendChartEntry? selected = shown.isEmpty
                ? null
                : shown.firstWhere(
                    (BlendChartEntry e) => blendKey(e) == _selected,
                    orElse: () => shown.first,
                  );
            final InkColors ink = InkColors.of(context);
            return DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: ink.line)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(
                    width: (constraints.maxWidth * 0.41).clamp(360, 520),
                    child: _list(
                      context,
                      data,
                      chart,
                      split: true,
                      selected: selected,
                    ),
                  ),
                  Expanded(
                    child: InkDetailPane(
                      key: const ValueKey<String>('blend-chart-pane'),
                      child: selected == null
                          ? const SizedBox.expand()
                          : SingleChildScrollView(
                              key: ValueKey<String>(blendKey(selected)),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 520,
                                  ),
                                  child: _detail(
                                    data!,
                                    selected,
                                    inSheet: false,
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  List<BlendChartEntry> _shown(BlendChart? chart) {
    if (chart == null) return const <BlendChartEntry>[];
    final CompactFamily? family = _family;
    return family == null ? chart.blends : chart.forFamily(family);
  }

  /// The controls and, under them, the list or the state that replaces it.
  Widget _list(
    BuildContext context,
    _Data? data,
    BlendChart? chart, {
    required bool split,
    BlendChartEntry? selected,
  }) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final int count = _shown(chart).length;
    final CompactFamily? family = _family;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            InkSpacing.group,
            InkSpacing.gutter,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              InkSegmented<_Source>(
                key: const ValueKey<String>('blend-chart-source'),
                expand: true,
                semanticLabel: l10n.blendChartSource,
                selected: _source,
                onChanged: _setSource,
                segments: <InkSegment<_Source>>[
                  InkSegment<_Source>(
                    value: _Source.mine,
                    label: l10n.blendChartMine,
                  ),
                  InkSegment<_Source>(
                    value: _Source.brand,
                    label: l10n.blendChartBrand,
                  ),
                ],
              ),
              const SizedBox(height: InkSpacing.s12),
              _FamilyField(
                key: const ValueKey<String>('blend-chart-family'),
                family: family,
                onTap: chart == null ? null : () => _pickFamily(chart),
              ),
              const SizedBox(height: InkSpacing.block),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: <Widget>[
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        chart == null ? ' ' : l10n.blendChartCount(count),
                        key: const ValueKey<String>('blend-chart-count'),
                        style: AppTypography.section.copyWith(color: ink.fg),
                      ),
                    ),
                  ),
                  const SizedBox(width: InkSpacing.s8),
                  Text(
                    l10n.blendChartOrder,
                    style: AppTypography.data.copyWith(color: ink.fg2),
                  ),
                ],
              ),
              const SizedBox(height: InkSpacing.group),
            ],
          ),
        ),
        Expanded(
          // A new segment or family starts at the top.
          child: KeyedSubtree(
            key: ValueKey<String>('${_source.name}-${family?.name}'),
            child: _body(
              context,
              data,
              chart,
              split: split,
              selected: selected,
            ),
          ),
        ),
      ],
    );
  }

  Widget _body(
    BuildContext context,
    _Data? data,
    BlendChart? chart, {
    required bool split,
    BlendChartEntry? selected,
  }) {
    final AppLocalizations l10n = context.l10n;
    // In the split layout every tile has room for the frame of the selection.
    final double side = split
        ? InkSpacing.gutter - InkSpacing.s8
        : InkSpacing.gutter;
    final EdgeInsets padding = EdgeInsets.fromLTRB(
      side,
      0,
      side,
      InkSpacing.pageBottomOf(context),
    );
    if (data == null || chart == null) {
      return Semantics(
        label: l10n.blendChartLoading,
        child: ListView.builder(
          key: const ValueKey<String>('blend-chart-loading'),
          padding: EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            InkSpacing.group,
            InkSpacing.gutter,
            padding.bottom,
          ),
          itemCount: 5,
          itemBuilder: (BuildContext context, int index) => Padding(
            padding: EdgeInsets.only(
              bottom:
                  InkSpacing.s12 +
                  InkSpacing.s4 +
                  MediaQuery.textScalerOf(context).scale(_codeLine),
            ),
            child: const SkeletonBlock(
              height: _stripHeight,
              radius: InkRadii.control,
            ),
          ),
        ),
      );
    }
    if (chart.isEmpty || _shown(chart).isEmpty) {
      return SingleChildScrollView(
        padding: padding,
        child: _empty(context, data, chart),
      );
    }

    final _Pool pool = data.pool(_source);
    final NameDisplayMode names = _scope!.settings.nameDisplayMode;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // Two strips side by side where each keeps a comfortable width.
        final int columns = InkLayout.columns(
          constraints.maxWidth - 2 * InkSpacing.gutter,
          minExtent: 220,
          max: 2,
        );
        // Rows of the list: a family heading, or up to [columns] blends.
        final List<Object> rows = <Object>[];
        void addBlends(List<BlendChartEntry> blends) {
          for (int i = 0; i < blends.length; i += columns) {
            rows.add(blends.skip(i).take(columns).toList());
          }
        }

        if (_family == null) {
          for (final CompactFamily f in chart.families) {
            rows.add(f);
            addBlends(chart.forFamily(f));
          }
        } else {
          addBlends(chart.forFamily(_family!));
        }

        Widget tile(BlendChartEntry entry) => _BlendTile(
          key: ValueKey<String>('blend-chart-tile-${blendKey(entry)}'),
          entry: entry,
          names: names,
          mixed: pool.mixed,
          framed: split,
          selected:
              split &&
              selected != null &&
              blendKey(selected) == blendKey(entry),
          onTap: () {
            if (split) {
              setState(() => _selected = blendKey(entry));
            } else {
              _openSheet(data, entry);
            }
          },
        );

        return ListView.builder(
          key: const ValueKey<String>('blend-chart-list'),
          padding: padding,
          itemCount: rows.length,
          itemBuilder: (BuildContext context, int index) {
            final Object row = rows[index];
            if (row is CompactFamily) {
              return Padding(
                padding: EdgeInsets.only(
                  left: split ? InkSpacing.s8 : 0,
                  right: split ? InkSpacing.s8 : 0,
                  top: index == 0 ? 0 : InkSpacing.s12,
                ),
                child: InkGroupHead(
                  l10n.compactFamilyLabel(row),
                  trailing: '${chart.countFor(row)}',
                ),
              );
            }
            final List<BlendChartEntry> blends = row as List<BlendChartEntry>;
            if (columns == 1) return tile(blends.single);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int c = 0; c < columns; c++) ...<Widget>[
                  if (c > 0) const SizedBox(width: InkSpacing.s8),
                  Expanded(
                    child: c < blends.length
                        ? tile(blends[c])
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }

  /// What replaces the list when it has nothing to show.
  Widget _empty(BuildContext context, _Data data, BlendChart chart) {
    final AppLocalizations l10n = context.l10n;
    final _Pool pool = data.pool(_source);
    final bool mine = _source == _Source.mine;
    final String brand = brandLabel(l10n, data.snapshot.activeBrand);

    Widget seeBrand() => InkButton.secondary(
      key: const ValueKey<String>('blend-chart-see-brand'),
      label: l10n.blendChartSeeBrand,
      maxLines: null,
      onPressed: () => _setSource(_Source.brand),
    );

    final String title;
    final String message;
    final List<Widget> actions = <Widget>[];
    var icon = InkIcons.droplet;
    if (mine && data.snapshot.owned.isEmpty) {
      title = l10n.missingMarkersTitle(brand);
      message = '';
      actions.addAll(<Widget>[
        InkButton.secondary(
          key: const ValueKey<String>('blend-chart-to-collection'),
          label: l10n.missingMarkersAction,
          maxLines: null,
          onPressed: _openCollection,
        ),
        seeBrand(),
      ]);
    } else if (mine && pool.markers.isEmpty) {
      icon = InkIcons.dropletOff;
      title = l10n.driedTitle;
      message = l10n.allMarkersDried;
      actions.add(seeBrand());
    } else if (pool.blendable < BlendChartRules.blendLength) {
      title = l10n.blendChartFewTitle;
      message = mine
          ? l10n.blendChartFewBody(pool.blendable)
          : l10n.blendChartFewBrandBody(brand);
      if (mine) actions.add(seeBrand());
    } else if (chart.isEmpty) {
      title = l10n.blendChartNoneTitle;
      message = mine ? l10n.blendChartNoneMine : l10n.blendChartNoneBrand;
      if (mine) actions.add(seeBrand());
    } else {
      title = l10n.blendChartFamilyEmptyTitle(
        l10n.compactFamilyLabel(_family!),
      );
      message = mine
          ? l10n.blendChartFamilyEmptyMine
          : l10n.blendChartFamilyEmptyBrand;
      actions.add(
        InkButton.secondary(
          key: const ValueKey<String>('blend-chart-see-all'),
          label: l10n.blendChartSeeAll,
          maxLines: null,
          onPressed: () => _setFamily(null),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: InkSpacing.section),
      child: EmptyState(
        key: const ValueKey<String>('blend-chart-empty'),
        icon: icon,
        title: title,
        message: message.isEmpty ? null : message,
        actions: actions,
      ),
    );
  }
}

/// Height of the strip of a list tile, and of the line of codes under it.
const double _stripHeight = 44, _codeLine = 22, _brandLine = 16;

/// One blend of the list: the strip, and each code under its colour.
class _BlendTile extends StatelessWidget {
  const _BlendTile({
    super.key,
    required this.entry,
    required this.names,
    required this.mixed,
    required this.framed,
    required this.selected,
    required this.onTap,
  });

  final BlendChartEntry entry;
  final NameDisplayMode names;
  final bool mixed;

  /// Whether the tile keeps room for the frame of the selection.
  final bool framed;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    String say(MarkerColor c) =>
        blendMarkerSpoken(l10n, c, names, mixed: mixed);
    const List<Alignment> alignments = <Alignment>[
      Alignment.centerLeft,
      Alignment.center,
      Alignment.centerRight,
    ];

    Widget line(double height, TextStyle style, String Function(int) text) =>
        SizedBox(
          height: scaler.scale(height),
          child: Row(
            children: <Widget>[
              for (int i = 0; i < alignments.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: InkSpacing.s8),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: alignments[i],
                    child: Text(text(i), maxLines: 1, style: style),
                  ),
                ),
              ],
            ],
          ),
        );

    final Widget tile = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        BlendStrip(
          entry: entry,
          height: _stripHeight,
          names: names,
          mixed: mixed,
        ),
        const SizedBox(height: InkSpacing.s4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: InkSpacing.s2),
          child: Column(
            children: <Widget>[
              if (mixed)
                line(
                  _brandLine,
                  AppTypography.caption.copyWith(color: ink.fg2),
                  (int i) => brandShortLabel(
                    l10n,
                    MarkerBrand.fromId(entry.colors[i].brandId),
                  ),
                ),
              line(
                _codeLine,
                AppTypography.code.copyWith(color: ink.fg),
                (int i) => names == NameDisplayMode.both
                    ? entry.colors[i].newCode
                    : entry.colors[i].displayCode(names),
              ),
              // New and old codes do not fit side by side under a third of a
              // strip: the old one has a line of its own.
              if (names == NameDisplayMode.both)
                line(_brandLine, AppTypography.data.copyWith(color: ink.fg2), (
                  int i,
                ) {
                  final MarkerColor c = entry.colors[i];
                  return c.oldCode == c.newCode ? '' : c.oldCode;
                }),
            ],
          ),
        ),
      ],
    );

    return Padding(
      padding: EdgeInsets.only(bottom: framed ? InkSpacing.s4 : InkSpacing.s12),
      child: Semantics(
        button: true,
        selected: framed ? selected : null,
        excludeSemantics: true,
        onTap: onTap,
        label: l10n.blendChartStripSemantics(
          say(entry.light),
          say(entry.middle),
          say(entry.dark),
        ),
        child: Material(
          color: selected ? ink.raised : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: InkRadii.cardRadius,
            side: framed
                ? BorderSide(color: selected ? ink.action : Colors.transparent)
                : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: InkRadii.cardRadius,
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.all(framed ? InkSpacing.s8 : 0),
              child: tile,
            ),
          ),
        ),
      ),
    );
  }
}

/// The colours that stand for each family in the picker. They are pictures of
/// a family, not theme colours.
const Map<CompactFamily, List<String>> _familyColours =
    <CompactFamily, List<String>>{
      CompactFamily.pinks: <String>['#F6A6BD', '#ED5EA2', '#AF5065'],
      CompactFamily.reds: <String>['#E5727E', '#DF3E35', '#A4000A'],
      CompactFamily.oranges: <String>['#FFAF71', '#E89B53', '#C68E54'],
      CompactFamily.browns: <String>['#AF967A', '#96716B', '#704123'],
      CompactFamily.yellows: <String>['#FCF39B', '#FFD348', '#E49C01'],
      CompactFamily.greens: <String>['#B3E187', '#6BB180', '#13904D'],
      CompactFamily.turquoises: <String>['#9DD9DC', '#37BEBD', '#2B948E'],
      CompactFamily.blues: <String>['#07A5D7', '#43719B', '#264FB3'],
      CompactFamily.violets: <String>['#D293CE', '#A76AB7', '#804E83'],
      CompactFamily.greys: <String>['#CED0D2', '#9AA3AC', '#666063'],
    };

/// The small picture of a family, or of all of them (`null`).
class _FamilySwatch extends StatelessWidget {
  const _FamilySwatch(this.family);

  final CompactFamily? family;

  @override
  Widget build(BuildContext context) {
    final CompactFamily? family = this.family;
    final List<Color> colors = <Color>[
      for (final String hex
          in family == null
              ? const <String>['#ED5EA2', '#E89B53', '#6BB180', '#43719B']
              : _familyColours[family]!)
        swatchColor(hex),
    ];
    return ExcludeSemantics(
      child: Container(
        width: 40,
        height: InkGeometry.swatchSm,
        decoration: BoxDecoration(
          borderRadius: InkRadii.xsRadius,
          // Four bands for "all", one blend for a family.
          gradient: LinearGradient(
            colors: family == null
                ? <Color>[
                    for (final Color c in colors) ...<Color>[c, c],
                  ]
                : colors,
            stops: family == null
                ? const <double>[0, .25, .25, .5, .5, .75, .75, 1]
                : null,
          ),
        ),
      ),
    );
  }
}

/// The field that says which family is shown and opens the picker.
class _FamilyField extends StatelessWidget {
  const _FamilyField({super.key, required this.family, required this.onTap});

  final CompactFamily? family;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final CompactFamily? family = this.family;
    final String label = family == null
        ? l10n.blendChartAllFamilies
        : l10n.compactFamilyLabel(family);
    return Semantics(
      button: true,
      enabled: onTap != null,
      excludeSemantics: true,
      onTap: onTap,
      label: '${l10n.blendChartFamilyTitle}: $label',
      child: Material(
        color: ink.surface,
        shape: RoundedRectangleBorder(
          borderRadius: InkRadii.inputRadius,
          side: BorderSide(color: ink.strong),
        ),
        child: InkWell(
          borderRadius: InkRadii.inputRadius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: InkGeometry.fieldHeight,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: InkSpacing.s12,
                vertical: InkSpacing.s8,
              ),
              child: Row(
                children: <Widget>[
                  _FamilySwatch(family),
                  const SizedBox(width: InkSpacing.s12),
                  Expanded(
                    child: Text(
                      label,
                      style: AppTypography.button.copyWith(color: ink.fg),
                    ),
                  ),
                  InkIcon(
                    InkIcons.chevronDown,
                    size: InkGeometry.mediumIcon,
                    color: ink.fg2,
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

/// What the picker returns (`null` from the sheet means "closed").
class _FamilyChoice {
  const _FamilyChoice(this.family);

  final CompactFamily? family;
}

/// "All" and the ten families, each with its count.
class _FamilySheet extends StatelessWidget {
  const _FamilySheet({required this.chart, required this.selected});

  final BlendChart chart;
  final CompactFamily? selected;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final List<CompactFamily?> options = <CompactFamily?>[
      null,
      ...CompactFamily.values,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(right: InkSpacing.sheetCloseClearance),
          child: Semantics(
            header: true,
            child: Text(
              l10n.blendChartFamilyTitle,
              style: AppTypography.section.copyWith(color: ink.fg),
            ),
          ),
        ),
        const SizedBox(height: InkSpacing.group),
        Flexible(
          child: ListView.separated(
            key: const ValueKey<String>('blend-chart-families'),
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: options.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (BuildContext context, int index) {
              final CompactFamily? family = options[index];
              final int count = family == null
                  ? chart.length
                  : chart.countFor(family);
              final String label = family == null
                  ? l10n.blendChartAllFamilies
                  : l10n.compactFamilyLabel(family);
              void pick() => Navigator.of(context).pop(_FamilyChoice(family));
              return ChoiceSemantics(
                key: ValueKey<String>(
                  'blend-chart-family-${family?.name ?? 'all'}',
                ),
                label: '$label, ${l10n.blendChartCount(count)}',
                selected: family == selected,
                onTap: pick,
                child: InkWell(
                  onTap: pick,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: InkGeometry.androidTarget,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: InkSpacing.s8,
                      ),
                      child: Row(
                        children: <Widget>[
                          _FamilySwatch(family),
                          const SizedBox(width: InkSpacing.s12),
                          Expanded(
                            child: Text(
                              label,
                              style: AppTypography.body.copyWith(
                                color: count == 0 ? ink.fg2 : ink.fg,
                              ),
                            ),
                          ),
                          Text(
                            '$count',
                            style: AppTypography.data.copyWith(color: ink.fg2),
                          ),
                          SizedBox(
                            width: InkGeometry.checkSlot,
                            child: family == selected
                                ? Align(
                                    alignment: Alignment.centerRight,
                                    child: InkIcon(
                                      InkIcons.check,
                                      size: InkGeometry.mediumIcon,
                                      color: ink.action,
                                    ),
                                  )
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
