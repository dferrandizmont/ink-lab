import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/model/custom_marker.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../share/share_sink.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_overflow_menu.dart';
import '../../widgets/ink_segmented.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/section_card.dart';
import 'chart_read/chart_print_page.dart';
import 'chart_read/chart_read_page.dart';
import 'chart_tap_page.dart';
import 'custom_delete.dart';
import 'custom_get_colours_sheet.dart';
import 'custom_marker_page.dart';
import 'custom_paste_page.dart';
import 'custom_sets_sheet.dart';
import 'custom_widgets.dart';
import 'share/set_qr_tools.dart';
import 'share/share_set_sheet.dart';

/// One set of custom markers (spec §4.3): its markers as a list, "Get colours"
/// and "Add markers" always in the same row, and a filter between all of them
/// and the ones that still have no colour. The page is its list.
class CustomSetPage extends StatefulWidget {
  const CustomSetPage({
    super.key,
    required this.setId,
    this.shareSink,
    this.qrTools = const SetQrTools(),
  });

  final String setId;

  /// Where "Share set" hands the file and the text; the system share sheet
  /// when `null`.
  final ShareSink? shareSink;

  /// The QR engine, card renderer and image picker of "As an image".
  final SetQrTools qrTools;

  /// Key of the page body.
  static const Key pageKey = Key('custom-set-page');

  /// Pushes the page of the set [setId] on the nearest navigator.
  static Future<void> open(
    BuildContext context,
    String setId, {
    ShareSink? shareSink,
    SetQrTools qrTools = const SetQrTools(),
  }) => AppScope.push(
    context,
    CustomSetPage(setId: setId, shareSink: shareSink, qrTools: qrTools),
  );

  @override
  State<CustomSetPage> createState() => _CustomSetPageState();
}

enum _Filter { all, noColour }

class _CustomSetPageState extends State<CustomSetPage> {
  _Filter _filter = _Filter.all;
  bool _closing = false;

