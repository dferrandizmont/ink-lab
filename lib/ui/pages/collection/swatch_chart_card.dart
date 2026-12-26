import '../../widgets/brand_label.dart';

import 'package:flutter/material.dart';

import '../settings/dialogs.dart';

import '../../../core/blending_chain.dart' show isColourlessBlender;
import '../../../core/collection_selection.dart';
import '../../../core/compact_chart_layout.dart';
import '../../../core/models.dart';
import '../../../core/swatch_chart_layout.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../share/compact_chart_renderer.dart';
import '../../share/share_actions.dart';
import '../../share/share_sink.dart';
import '../../share/swatch_chart_renderer.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/global_rect.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_disclosure.dart';
import '../../widgets/ink_segmented.dart';
import '../settings/settings_widgets.dart';

/// The two charts the card makes: large boxes on A4 portrait pages, or the
/// whole collection on one landscape sheet.
enum SwatchChartFormat { detailed, sheet }

/// The "Printable swatch chart" card of My collection: the format, what the
/// chart will hold, its options and the button that renders the pages and
/// hands them to the system share sheet.
///
/// Folded (spec §2.6): its summary says how many markers and pages it holds in
/// the chosen format; the options and the button are inside. The rows stay the
/// same in both formats (the ones that do not apply are disabled), so choosing
/// a format moves nothing.
class SwatchChartCard extends StatefulWidget {
  const SwatchChartCard({
    super.key,
    required this.brand,
    required this.catalog,
    required this.ownedCatalog,
    required this.settings,
    required this.nameDisplay,
    this.shareSink,
  });

  /// The brand of the active collection.
  final MarkerBrand brand;

  /// The colours of [brand].
  final List<MarkerColor> catalog;

  /// The colours of every brand the user owns something of.
  final List<MarkerColor> ownedCatalog;

  /// What the user owns.
  final AppSettings settings;

  /// How codes and names are written.
  final NameDisplayMode nameDisplay;

  /// Where the pages go. Production opens the system share sheet; tests inject
  /// a fake.
  final ShareSink? shareSink;

  @override
  State<SwatchChartCard> createState() => _SwatchChartCardState();
}

class _SwatchChartCardState extends State<SwatchChartCard> {
  SwatchChartFormat _format = SwatchChartFormat.detailed;
  CompactPaper _paper = CompactPaper.a4;
  bool _allBrands = true;
  bool _showColour = false;
  bool _open = false;

  /// The pages are being made: the button says so.
  bool _busy = false;

  /// A share is under way, until its sheet closes: one at a time.
  bool _sharing = false;

  /// The button, for the share popover to point at.
  final GlobalKey _button = GlobalKey();

  // The owned markers and the layout of the sheet, kept until what they come
  // from changes: the page rebuilds far more often than that.
  (List<MarkerColor>, AppSettings, MarkerBrand)? _activeKey;
  List<MarkerColor> _active = const <MarkerColor>[];
  (List<MarkerColor>, AppSettings)? _everyKey;
  List<MarkerColor> _every = const <MarkerColor>[];
  (List<MarkerColor>, CompactPaper, NameDisplayMode)? _sheetKey;
  CompactChart? _sheetCache;

  ShareSink get _sink => widget.shareSink ?? const SystemShareSink();

  bool get _isSheet => _format == SwatchChartFormat.sheet;

  List<MarkerColor> _ownedOf(List<MarkerColor> colors, MarkerBrand brand) =>
      ownedColors(
        colors: colors,
        brand: brand,
        ownedSetIds: widget.settings.ownedSetIds,
        ownedMarkerCodes: widget.settings.extraMarkerIds,
      );

  /// The owned markers of the active brand.
  List<MarkerColor> get _activeMarkers {
    final (List<MarkerColor>, AppSettings, MarkerBrand) key = (
      widget.catalog,
      widget.settings,
      widget.brand,
    );
    if (key != _activeKey) {
      _activeKey = key;
      _active = _ownedOf(widget.catalog, widget.brand);
    }
    return _active;
  }

  /// The owned markers of every brand.
  List<MarkerColor> get _everyMarkers {
    final (List<MarkerColor>, AppSettings) key = (
      widget.ownedCatalog,
      widget.settings,
    );
    if (key != _everyKey) {
      _everyKey = key;
      _every = <MarkerColor>[
        for (final MarkerBrand brand in MarkerBrand.values)
          ..._ownedOf(widget.ownedCatalog, brand),
      ];
    }
    return _every;
  }

  /// Whether there is another brand to put on the sheet.
  bool get _hasOtherBrands =>
      _everyMarkers.any((MarkerColor c) => c.brandId != widget.brand.id);

