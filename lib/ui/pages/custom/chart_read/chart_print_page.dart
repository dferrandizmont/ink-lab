import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../app_scope.dart';
import '../../../../core/chart_reading/chart_entries.dart';
import '../../../../core/chart_reading/chart_manifest.dart';
import '../../../../core/chart_reading/readable_chart_layout.dart';
import '../../../../core/model/custom_marker.dart';
import '../../../../data/chart_print_repository.dart';
import '../../../../l10n/l10n.dart';
import '../../../share/readable_chart_renderer.dart';
import '../../../share/share_sink.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/ink_adaptive.dart';
import '../../../widgets/ink_button.dart';
import '../../../widgets/ink_segmented.dart';
import '../../../widgets/section_card.dart';
import '../../settings/dialogs.dart';
import '../custom_widgets.dart';
import 'chart_read_page.dart';
import 'chart_widgets.dart';

/// Step 1 of "Print and read a chart" (spec §4.7): which markers the chart
/// holds, what it will look like, the three steps, and the buttons that share
/// it or go and read a page.
///
/// Sharing creates the print manifest: the codes and pages are frozen, so
/// saving page 1 never moves page 2.
class ChartPrintPage extends StatefulWidget {
  const ChartPrintPage({
    super.key,
    required this.setId,
    this.shareSink,
    this.clock,
  });

  final String setId;

  /// Where the pages go. Production opens the system share sheet; tests inject
  /// a fake.
  final ShareSink? shareSink;

  /// The time a manifest is made at (tests).
  final DateTime Function()? clock;

  /// Key of the page body.
  static const Key pageKey = Key('chart-print-page');

  static Future<void> open(
    BuildContext context,
    String setId, {
    ShareSink? shareSink,
  }) => AppScope.push(
    context,
    ChartPrintPage(setId: setId, shareSink: shareSink),
  );

  @override
  State<ChartPrintPage> createState() => _ChartPrintPageState();
}

class _ChartPrintPageState extends State<ChartPrintPage> {
  ChartPrintMode? _mode;
  bool _busy = false;
  bool _closing = false;

  ShareSink get _sink => widget.shareSink ?? const SystemShareSink();

