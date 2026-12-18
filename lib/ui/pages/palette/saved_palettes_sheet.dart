import '../../widgets/brand_label.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/models.dart';
import '../../../core/palette_card_layout.dart';
import '../../../core/scene_catalog.dart';
import '../../icons/ink_icons.dart';
import '../../share/share_actions.dart';
import '../../share/share_sink.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_overflow_menu.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/page_header.dart';
import '../../widgets/palette_strip.dart';
import '../diary/artwork_entry_page.dart';
import '../settings/dialogs.dart';
import 'palette_draft.dart';
import 'palette_photo_scene.dart';
import 'palette_roles.dart';
import 'palette_share.dart';
import '../page_try/page_try_page.dart';
import '../../../l10n/l10n.dart';

/// The palettes saved for one brand, as a draggable selector (spec §2.2):
/// the ones saved under it and the ones that mix it with other brands,
/// whatever brand was in use when they were saved
/// (`SavedPaletteRepository.listedFor`).
///
/// The list left the Palette page (and the Settings screen, which keeps a
/// summary row): it opens on demand from the page header, one row per palette
/// with its strip, its name and its meta line. Tapping a row loads it in the
/// Palette tab; each row has a "⋯" with Share · Add to the diary · Delete.
/// The rows and their menu are the same wherever the sheet opens (the Palette
/// page or Settings). In Settings the sheet also carries "Clear all" in its
/// own "⋯".
class SavedPalettesSheet extends StatelessWidget {
  const SavedPalettesSheet({
    super.key,
    required this.scope,
    required this.brand,
    required this.palettes,
    required this.colors,
    required this.scrollController,
    required this.onLoad,
    required this.onShare,
    required this.onAddToDiary,
    this.onImport,
    this.allowClearAll = false,
  });

  /// The app services: the repository that deletes and the catalog.
  final AppScope scope;

  /// The brand whose palettes are listed.
  final MarkerBrand brand;

  /// The palettes listed for [brand]; created once by [show] so the builder
  /// of the draggable sheet never resubscribes.
  final Stream<List<SavedPalette>> palettes;

  /// The markers of [brand], to resolve a saved code to its colour.
  final Future<List<MarkerColor>> colors;

  /// Binds the sheet's drag to the list (see [showInkDraggableSheet]).
  final ScrollController scrollController;

  /// Loads the palette into the builder (the Palette page hands it its own
  /// loader; [show] hands the palette over to the Palette tab by default).
  final ValueChanged<SavedPalette> onLoad;

  /// Shares the palette as an image.
  final void Function(BuildContext, SavedPalette) onShare;

  /// Starts a diary entry linked to the palette. The context is the row's, in
  /// the open sheet: a notice shown through its messenger sits above the scrim.
  final void Function(BuildContext, SavedPalette) onAddToDiary;

  /// Opens "Import from text" (the sheet closes first). `null` hides the
  /// button (Settings).
  final VoidCallback? onImport;

  /// Whether the sheet has the "⋯" at its top right (Settings): only then the
  /// title leaves room for it.
  final bool allowClearAll;