  /// The markers the sheet is made of with the chosen options.
  List<MarkerColor> get _sheetMarkers =>
      _allBrands && _hasOtherBrands ? _everyMarkers : _activeMarkers;

  /// The line under the options: how to print the sheet on [paper], and
  /// with [noBlender], what it leaves out.
  String _sheetHint(
    AppLocalizations l10n,
    CompactPaper paper, {
    required bool noBlender,
  }) {
    final String print = l10n.collectionChartSheetHint(paper.id.toUpperCase());
    return noBlender ? '$print ${l10n.collectionChartNoBlender}' : print;
  }

  /// The layout of the sheet with the chosen options.
  CompactChart get _sheet {
    final List<MarkerColor> markers = _sheetMarkers;
    final (List<MarkerColor>, CompactPaper, NameDisplayMode) key = (
      markers,
      _paper,
      widget.nameDisplay,
    );
    if (key != _sheetKey) {
      _sheetKey = key;
      _sheetCache = layoutCompactChart(
        markers,
        paper: _paper,
        nameDisplay: widget.nameDisplay,
      );
    }
    return _sheetCache!;
  }

  /// The markers the chosen format would print.
  int get _count => _isSheet ? _sheet.markerCount : _activeMarkers.length;

  /// The share of the chosen format, captured now: changing an option while it
  /// renders does not change what is shared.
  Future<void> Function() _job(AppLocalizations l10n, bool Function() wanted) {
    final ShareSink sink = _sink;
    void ready() {
      if (mounted) setState(() => _busy = false);
    }

    Rect? origin() => globalRectOf(_button.currentContext);

    if (_isSheet) {
      final CompactChartSpec spec = compactChartSpec(
        l10n,
        _sheet,
        showCatalogueColour: _showColour,
      );
      return () => shareCompactChart(
        sink,
        spec,
        wanted: wanted,
        onReady: ready,
        origin: origin,
      );
    }
    final SwatchChartSpec spec = SwatchChartSpec(
      brand: brandLabel(l10n, widget.brand),
      title: l10n.chartImageTitle,
      pageLabel: (int page, int count) => l10n.chartImagePage(page, count),
      showCatalogueColour: _showColour,
      markers: <ChartMarker>[
        for (final MarkerColor marker in chartMarkers(_activeMarkers))
          ChartMarker(
            code: marker.displayCode(widget.nameDisplay),
            name: marker.displayName(widget.nameDisplay),
            hex: marker.hex,
          ),
      ],
    );
    return () => shareSwatchChart(
      sink,
      spec,
      wanted: wanted,
      onReady: ready,
      origin: origin,
    );
  }