  @override
  Widget build(BuildContext context) {
    return CustomCatalogBuilder(
      builder: (BuildContext context, CustomCatalog catalog) {
        final CustomMarkerSet? set = catalog.setById(widget.setId);
        if (set == null) {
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
    final List<ReadableChartEntry> all = readableChartEntries(
      catalog,
      set,
      ChartPrintMode.all,
    );
    final List<ReadableChartEntry> without = readableChartEntries(
      catalog,
      set,
      ChartPrintMode.withoutColour,
    );
    // "Without colour" when some have one (spec §4.7); otherwise everything.
    final ChartPrintMode mode =
        _mode ??
        (without.isNotEmpty && without.length < all.length
            ? ChartPrintMode.withoutColour
            : ChartPrintMode.all);
    final List<ReadableChartEntry> entries = mode == ChartPrintMode.all
        ? all
        : without;
    final int pages = ReadableChart.paginate(entries).length;
    final ReadableChartSpec? preview = entries.isEmpty
        ? null
        : _spec(l10n, set, entries, previewManifest(set.id, mode, entries));
    final String widestAll = _widest(
      (AppLocalizations t) => t.chartReadAll(8888),
    );
    final String widestWithout = _widest(
      (AppLocalizations t) => t.chartReadWithout(8888),
    );
    final bool wide = InkLayout.isSplit(MediaQuery.sizeOf(context));
    final Widget summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          entries.isEmpty
              ? (mode == ChartPrintMode.withoutColour
                    ? l10n.customSetAllColoured
                    : l10n.collectionChartEmpty)
              : '${l10n.collectionMarkers(entries.length)} · '
                    '${l10n.collectionChartPages(pages)}',
          key: const ValueKey<String>('chart-print-summary'),
          style: AppTypography.section.copyWith(color: ink.fg),
        ),
        const SizedBox(height: InkSpacing.group),
        Text(
          set.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.secondary.copyWith(color: ink.fg2),
        ),
      ],
    );
    final Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InkSegmented<ChartPrintMode>(
          key: const ValueKey<String>('chart-print-mode'),
          expand: true,
          selected: mode,
          onChanged: (ChartPrintMode value) => setState(() => _mode = value),
          segments: <InkSegment<ChartPrintMode>>[
            InkSegment<ChartPrintMode>(
              value: ChartPrintMode.withoutColour,
              label: l10n.chartReadWithout(without.length),
              reserve: widestWithout,
            ),
            InkSegment<ChartPrintMode>(
              value: ChartPrintMode.all,
              label: l10n.chartReadAll(all.length),
              reserve: widestAll,
            ),
          ],
        ),
        const SizedBox(height: InkSpacing.block),
        SectionCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              if (preview != null)
                ChartPagePreview(
                  key: const ValueKey<String>('chart-print-preview'),
                  spec: preview,
                )
              else
                SizedBox(width: chartPreviewWidth, height: chartPreviewHeight),
              const SizedBox(width: InkSpacing.block),
              Expanded(child: summary),
            ],
          ),
        ),
        const SizedBox(height: InkSpacing.block),
        ChartStepLine(number: 1, text: l10n.chartReadStepPrint),
        const SizedBox(height: InkSpacing.s12),
        ChartStepLine(number: 2, text: l10n.chartReadStepPaint),
        const SizedBox(height: InkSpacing.s12),
        ChartStepLine(number: 3, text: l10n.chartReadStepPhoto),
      ],
    );
    final Widget actions = CustomButtonPair(
      firstLabels: allLanguages((AppLocalizations t) => t.chartReadShare),
      secondLabels: allLanguages((AppLocalizations t) => t.chartReadPage),
      first: InkButton(
        key: const ValueKey<String>('chart-print-share'),
        label: l10n.chartReadShare,
        expand: true,
        loading: _busy,
        onPressed: entries.isEmpty ? null : () => _share(set, entries, mode),
      ),
      second: InkButton.secondary(
        key: const ValueKey<String>('chart-print-read'),
        label: l10n.chartReadPage,
        expand: true,
        onPressed: _busy ? null : () => ChartReadPage.open(context, set.id),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: CustomBarTitle(l10n.chartReadTitle(set.name))),
      body: InkReadableWidth(
        child: Column(
          key: ChartPrintPage.pageKey,
          children: <Widget>[
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  InkSpacing.gutter,
                  InkSpacing.group,
                  InkSpacing.gutter,
                  InkSpacing.block,
                ),
                child: wide ? Center(child: content) : content,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                InkSpacing.gutter,
                InkSpacing.s8,
                InkSpacing.gutter,
                math.max(InkSpacing.s16, InkSpacing.pageBottomOf(context)),
              ),
              child: actions,
            ),
          ],
        ),
      ),
    );
  }

  ReadableChartSpec _spec(
    AppLocalizations l10n,
    CustomMarkerSet set,
    List<ReadableChartEntry> entries,
    ChartManifest manifest,
  ) => ReadableChartSpec(
    setName: set.name,
    title: l10n.chartImageTitle,
    pageLabel: (int page, int count) => l10n.chartImagePage(page, count),
    entries: entries,
    manifest: manifest,
  );

  Future<void> _share(
    CustomMarkerSet set,
    List<ReadableChartEntry> entries,
    ChartPrintMode mode,
  ) async {
    if (_busy) return;
    final NoticeTarget target = NoticeTarget(context);
    final AppLocalizations l10n = context.l10n;
    final AppScope scope = AppScope.of(context);
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    setState(() => _busy = true);
    try {
      // The chart is frozen now: codes, order and pages. Only then does it
      // leave the phone.
      final ChartPrintRepository? repository = scope.chartPrints;
      final ChartManifest manifest = ChartManifest.print(
        id: repository?.newId() ?? newChartManifestId(math.Random.secure(), []),
        setId: set.id,
        createdAtEpochMs:
            (widget.clock?.call() ?? DateTime.now()).millisecondsSinceEpoch,
        mode: mode,
        entries: entries,
      );
      await repository?.add(
        manifest,
        liveSetIds: <String>{
          for (final CustomMarkerSet s in scope.customRepository.snapshot.sets)
            s.id,
        },
      );
      await shareReadableChart(
        _sink,
        _spec(l10n, set, entries, manifest),
        wanted: () => target.isCurrent,
      );
    } catch (_) {
      if (!target.isCurrent) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const ValueKey<String>('chart-print-failed'),
            content: Text(l10n.shareFailed),
          ),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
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