  /// Opens the selector. [allowClearAll] adds "Clear all" to the sheet's "⋯".
  static Future<void> show(
    BuildContext context, {
    required AppScope scope,
    required MarkerBrand brand,
    ValueChanged<SavedPalette>? onLoad,
    void Function(BuildContext, SavedPalette)? onShare,
    void Function(BuildContext, SavedPalette)? onAddToDiary,
    VoidCallback? onImport,
    ShareSink? shareSink,
    bool allowClearAll = false,
  }) {
    // Created once here: the draggable sheet rebuilds its builder on every
    // drag, so neither the stream nor the future may be made inside it.
    final Stream<List<SavedPalette>> palettes = scope.savedPalettes.watchListed(
      brand,
    );
    // The colours of the brand and of every other brand its saved palettes
    // hold (a palette saved with "Mix my brands" keeps its brands). A brand
    // whose catalogue cannot be read just leaves its markers grey.
    final Set<MarkerBrand> brands = <MarkerBrand>{
      brand,
      for (final SavedPalette palette in scope.savedPalettes.listedFor(brand))
        for (final String id in palette.brandIds)
          if (MarkerBrand.byId[id] case final MarkerBrand other) other,
    };
    final Future<List<MarkerColor>> colors =
        Future.wait(<Future<List<MarkerColor>>>[
          for (final MarkerBrand b in brands)
            scope.markers
                .loadColors(b)
                .then(
                  (List<MarkerColor> list) => list,
                  onError: (Object _) => const <MarkerColor>[],
                ),
        ]).then(
          (List<List<MarkerColor>> lists) => <MarkerColor>[
            for (final List<MarkerColor> list in lists) ...list,
          ],
        );
    // Without the Palette page's own handlers (Settings), a row opens in the
    // Palette tab and Share / Add to the diary work from the sheet itself.
    final ValueChanged<SavedPalette> load =
        onLoad ?? (SavedPalette palette) => paletteSavedDraft.value = palette;
    final void Function(BuildContext, SavedPalette) diary =
        onAddToDiary ??
        (BuildContext rowContext, SavedPalette palette) =>
            unawaited(_addToDiary(rowContext, context, palette));
    return showInkDraggableSheet<void>(
      context: context,
      initial: 0.5,
      snaps: const <double>[0.5, 1.0],
      actions: <Widget>[
        if (allowClearAll)
          InkOverflowMenu(
            key: const ValueKey<String>('palette-saved-overflow'),
            items: <InkMenuItem>[
              InkMenuItem(
                key: const ValueKey<String>('palette-clear-all'),
                label: context.l10n.settingsClearPalettes,
                icon: InkIcons.trash2,
                destructive: true,
                onSelected: () => _clearAll(context, scope, brand),
              ),
            ],
          ),
      ],
      // `context` stays the one that opened the sheet (the owner of the notice
      // of a share: its route and its Settings tab); the sheet's own is not
      // named here.
      builder: (BuildContext sheetContext, ScrollController scroll) =>
          SavedPalettesSheet(
            scope: scope,
            brand: brand,
            palettes: palettes,
            colors: colors,
            scrollController: scroll,
            onLoad: load,
            onShare:
                onShare ??
                (BuildContext rowContext, SavedPalette palette) => unawaited(
                  _share(
                    rowContext,
                    context,
                    colors,
                    palette,
                    shareSink ?? const SystemShareSink(),
                  ),
                ),
            onAddToDiary: diary,
            onImport: onImport,
            allowClearAll: allowClearAll,
          ),
    );
  }