  Future<void> _share() async {
    if (_sharing || _count == 0) return;
    final NoticeTarget target = NoticeTarget(context);
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final Future<void> Function() job = _job(l10n, () => target.isCurrent);
    _sharing = true;
    setState(() => _busy = true);
    try {
      await job();
    } catch (_) {
      if (!target.isCurrent) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const ValueKey<String>('collection-chart-failed'),
            content: Text(l10n.shareFailed),
          ),
        );
    } finally {
      _sharing = false;
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  String _summaryOf(AppLocalizations l10n, int markers, int pages) =>
      markers == 0
      ? l10n.collectionChartEmpty
      : '${l10n.collectionMarkers(markers)} · '
            '${l10n.collectionChartPages(pages)}';

  /// A row that only the sheet uses: greyed out in the other format.
  Widget _sheetOnly(Widget row) =>
      Opacity(opacity: _isSheet ? 1 : InkOpacity.disabled, child: row);

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final TextStyle secondary = AppTypography.secondary.copyWith(
      color: InkColors.of(context).fg2,
    );
    final int active = _activeMarkers.length;
    final bool otherBrands = _hasOtherBrands;
    final bool ownsBlender = _everyMarkers.any(isColourlessBlender);
    final bool noBlender = _sheetMarkers.any(isColourlessBlender);
    // With other brands around, the detailed chart says whose markers it
    // prints: a bare count would read as the whole collection.
    final String counted = _summaryOf(
      l10n,
      active,
      const SwatchChartLayout().pageCount(active),
    );
    final String detailed = otherBrands && active > 0
        ? '${brandLabel(l10n, widget.brand)} · $counted'
        : counted;
    final String summary = _isSheet
        ? _summaryOf(l10n, _sheet.markerCount, _sheet.pages.length)
        : detailed;
    // The longest the sheet's summary gets, so the header keeps its height
    // whatever the format, without laying the sheet out before it is asked.
    final String widest = _summaryOf(
      l10n,
      otherBrands ? _everyMarkers.length : active,
      9,
    );
    return InkDisclosure(
      key: const ValueKey<String>('collection-chart'),
      title: l10n.collectionChartTitle,
      subtitleWidget: _Reserved(
        // The sheet leaves the blender out, so it may be empty when the
        // detailed chart is not.
        texts: <String>[summary, detailed, widest, l10n.collectionChartEmpty],
        style: secondary,
      ),
      semanticLabel: '${l10n.collectionChartTitle}, $summary',
      expanded: _open,
      onToggle: () => setState(() => _open = !_open),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SettingsControlRow(
            label: l10n.collectionChartFormat,
            stacked: true,
            control: InkSegmented<SwatchChartFormat>(
              key: const ValueKey<String>('collection-chart-format'),
              semanticLabel: l10n.collectionChartFormat,
              expand: true,
              stackIfCramped: true,
              stackAlsoFor: <List<String>>[
                for (final Locale locale in AppLocalizations.supportedLocales)
                  <String>[
                    lookupAppLocalizations(locale).collectionChartDetailed,
                    lookupAppLocalizations(locale).collectionChartOneSheet,
                  ],
              ],
              segments: <InkSegment<SwatchChartFormat>>[
                InkSegment<SwatchChartFormat>(
                  value: SwatchChartFormat.detailed,
                  label: l10n.collectionChartDetailed,
                ),
                InkSegment<SwatchChartFormat>(
                  value: SwatchChartFormat.sheet,
                  label: l10n.collectionChartOneSheet,
                ),
              ],
              selected: _format,
              onChanged: (SwatchChartFormat format) =>
                  setState(() => _format = format),
            ),
          ),
          const Divider(),
          _sheetOnly(
            SettingsControlRow(
              label: l10n.collectionChartPaper,
              control: InkSegmented<CompactPaper>(
                key: const ValueKey<String>('collection-chart-paper'),
                semanticLabel: l10n.collectionChartPaper,
                segments: const <InkSegment<CompactPaper>>[
                  InkSegment<CompactPaper>(value: CompactPaper.a4, label: 'A4'),
                  InkSegment<CompactPaper>(value: CompactPaper.a3, label: 'A3'),
                ],
                // The detailed chart is always A4.
                selected: _isSheet ? _paper : CompactPaper.a4,
                onChanged: _isSheet
                    ? (CompactPaper paper) => setState(() => _paper = paper)
                    : null,
              ),
            ),
          ),
          if (otherBrands) ...<Widget>[
            const Divider(),
            _sheetOnly(
              SettingsSwitchRow(
                key: const ValueKey<String>('collection-chart-brands'),
                label: l10n.collectionChartAllBrands,
                singleLine: true,
                value: _isSheet && _allBrands,
                onChanged: _isSheet
                    ? (bool on) => setState(() => _allBrands = on)
                    : null,
              ),
            ),
          ],
          const Divider(),
          SettingsSwitchRow(
            key: const ValueKey<String>('collection-chart-colour'),
            label: l10n.collectionChartShowColour,
            subtitle: l10n.collectionChartShowColourHint,
            value: _showColour,
            onChanged: (bool on) => setState(() => _showColour = on),
          ),
          const Divider(),
          Padding(
            padding: InkSpacing.card,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // How to print it, in the room of the longest it can say.
                _Reserved(
                  key: const ValueKey<String>('collection-chart-hint'),
                  texts: <String>[
                    _isSheet
                        ? _sheetHint(l10n, _paper, noBlender: noBlender)
                        : l10n.collectionChartDetailedHint,
                    l10n.collectionChartDetailedHint,
                    for (final CompactPaper paper in CompactPaper.values)
                      _sheetHint(l10n, paper, noBlender: ownsBlender),
                  ],
                  style: secondary,
                ),
                const SizedBox(height: InkSpacing.group),
                KeyedSubtree(
                  key: _button,
                  child: InkButton.secondary(
                    key: const ValueKey<String>('collection-chart-share'),
                    label: _busy
                        ? l10n.collectionChartPreparing
                        : l10n.collectionChartCreate,
                    icon: InkIcons.share,
                    expand: true,
                    loading: _busy,
                    onPressed: _count == 0 ? null : _share,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows the first of [texts] in the room the tallest of them needs, so a
/// change of option never moves what is below.
class _Reserved extends StatelessWidget {
  const _Reserved({super.key, required this.texts, required this.style});

  final List<String> texts;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => IndexedStack(
    index: 0,
    children: <Widget>[
      for (final String text in texts) Text(text, style: style),
    ],
  );
}
