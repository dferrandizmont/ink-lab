import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/collection_selection.dart';
import '../../../core/colourless_blender.dart';
import '../../../core/models.dart';
import '../../../core/purchase_advisor.dart';
import '../../../core/scene_catalog.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/page_header.dart';
import 'marker_status_row.dart';

typedef _PurchaseSnapshot = ({
  List<MarkerColor> range,
  List<MarkerColor> owned,
  List<Scene> scenes,
});

List<VerifiedPurchaseSuggestion> _rankPurchases(_PurchaseSnapshot snapshot) =>
    suggestVerifiedPurchases(
      range: snapshot.range,
      owned: snapshot.owned,
      scenes: snapshot.scenes,
    );

/// "What to buy next" in My collection: the loose markers of the active
/// brand that would bring the user's colours closest to the most drawing
/// scenes (see `suggestPurchases`).
///
/// Shows the three first suggestions and a "See all" that opens the full
/// ranking in a draggable selector (spec §2.6); each row keeps the one-line
/// reason and the button that puts it on the wishlist.
class PurchaseCard extends StatefulWidget {
  const PurchaseCard({
    super.key,
    required this.brand,
    required this.catalog,
    required this.settings,
    required this.nameDisplayMode,
  });

  final MarkerBrand brand;

  /// The colours of [brand].
  final List<MarkerColor> catalog;

  /// The collection of the user.
  final AppSettings settings;

  final NameDisplayMode nameDisplayMode;

  @override
  State<PurchaseCard> createState() => _PurchaseCardState();
}

class _PurchaseCardState extends State<PurchaseCard> {
  AppScope? _scope;
  Stream<Set<String>>? _wishChanges;
  Stream<Set<String>>? _driedChanges;
  Future<SceneCatalog>? _scenes;

  String? _signature;
  SceneCatalog? _sceneCatalog;
  Future<List<VerifiedPurchaseSuggestion>>? _ranking;

  /// The last ranking that finished, and its brand: it stays on screen while
  /// the next one runs.
  List<VerifiedPurchaseSuggestion>? _shown;
  MarkerBrand? _shownBrand;