  /// Shares a saved palette as an image (the sheet's own default).
  ///
  /// [context] is a row of the open sheet: a failure shows in the sheet's own
  /// messenger, so it is seen above the scrim while the sheet is open.
  /// [owner] is the context that opened the sheet; it decides whether the
  /// notice is still wanted (its route and its Settings tab).
  static Future<void> _share(
    BuildContext context,
    BuildContext owner,
    Future<List<MarkerColor>> colors,
    SavedPalette palette,
    ShareSink sink,
  ) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final AppLocalizations t = context.l10n;
    final NoticeTarget target = NoticeTarget(context, owner: owner);
    try {
      final PaletteCardData data = savedPaletteCardData(
        palette: palette,
        catalog: await colors,
        baseRole: t.roleLabel(PaletteRoles.base),
        brandLabel: (brand) => brandLabel(t, brand),
      );
      // None of its codes are in the catalogue any more: nothing to draw.
      if (data.entries.isEmpty) throw StateError('empty palette');
      await sharePaletteCard(sink, data);
    } catch (_) {
      if (!target.isCurrent) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const ValueKey<String>('palette-share-failed'),
            content: Text(t.shareFailed),
          ),
        );
    }
  }

  /// Starts a diary entry linked to a saved palette (the sheet's own default).
  ///
  /// [context] is a row of the open sheet, which stays open under the diary
  /// page: the confirmation shows in the sheet's own messenger, above the
  /// scrim. [owner] is the context that opened the sheet; it decides whether
  /// the notice is still wanted (its route and its Settings tab).
  static Future<void> _addToDiary(
    BuildContext context,
    BuildContext owner,
    SavedPalette palette,
  ) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final String notice = context.l10n.diaryAddedNotice;
    final NoticeTarget target = NoticeTarget(context, owner: owner);
    final bool saved = await ArtworkEntryPage.open(context, palette: palette);
    if (!saved || !target.isCurrent) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(notice)));
  }

  static Future<void> _clearAll(
    BuildContext context,
    AppScope scope,
    MarkerBrand brand,
  ) async {
    final AppLocalizations t = context.l10n;
    final bool confirmed = await confirmAction(
      context,
      title: t.settingsClearPalettesTitle,
      body: t.settingsClearPalettesBody,
      confirmLabel: t.settingsClearPalettes,
    );
    if (!confirmed) return;
    // Everything the sheet lists: the brand's own palettes and the mixed
    // ones stored under another brand.
    for (final SavedPalette palette in scope.savedPalettes.listedFor(brand)) {
      if (palette.brandId != brand.id) {
        await scope.savedPalettes.delete(
          MarkerBrand.fromId(palette.brandId),
          palette.id,
        );
      }
    }
    await scope.savedPalettes.clearBrand(brand);
  }

  Future<void> _delete(BuildContext context, SavedPalette palette) async {
    final AppLocalizations t = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        // Scrolls when the words are larger than the room (a large text size).
        scrollable: true,
        title: Text(t.paletteDeleteDialogTitle),
        content: Text(t.paletteDeleteDialogBody),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(t.paletteSaveDialogCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('palette-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(t.paletteDeleteButton),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // Under the brand it is stored with, which a mixed palette listed here
    // need not share with the list.
    await scope.savedPalettes.delete(
      MarkerBrand.fromId(palette.brandId),
      palette.id,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    final Widget title = Padding(
      padding: EdgeInsets.only(
        right: allowClearAll ? InkGeometry.target * 2 + InkSpacing.s8 : 0,
      ),
      child: InkSectionHeading(t.paletteSavedTitle),
    );
    // The sheet covers the page below it, so a notice shown there (the
    // page's Scaffold, or the shell's) would sit under the scrim. The sheet
    // has its own messenger: a notice of an action started here (a failed
    // share) shows over the list, inside the sheet, and goes with it.
    return ScaffoldMessenger(
      child: Scaffold(
        primary: false,
        backgroundColor: Colors.transparent,
        body: _list(context, t, ink, title),
      ),
    );
  }

  Widget _list(
    BuildContext context,
    AppLocalizations t,
    InkColors ink,
    Widget title,
  ) {
    return StreamBuilder<List<SavedPalette>>(
      stream: palettes,
      initialData: scope.savedPalettes.listedFor(brand),
      builder:
          (BuildContext context, AsyncSnapshot<List<SavedPalette>> snapshot) {
            final List<SavedPalette> saved =
                snapshot.data ?? const <SavedPalette>[];
            if (saved.isEmpty) {
              return ListView(
                key: const ValueKey<String>('palette-saved-list'),
                controller: scrollController,
                padding: EdgeInsets.zero,
                children: <Widget>[
                  title,
                  const SizedBox(height: InkSpacing.headingGap),
                  Text(
                    t.paletteSavedEmpty,
                    style: AppTypography.secondary.copyWith(color: ink.fg2),
                  ),
                  ..._importButton(context),
                ],
              );
            }
            return FutureBuilder<List<MarkerColor>>(
              future: colors,
              builder:
                  (
                    BuildContext context,
                    AsyncSnapshot<List<MarkerColor>> colors,
                  ) {
                    final Map<String, String> hexByCode = <String, String>{
                      for (final MarkerColor color
                          in colors.data ?? const <MarkerColor>[])
                        color.colorId.toUpperCase(): color.hex,
                    };
                    return ListView(
                      key: const ValueKey<String>('palette-saved-list'),
                      controller: scrollController,
                      padding: EdgeInsets.zero,
                      children: <Widget>[
                        title,
                        const SizedBox(height: InkSpacing.headingGap),
                        for (int i = 0; i < saved.length; i++) ...<Widget>[
                          if (i > 0) const SizedBox(height: InkSpacing.block),
                          _row(context, saved[i], hexByCode),
                        ],
                        ..._importButton(context),
                      ],
                    );
                  },
            );
          },
    );
  }

  /// "Import from text" at the end of the list, when the page offers it.
  List<Widget> _importButton(BuildContext context) {
    final VoidCallback? openImport = onImport;
    if (openImport == null) return const <Widget>[];
    return <Widget>[
      const SizedBox(height: InkSpacing.block),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: InkButton.text(
          key: const ValueKey<String>('palette-import-open'),
          label: context.l10n.paletteImportTitle,
          icon: InkIcons.download,
          // The import sheet takes the place of this one: it opens once
          // this one is closed (`maybePop` answers later, so a sheet pushed
          // right after it would cancel the pop and stack on top).
          onPressed: () async {
            await Navigator.of(context).maybePop();
            openImport();
          },
        ),
      ),
    ];
  }

  Widget _row(
    BuildContext context,
    SavedPalette palette,
    Map<String, String> hexByCode,
  ) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    final List<String> hexes = <String>[
      for (final String code in palette.colorIds)
        hexByCode[code.toUpperCase()] ?? ink.unknownSwatchHex,
    ];
    // A palette that holds another brand than the list's names the brand of
    // every marker, small, over its code.
    final bool branded = palette.showsBrandsUnder(brand.id);
    void load() {
      onLoad(palette);
      Navigator.of(context).maybePop();
    }

    final List<InkMenuItem> items = <InkMenuItem>[
      InkMenuItem(
        key: ValueKey<String>('palette-share-${palette.id}'),
        label: t.paletteShareButton,
        icon: InkIcons.share,
        onSelected: () => onShare(context, palette),
      ),
      InkMenuItem(
        key: ValueKey<String>('palette-try-${palette.id}'),
        label: t.pageTryTitle,
        icon: InkIcons.image,
        onSelected: () => unawaited(PageTryPage.openSaved(context, palette)),
      ),
      InkMenuItem(
        key: ValueKey<String>('palette-diary-${palette.id}'),
        label: t.diaryAdd,
        icon: InkIcons.plus,
        onSelected: () => onAddToDiary(context, palette),
      ),
      InkMenuItem(
        key: ValueKey<String>('palette-delete-${palette.id}'),
        label: t.paletteDeleteButton,
        icon: InkIcons.trash2,
        destructive: true,
        onSelected: () => _delete(context, palette),
      ),
    ];
    final Widget details = Padding(
      padding: const EdgeInsets.symmetric(vertical: InkSpacing.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            palette.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: ink.fg),
          ),
          const SizedBox(height: InkSpacing.s4),
          _SavedLine(
            key: ValueKey<String>('palette-saved-subtitle-${palette.id}'),
            text: t.paletteSavedSubtitle(
              _kindLabel(context, palette),
              palette.paletteSize,
            ),
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: InkGeometry.target,
                ),
                child: InkWell(
                  key: ValueKey<String>('palette-load-${palette.id}'),
                  onTap: load,
                  child: details,
                ),
              ),
            ),
            InkOverflowMenu(
              key: ValueKey<String>('palette-saved-menu-${palette.id}'),
              items: items,
            ),
          ],
        ),
        const SizedBox(height: InkSpacing.s8),
        InkWell(
          key: ValueKey<String>('palette-load-strip-${palette.id}'),
          onTap: load,
          child: PaletteStrip(
            colors: hexes,
            labels: palette.colorCodes.map(palette.bareCode).toList(),
            brandLabels: branded
                ? <String>[
                    for (final String code in palette.colorCodes)
                      brandShortLabel(context.l10n, palette.brandOf(code)),
                  ]
                : null,
            colorHeight: 32,
            labelStyle: AppTypography.data,
          ),
        ),
      ],
    );
  }

  /// What kind of palette this is: the scene it came from, or the colour
  /// theory mode. A scene that cannot be resolved reads as "Scenes".
  String _kindLabel(BuildContext context, SavedPalette palette) {
    final String? sceneId = palette.scenarioName;
    if (sceneId == null || sceneId.isEmpty) {
      return context.l10n.modeLabel(palette.mode);
    }
    if (sceneId == PhotoScene.savedName) {
      return context.l10n.paletteFromPhotoTitle;
    }
    // Older saves hold the wire value (`ForestScene`), newer ones the id.
    final Scene? scene = SceneCatalog.isInstalled
        ? SceneCatalog.current.find(
            '${sceneId[0].toLowerCase()}${sceneId.substring(1)}',
          )
        : null;
    return scene == null
        ? context.l10n.paletteTypeScenesGroup
        : context.l10n.scenarioLabel(scene);
  }
}

/// Smallest factor a single line of text is scaled down to before it wraps.
const double _minLineScale = 0.8;
const int _wrapLines = 2;

/// One line of text that shrinks, never cuts, when it is wider than the room
/// it has (the same rule as the palette rows): down to [_minLineScale], and
/// past that two lines with an ellipsis.
class _SavedLine extends StatelessWidget {
  const _SavedLine({super.key, required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final TextDirection direction = Directionality.of(context);
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double available = constraints.maxWidth;
        final TextPainter painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: direction,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        final double width = painter.width;
        painter.dispose();
        if (!available.isFinite || width <= available) {
          return Text(text, maxLines: 1, softWrap: false, style: style);
        }
        if (available / width >= _minLineScale) {
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(text, maxLines: 1, softWrap: false, style: style),
          );
        }
        return Text(
          text,
          maxLines: _wrapLines,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(
            fontSize: (style.fontSize ?? 14) * _minLineScale,
          ),
        );
      },
    );
  }
}