  @override
  Widget build(BuildContext context) {
    return CustomCatalogBuilder(
      builder: (BuildContext context, CustomCatalog catalog) {
        final CustomMarkerSet? set = catalog.setById(widget.setId);
        if (set == null) {
          // The set is gone (deleted here or elsewhere): leave the page.
          if (!_closing) {
            _closing = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) Navigator.of(context).maybePop();
            });
          }
          return const Scaffold(body: SizedBox.shrink());
        }
        return _body(context, catalog, set);
      },
    );
  }

  Widget _body(
    BuildContext context,
    CustomCatalog catalog,
    CustomMarkerSet set,
  ) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final AppScope scope = AppScope.of(context);
    final List<CustomMarker> markers = <CustomMarker>[
      for (final String code in set.codes)
        if (catalog.markers[code] case final CustomMarker m) m,
    ];
    final int coloured = markers.where((CustomMarker m) => m.isPigment).length;
    final List<CustomMarker> without = <CustomMarker>[
      for (final CustomMarker m in markers)
        if (!m.blender && !m.hasColor) m,
    ];
    final List<CustomMarker> shown = _filter == _Filter.all ? markers : without;
    final String widestAll = _widest(
      (AppLocalizations t) => t.customSetFilterAll(8888),
    );
    final String widestNone = _widest(
      (AppLocalizations t) => t.customSetFilterNoColour(8888),
    );
    return Scaffold(
      appBar: AppBar(
        title: CustomBarTitle(set.name),
        actions: <Widget>[
          InkOverflowMenu(
            key: const ValueKey<String>('custom-set-overflow'),
            items: <InkMenuItem>[
              InkMenuItem(
                key: const ValueKey<String>('custom-set-rename'),
                label: l10n.customSetRename,
                icon: InkIcons.edit3,
                onSelected: () =>
                    showCustomSetNameSheet(context, renameSetId: set.id),
              ),
              InkMenuItem(
                key: const ValueKey<String>('custom-set-share'),
                label: l10n.customSetShare,
                icon: InkIcons.share,
                // A set without markers has nothing to share.
                enabled: markers.isNotEmpty,
                onSelected: () => showShareSetSheet(
                  context,
                  setId: set.id,
                  shareSink: widget.shareSink,
                  qrTools: widget.qrTools,
                ),
              ),
              InkMenuItem(
                key: const ValueKey<String>('custom-set-print-chart'),
                label: l10n.customSetPrintChart,
                icon: InkIcons.printer,
                enabled: markers.isNotEmpty,
                onSelected: () => ChartPrintPage.open(context, set.id),
              ),
              InkMenuItem(
                key: const ValueKey<String>('custom-set-read-chart'),
                label: l10n.customSetReadChart,
                icon: InkIcons.camera,
                enabled: markers.isNotEmpty,
                onSelected: () => ChartReadPage.open(context, set.id),
              ),
              InkMenuItem(
                key: const ValueKey<String>('custom-set-delete'),
                label: l10n.customSetDelete,
                icon: InkIcons.trash2,
                destructive: true,
                onSelected: () => deleteCustomSet(context, scope, set.id),
              ),
            ],
          ),
          const SizedBox(width: InkSpacing.s4),
        ],
      ),
      body: InkReadableWidth(
        child: CustomScrollView(
          key: CustomSetPage.pageKey,
          slivers: <Widget>[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                InkSpacing.gutter,
                InkSpacing.group,
                InkSpacing.gutter,
                InkSpacing.group,
              ),
              sliver: SliverList.list(
                children: <Widget>[
                  Text(
                    l10n.customSetMeta(markers.length, coloured),
                    key: const ValueKey<String>('custom-set-meta'),
                    style: AppTypography.secondary.copyWith(color: ink.fg2),
                  ),
                  const SizedBox(height: InkSpacing.block),
                  // One fixed row, the same with or without markers.
                  CustomButtonPair(
                    firstLabels: allLanguages(
                      (AppLocalizations t) => t.customGetColours,
                    ),
                    secondLabels: allLanguages(
                      (AppLocalizations t) => t.customAddMarkers,
                    ),
                    first: InkButton(
                      key: const ValueKey<String>('custom-get-colours'),
                      label: l10n.customGetColours,
                      expand: true,
                      onPressed: markers.isEmpty
                          ? null
                          : () => _getColours(context, set, markers),
                    ),
                    second: InkButton.secondary(
                      key: const ValueKey<String>('custom-add-markers'),
                      label: l10n.customAddMarkers,
                      expand: true,
                      onPressed: () => _addMarkers(context, set),
                    ),
                  ),
                  if (markers.isNotEmpty) ...<Widget>[
                    const SizedBox(height: InkSpacing.block),
                    InkSegmented<_Filter>(
                      key: const ValueKey<String>('custom-set-filter'),
                      expand: true,
                      selected: _filter,
                      onChanged: (_Filter value) =>
                          setState(() => _filter = value),
                      segments: <InkSegment<_Filter>>[
                        InkSegment<_Filter>(
                          value: _Filter.all,
                          label: l10n.customSetFilterAll(markers.length),
                          reserve: widestAll,
                        ),
                        InkSegment<_Filter>(
                          value: _Filter.noColour,
                          label: l10n.customSetFilterNoColour(without.length),
                          reserve: widestNone,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (markers.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(
                  key: const ValueKey<String>('custom-set-empty'),
                  title: l10n.customSetEmptyTitle,
                  message: l10n.customSetEmptyBody,
                  icon: InkIcons.list,
                  actions: <Widget>[
                    InkButton(
                      key: const ValueKey<String>('custom-empty-paste'),
                      label: l10n.customPasteList,
                      expand: true,
                      onPressed: () =>
                          CustomPastePage.open(context, setId: set.id),
                    ),
                    InkButton.secondary(
                      key: const ValueKey<String>('custom-empty-add'),
                      label: l10n.customAddOne,
                      expand: true,
                      onPressed: () =>
                          CustomMarkerPage.open(context, setId: set.id),
                    ),
                  ],
                ),
              )
            else if (shown.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(InkSpacing.gutter),
                  child: Text(
                    l10n.customSetAllColoured,
                    key: const ValueKey<String>('custom-set-all-coloured'),
                    textAlign: TextAlign.center,
                    style: AppTypography.secondary.copyWith(color: ink.fg2),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: InkSpacing.pageBottomOf(context),
                ),
                sliver: SliverList.separated(
                  itemCount: shown.length,
                  separatorBuilder: (BuildContext _, int _) => const Divider(),
                  itemBuilder: (BuildContext context, int index) => _MarkerRow(
                    key: ValueKey<String>('custom-marker-${shown[index].code}'),
                    marker: shown[index],
                    onTap: () => CustomMarkerPage.open(
                      context,
                      code: shown[index].code,
                      setId: set.id,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// "Get colours": the sheet with the three methods (spec §4.6).
  Future<void> _getColours(
    BuildContext context,
    CustomMarkerSet set,
    List<CustomMarker> markers,
  ) async {
    final CustomColourMethod? method = await showCustomGetColoursSheet(context);
    if (method == null || !context.mounted) return;
    switch (method) {
      case CustomColourMethod.chart:
        await ChartPrintPage.open(context, set.id);
      case CustomColourMethod.photo:
        await ChartTapPage.open(context, set.id);
      case CustomColourMethod.one:
        // The editor of the first marker still without colour (or the first
        // marker when all have one).
        final CustomMarker target = markers.firstWhere(
          (CustomMarker m) => !m.hasColor,
          orElse: () => markers.first,
        );
        await CustomMarkerPage.open(context, code: target.code, setId: set.id);
    }
  }

  Future<void> _addMarkers(BuildContext context, CustomMarkerSet set) async {
    final AppLocalizations l10n = context.l10n;
    final _AddChoice? choice = await showInkSheet<_AddChoice>(
      context: context,
      builder: (BuildContext sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(
              right: InkSpacing.sheetCloseClearance,
            ),
            child: Semantics(
              header: true,
              child: Text(
                l10n.customAddMarkers,
                style: AppTypography.sheetTitle.copyWith(
                  color: InkColors.of(sheetContext).fg,
                ),
              ),
            ),
          ),
          const SizedBox(height: InkSpacing.block),
          InkListCard(
            children: <Widget>[
              InkListRow(
                key: const ValueKey<String>('custom-add-one'),
                label: l10n.customAddOne,
                chevron: true,
                onTap: () => Navigator.of(sheetContext).pop(_AddChoice.one),
              ),
              InkListRow(
                key: const ValueKey<String>('custom-add-paste'),
                label: l10n.customPasteList,
                subtitle: l10n.customSetEmptyBody,
                chevron: true,
                onTap: () => Navigator.of(sheetContext).pop(_AddChoice.paste),
              ),
            ],
          ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case _AddChoice.one:
        await CustomMarkerPage.open(context, setId: set.id);
      case _AddChoice.paste:
        await CustomPastePage.open(context, setId: set.id);
    }
  }

  /// The longest text [label] gives in any language of the app, so a count in
  /// a segment never changes the width of the control.
  static String _widest(String Function(AppLocalizations) label) {
    String widest = '';
    for (final Locale locale in AppLocalizations.supportedLocales) {
      final String text = label(lookupAppLocalizations(locale));
      widest = text.length > widest.length ? text : widest;
    }
    return widest;
  }
}

enum _AddChoice { one, paste }

/// One marker of a set: swatch (hatched without colour), code and name, and
/// its hex, "No colour" or "Colourless blender".
class _MarkerRow extends StatelessWidget {
  const _MarkerRow({super.key, required this.marker, required this.onTap});

  final CustomMarker marker;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final String? hex = marker.hex;
    final String value = marker.blender
        ? l10n.customBlenderLabel
        : hex == null
        ? l10n.customNoColour
        : displayHex(hex);
    return Semantics(
      button: true,
      label: <String>[
        marker.code,
        if (marker.name.isNotEmpty) marker.name,
        value,
      ].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(64, InkGeometry.target + 2 * InkSpacing.s8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: InkSpacing.gutter,
              vertical: InkSpacing.s8,
            ),
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints box) => Row(
                children: <Widget>[
                  CustomSwatch(hex: hex),
                  const SizedBox(width: InkSpacing.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Tooltip(
                          message: marker.code,
                          child: Text(
                            marker.code,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.code.copyWith(color: ink.fg),
                          ),
                        ),
                        if (marker.name.isNotEmpty)
                          Tooltip(
                            message: marker.name,
                            child: Text(
                              marker.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.secondary.copyWith(
                                color: ink.fg,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: InkSpacing.s8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style:
                          (marker.isPigment
                                  ? AppTypography.data
                                  : AppTypography.secondary)
                              .copyWith(color: ink.fg2),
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