  /// How many suggestions are shown inline before "See all".
  static const int _inline = 3;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppScope scope = AppScope.of(context);
    if (!identical(scope, _scope)) {
      _scope = scope;
      _wishChanges = scope.wishlist.changes;
      _driedChanges = scope.dried.changes;
      _scenes = scope.markers.loadScenes();
      _signature = null;
    }
  }

  /// Recomputes the ranking when the collection, the catalogue colours or the
  /// dried-out markers changed since the last build.
  Future<List<VerifiedPurchaseSuggestion>>? _refresh(
    AppScope scope,
    SceneCatalog scenes,
  ) {
    final colors = scope.markers.peekColors(widget.brand) ?? widget.catalog;
    final List<String> sets = widget.settings.ownedSetIds.toList()..sort();
    final List<String> extras = widget.settings.extraMarkerIds.toList()..sort();
    final String signature =
        '${widget.brand.id}|${sets.join(',')}|${extras.join(',')}|'
        '${scope.dried.revision}|${scope.markers.colorRevision}|'
        '${colors.length}';
    if (signature == _signature && identical(scenes, _sceneCatalog)) {
      return _ranking;
    }
    _signature = signature;
    _sceneCatalog = scenes;
    final Set<String> dried = scope.dried.ids;
    final List<MarkerColor> range = brandRangeColors(
      colors: colors,
      brand: widget.brand,
    );
    final Iterable<MarkerColor> owned = ownedColors(
      colors: colors,
      brand: widget.brand,
      ownedSetIds: widget.settings.ownedSetIds,
      ownedMarkerCodes: widget.settings.extraMarkerIds,
    ).where((MarkerColor c) => !isColourlessBlender(c));
    return _ranking = owned.isEmpty
        ? null
        : compute(_rankPurchases, (
            range: List<MarkerColor>.unmodifiable(range),
            owned: List<MarkerColor>.unmodifiable(
              owned.where((c) => !dried.contains(c.colorId)),
            ),
            scenes: List<Scene>.unmodifiable(scenes.scenes),
          ), debugLabel: 'purchase-advisor');
  }

  @override
  Widget build(BuildContext context) {
    final AppScope scope = _scope!;
    final InkColors ink = InkColors.of(context);
    return FutureBuilder<SceneCatalog>(
      future: _scenes,
      builder: (BuildContext context, AsyncSnapshot<SceneCatalog> scenes) {
        final SceneCatalog? catalog = scenes.data;
        if (scenes.connectionState != ConnectionState.done) {
          // The catalogue is a bundled asset: a moment.
          return _pending(context, ink, const []);
        }
        if (catalog == null) {
          return _content(
            context,
            scope,
            ink,
            const [],
            hasCollection: true,
            failed: true,
          );
        }
        return StreamBuilder<Set<String>>(
          stream: _driedChanges,
          initialData: scope.dried.ids,
          builder: (BuildContext context, AsyncSnapshot<Set<String>> _) {
            final ranking = _refresh(scope, catalog);
            return FutureBuilder<List<VerifiedPurchaseSuggestion>>(
              future: ranking,
              builder: (context, result) {
                final bool done =
                    result.connectionState == ConnectionState.done;
                if (ranking == null) {
                  _shown = null;
                } else if (done && result.hasData) {
                  _shown = result.data;
                  _shownBrand = widget.brand;
                }
                final failed = ranking != null && done && result.hasError;
                final previous = _shownBrand == widget.brand ? _shown : null;
                // Only a first load has nothing to show meanwhile.
                if (ranking != null && !done && previous == null) {
                  return _pending(
                    context,
                    ink,
                    catalog.scenes,
                    key: const ValueKey<String>('buy-next-pending'),
                  );
                }
                final suggestions =
                    previous ?? const <VerifiedPurchaseSuggestion>[];
                return StreamBuilder<Set<String>>(
                  stream: _wishChanges,
                  initialData: scope.wishlist.ids,
                  builder: (context, _) => _content(
                    context,
                    scope,
                    ink,
                    suggestions,
                    hasCollection: ranking != null,
                    failed: failed,
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  /// Room for the first ranking: the same rows, unseen, so the cards below
  /// stay where they are when the suggestions arrive.
  Widget _pending(
    BuildContext context,
    InkColors ink,
    List<Scene> scenes, {
    Key? key,
  }) {
    final AppLocalizations l10n = context.l10n;
    final String language = Localizations.localeOf(context).languageCode;
    final String names = scenes
        .take(2)
        .map((Scene scene) => scene.nameFor(language))
        .join(', ');
    final List<Widget> rows = <Widget>[
      for (final MarkerColor color in widget.catalog.take(_inline))
        MarkerStatusRow(
          colorId: color.colorId,
          color: color,
          nameDisplayMode: widget.nameDisplayMode,
          notes: <String>[l10n.buyNextReasonScenes(10, names)],
          trailing: const SizedBox.square(dimension: InkGeometry.target),
        ),
    ];
    return Visibility(
      key: key,
      visible: false,
      maintainSize: true,
      maintainAnimation: true,
      maintainState: true,
      child: _layout(l10n, ink, <Widget>[
        ..._listed(ink, rows),
        _seeAll(l10n.commonSeeAll(10), null),
      ]),
    );
  }

  Widget _layout(AppLocalizations l10n, InkColors ink, List<Widget> body) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              InkSpacing.cardH,
              InkSpacing.cardV,
              InkSpacing.cardH,
              0,
            ),
            child: Text(
              l10n.buyNextIntro,
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
          ),
          ...body,
        ],
      );

  List<Widget> _listed(InkColors ink, List<Widget> rows) => <Widget>[
    for (final Widget row in rows) ...<Widget>[
      Divider(
        height: InkGeometry.border,
        thickness: InkGeometry.border,
        color: ink.line,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: InkSpacing.cardH),
        child: row,
      ),
    ],
  ];

  Widget _seeAll(String label, VoidCallback? onPressed, {Key? key}) => Padding(
    padding: const EdgeInsets.fromLTRB(
      InkSpacing.cardH,
      InkSpacing.group,
      InkSpacing.cardH,
      InkSpacing.cardV,
    ),
    child: InkButton.text(
      key: key,
      label: label,
      expand: true,
      onPressed: onPressed,
    ),
  );

  Widget _content(
    BuildContext context,
    AppScope scope,
    InkColors ink,
    List<VerifiedPurchaseSuggestion> suggestions, {
    required bool hasCollection,
    bool failed = false,
  }) {
    final AppLocalizations l10n = context.l10n;
    final String language = Localizations.localeOf(context).languageCode;
    final List<Widget> children = <Widget>[];
    if (!hasCollection) {
      children.add(
        _line(
          l10n.buyNextNoCollection,
          ink,
          key: const ValueKey<String>('buy-next-empty'),
        ),
      );
    } else if (failed) {
      children
        ..add(
          _line(
            l10n.buyNextFailed,
            ink,
            key: const ValueKey<String>('buy-next-failed'),
          ),
        )
        ..add(
          Padding(
            padding: const EdgeInsets.fromLTRB(
              InkSpacing.cardH,
              0,
              InkSpacing.cardH,
              InkSpacing.cardV,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: InkButton.text(
                key: const ValueKey<String>('buy-next-retry'),
                label: l10n.commonTryAgain,
                onPressed: () => setState(() {
                  _scenes = scope.markers.loadScenes();
                  _signature = null;
                }),
              ),
            ),
          ),
        );
    } else if (suggestions.isEmpty) {
      children.add(
        _line(
          l10n.buyNextComplete,
          ink,
          key: const ValueKey<String>('buy-next-complete'),
        ),
      );
    } else {
      children.addAll(
        _listed(ink, <Widget>[
          for (final VerifiedPurchaseSuggestion s in suggestions.take(_inline))
            _row(context, scope, s, l10n, language),
        ]),
      );
      if (suggestions.length > _inline) {
        children.add(
          _seeAll(
            l10n.commonSeeAll(suggestions.length),
            () => _showAll(context, scope, suggestions),
            key: const ValueKey<String>('collection-buy-next-see-all'),
          ),
        );
      }
    }
    return _layout(l10n, ink, children);
  }

  Widget _line(String text, InkColors ink, {required Key key}) => Padding(
    padding: const EdgeInsets.fromLTRB(
      InkSpacing.cardH,
      InkSpacing.group,
      InkSpacing.cardH,
      InkSpacing.cardV,
    ),
    child: Text(
      text,
      key: key,
      style: AppTypography.body.copyWith(color: ink.fg),
    ),
  );

  Widget _row(
    BuildContext context,
    AppScope scope,
    VerifiedPurchaseSuggestion s,
    AppLocalizations l10n,
    String language,
  ) {
    final String id = s.color.colorId;
    final bool wished = scope.wishlist.contains(id);
    return MarkerStatusRow(
      key: ValueKey<String>('buy-next-$id'),
      colorId: id,
      color: s.color,
      nameDisplayMode: widget.nameDisplayMode,
      notes: <String>[
        _reasonText(l10n, s, language),
        if (scope.dried.contains(id)) l10n.buyNextRefill,
      ],
      trailing: InkIconButton(
        key: ValueKey<String>('buy-next-wish-$id'),
        icon: InkIcons.bookmark,
        selected: wished,
        tooltip: wished ? l10n.wishlistRemove : l10n.wishlistAdd,
        onPressed: () => scope.wishlist.toggle(id),
      ),
    );
  }

  Future<void> _showAll(
    BuildContext context,
    AppScope scope,
    List<VerifiedPurchaseSuggestion> suggestions,
  ) {
    final String language = Localizations.localeOf(context).languageCode;
    return showInkDraggableSheet<void>(
      context: context,
      initial: 0.5,
      snaps: const <double>[0.5, 1.0],
      builder: (BuildContext context, ScrollController scroll) =>
          _AllSuggestionsSheet(
            scope: scope,
            suggestions: suggestions,
            nameDisplayMode: widget.nameDisplayMode,
            language: language,
            scrollController: scroll,
          ),
    );
  }
}

/// The full "What to buy next" ranking, in a draggable selector (spec §2.6).
class _AllSuggestionsSheet extends StatelessWidget {
  const _AllSuggestionsSheet({
    required this.scope,
    required this.suggestions,
    required this.nameDisplayMode,
    required this.language,
    required this.scrollController,
  });

  final AppScope scope;
  final List<VerifiedPurchaseSuggestion> suggestions;
  final NameDisplayMode nameDisplayMode;
  final String language;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    return StreamBuilder<Set<String>>(
      stream: scope.wishlist.changes,
      initialData: scope.wishlist.ids,
      builder: (BuildContext context, AsyncSnapshot<Set<String>> snapshot) {
        final Set<String> wished = snapshot.data ?? scope.wishlist.ids;
        final Set<String> dried = scope.dried.ids;
        return SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(
            InkSpacing.cardH,
            0,
            InkSpacing.cardH,
            InkSpacing.sheet,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              InkSectionHeading(l10n.buyNextTitle),
              const SizedBox(height: InkSpacing.group),
              for (final VerifiedPurchaseSuggestion s in suggestions)
                MarkerStatusRow(
                  key: ValueKey<String>('buy-all-${s.color.colorId}'),
                  colorId: s.color.colorId,
                  color: s.color,
                  nameDisplayMode: nameDisplayMode,
                  notes: <String>[
                    _reasonText(l10n, s, language),
                    if (dried.contains(s.color.colorId)) l10n.buyNextRefill,
                  ],
                  trailing: InkIconButton(
                    key: ValueKey<String>('buy-all-wish-${s.color.colorId}'),
                    icon: InkIcons.bookmark,
                    selected: wished.contains(s.color.colorId),
                    tooltip: wished.contains(s.color.colorId)
                        ? l10n.wishlistRemove
                        : l10n.wishlistAdd,
                    onPressed: () => scope.wishlist.toggle(s.color.colorId),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

String _reasonText(
  AppLocalizations l10n,
  VerifiedPurchaseSuggestion s,
  String language,
) {
  if (s.sceneCount == 0) return l10n.buyNextReasonGap;
  final names = s.examples.map((scene) => scene.nameFor(language)).join(', ');
  return l10n.buyNextReasonScenes(s.sceneCount, names);
}
