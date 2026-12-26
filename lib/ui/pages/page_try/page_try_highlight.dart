import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand_label.dart';
import '../../widgets/choice_semantics.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/page_header.dart';
import 'page_try_metrics.dart';
import 'page_try_session.dart';

// "Highlight a marker": the zones of one marker of the page stay as they are
// and the rest fades. The list to choose it, the row that opens the list from
// "How it looks" and the bar over the page while it is on.

/// The markers of the page, the one with most zones first; equal counts keep
/// the order of the session (the larger painted area first).
List<PageTryUsedMarker> pageTryMarkersByZones(List<PageTryUsedMarker> used) {
  final List<int> order = <int>[for (var i = 0; i < used.length; i++) i]
    ..sort((int a, int b) {
      final int byZones = used[b].zoneCount.compareTo(used[a].zoneCount);
      return byZones != 0 ? byZones : a.compareTo(b);
    });
  return <PageTryUsedMarker>[for (final int i in order) used[i]];
}

/// [PageTrySession.usedMarkers] counts every zone and reads the catalogues:
/// it is read when the session changes, never while building.
class PageTryUsedMarkers extends StatefulWidget {
  const PageTryUsedMarkers({
    super.key,
    required this.session,
    required this.builder,
  });

  final PageTrySession session;
  final Widget Function(BuildContext context, List<PageTryUsedMarker> used)
  builder;

  @override
  State<PageTryUsedMarkers> createState() => _PageTryUsedMarkersState();
}

class _PageTryUsedMarkersState extends State<PageTryUsedMarkers> {
  late List<PageTryUsedMarker> _used = _read();

  List<PageTryUsedMarker> _read() =>
      pageTryMarkersByZones(widget.session.usedMarkers);

  void _changed() {
    final List<PageTryUsedMarker> next = _read();
    if (!listEquals(next, _used)) setState(() => _used = next);
  }

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
  }

  @override
  void didUpdateWidget(PageTryUsedMarkers oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session) return;
    oldWidget.session.removeListener(_changed);
    widget.session.addListener(_changed);
    _used = _read();
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _used);
}

String _brandId(PageTryUsedMarker used) =>
    used.marker?.brandId ??
    used.markerId.substring(0, math.max(0, used.markerId.indexOf(':')));

/// Whether the markers of the page are of more than one brand, which is when
/// each one says its brand.
bool _mixed(List<PageTryUsedMarker> used) =>
    used.map(_brandId).toSet().length > 1;

/// What one marker of the page is called, as the settings ask. A marker the
/// catalogue no longer has keeps the code of its ID.
({String code, String name, String? brand}) _words(
  AppLocalizations t,
  PageTryUsedMarker used,
  NameDisplayMode names, {
  required bool mixed,
}) {
  final MarkerColor? marker = used.marker;
  return (
    code:
        marker?.displayCode(names) ??
        used.markerId.substring(used.markerId.indexOf(':') + 1),
    name: marker?.displayName(names) ?? t.pageTryZoneMarkerUnknown,
    brand: mixed && marker != null
        ? brandShortLabel(t, MarkerBrand.fromId(marker.brandId))
        : null,
  );
}

PageTryUsedMarker? _find(List<PageTryUsedMarker> used, String? id) =>
    used.where((PageTryUsedMarker m) => m.markerId == id).firstOrNull;

/// The list of the markers of the page: none, then each one with its zones.
/// Touching a row highlights it (or nothing) and closes the list.
Future<void> showPageTryHighlightSheet(
  BuildContext context,
  PageTrySession session,
) => showInkSheet<void>(
  context: context,
  builder: (BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (BuildContext context, _) => PageTryUsedMarkers(
      session: session,
      builder: (BuildContext context, List<PageTryUsedMarker> used) =>
          _HighlightList(session: session, used: used),
    ),
  ),
);

const double _rowSwatch = 36;

/// The least room the name needs beside the code and the zones; with less it
/// goes under the code.
const double _minNameWidth = 108;

class _HighlightList extends StatelessWidget {
  const _HighlightList({required this.session, required this.used});

  final PageTrySession session;
  final List<PageTryUsedMarker> used;

  void _choose(BuildContext context, String? id) {
    unawaited(session.setHighlight(id));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final NameDisplayMode names = AppScope.of(context).settings.nameDisplayMode;
    final bool mixed = _mixed(used);
    final String? current = session.highlightedMarkerId;
    var codeWidth = 0.0;
    var zonesWidth = 0.0;
    for (final PageTryUsedMarker m in used) {
      codeWidth = math.max(
        codeWidth,
        pageTryTextWidth(
          context,
          _words(t, m, names, mixed: mixed).code,
          AppTypography.code,
        ),
      );
      zonesWidth = math.max(
        zonesWidth,
        pageTryTextWidth(
          context,
          t.pageTryZones(m.zoneCount),
          AppTypography.data,
        ),
      );
    }
    codeWidth = codeWidth.ceilToDouble() + 1;
    return Column(
      key: const ValueKey<String>('page-try-highlight-list'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsetsDirectional.only(
            end: InkSpacing.sheetCloseClearance + InkSpacing.s8,
          ),
          child: InkSectionHeading(t.pageTryHighlightTitle),
        ),
        const SizedBox(height: InkSpacing.group),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.7,
            ),
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints box) {
                final double fixed =
                    2 * InkSpacing.s8 +
                    _rowSwatch +
                    InkSpacing.s12 +
                    codeWidth +
                    InkSpacing.s10 +
                    InkSpacing.s8 +
                    zonesWidth +
                    InkSpacing.s8 +
                    InkGeometry.checkSlot;
                final bool aligned =
                    box.maxWidth - fixed >=
                    _minNameWidth * pageTryTextScale(context);
                return ListView.builder(
                  key: const ValueKey<String>('page-try-highlight-rows'),
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: used.length + 1,
                  itemBuilder: (BuildContext context, int index) {
                    if (index == 0) {
                      return _NoneRow(
                        key: const ValueKey<String>('page-try-highlight-none'),
                        selected: current == null,
                        onTap: () => _choose(context, null),
                      );
                    }
                    final PageTryUsedMarker m = used[index - 1];
                    return _MarkerRow(
                      key: ValueKey<String>('page-try-highlight-${m.markerId}'),
                      used: m,
                      words: _words(t, m, names, mixed: mixed),
                      codeWidth: aligned ? codeWidth : null,
                      selected: current == m.markerId,
                      onTap: () => _choose(context, m.markerId),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// The frame of a row of the list: the chosen one is filled and ticked; the
/// room of the tick is always there, so choosing moves nothing.
class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.children,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return ChoiceSemantics(
      label: label,
      selected: selected,
      onTap: onTap,
      child: Material(
        color: selected ? ink.pale : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: ink.line)),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: InkSpacing.s8,
                  vertical: InkSpacing.s8,
                ),
                child: Row(
                  children: <Widget>[
                    ...children,
                    const SizedBox(width: InkSpacing.s8),
                    SizedBox(
                      width: InkGeometry.checkSlot,
                      child: selected
                          ? Align(
                              alignment: AlignmentDirectional.centerEnd,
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
        ),
      ),
    );
  }
}

class _NoneRow extends StatelessWidget {
  const _NoneRow({super.key, required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final String label = context.l10n.pageTryHighlightNone;
    return _ChoiceRow(
      label: label,
      selected: selected,
      onTap: onTap,
      children: <Widget>[
        Container(
          width: _rowSwatch,
          height: _rowSwatch,
          decoration: BoxDecoration(
            border: Border.all(color: ink.strong),
            borderRadius: BorderRadius.circular(InkRadii.xs),
          ),
        ),
        const SizedBox(width: InkSpacing.s12),
        Expanded(
          child: Text(
            label,
            style: AppTypography.body.copyWith(
              color: selected ? ink.action : ink.fg,
            ),
          ),
        ),
      ],
    );
  }
}

class _MarkerRow extends StatelessWidget {
  const _MarkerRow({
    super.key,
    required this.used,
    required this.words,
    required this.codeWidth,
    required this.selected,
    required this.onTap,
  });

  final PageTryUsedMarker used;
  final ({String code, String name, String? brand}) words;

  /// The column of codes, or `null` to put the name under the code.
  final double? codeWidth;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations t = context.l10n;
    final InkColors ink = InkColors.of(context);
    final String zones = t.pageTryZones(used.zoneCount);
    final Widget code = Text(
      words.code,
      style: AppTypography.code.copyWith(color: selected ? ink.action : ink.fg),
    );
    final Widget name = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          words.name,
          style: AppTypography.secondary.copyWith(color: ink.fg2),
        ),
        if (words.brand case final String brand)
          Text(brand, style: AppTypography.data.copyWith(color: ink.fg2)),
      ],
    );
    final Widget count = Text(
      zones,
      style: AppTypography.data.copyWith(color: ink.fg2),
    );
    final double? width = codeWidth;
    return _ChoiceRow(
      label: <String>[words.code, words.name, ?words.brand, zones].join(', '),
      selected: selected,
      onTap: onTap,
      children: <Widget>[
        SwatchBlock(
          hex: used.marker?.hex ?? ink.unknownSwatchHex,
          size: _rowSwatch,
          radius: InkRadii.xs,
          own: used.marker?.hasOwnColor ?? false,
        ),
        const SizedBox(width: InkSpacing.s12),
        if (width != null) ...<Widget>[
          SizedBox(width: width, child: code),
          const SizedBox(width: InkSpacing.s10),
          Expanded(child: name),
          const SizedBox(width: InkSpacing.s8),
          count,
        ] else
          // Narrow: the zones share the line of the code, so the name has
          // the whole width under them.
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: InkSpacing.s8,
                  children: <Widget>[code, count],
                ),
                name,
              ],
            ),
          ),
      ],
    );
  }
}

/// The first row of "How it looks": which marker is highlighted, and the way
/// to the list. With nothing painted it says why it cannot.
class PageTryHighlightRow extends StatelessWidget {
  const PageTryHighlightRow({
    super.key,
    required this.session,
    required this.onOpen,
  });

  final PageTrySession session;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => PageTryUsedMarkers(
    session: session,
    builder: (BuildContext context, List<PageTryUsedMarker> used) {
      final AppLocalizations t = context.l10n;
      final InkColors ink = InkColors.of(context);
      final NameDisplayMode names = AppScope.of(context)
          .settings
          .nameDisplayMode;
      final bool enabled = used.isNotEmpty;
      final PageTryUsedMarker? current = _find(
        used,
        session.highlightedMarkerId,
      );
      final String value = current == null
          ? t.pageTryHighlightNone
          : _words(t, current, names, mixed: false).code;
      return Semantics(
        container: true,
        button: true,
        enabled: enabled,
        label: enabled
            ? '${t.pageTryHighlightTitle}, $value'
            : '${t.pageTryHighlightTitle}. ${t.pageTryHighlightUnpainted}',
        onTap: enabled ? onOpen : null,
        excludeSemantics: true,
        child: InkWell(
          onTap: enabled ? onOpen : null,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: ink.line)),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            t.pageTryHighlightTitle,
                            style: AppTypography.body.copyWith(
                              color: enabled ? ink.fg : ink.fg2,
                            ),
                          ),
                          if (!enabled)
                            Text(
                              t.pageTryHighlightUnpainted,
                              style: AppTypography.secondary.copyWith(
                                color: ink.fg2,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (enabled) ...<Widget>[
                      const SizedBox(width: InkSpacing.s8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(
                          value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.secondary.copyWith(
                            color: ink.fg2,
                          ),
                        ),
                      ),
                      const SizedBox(width: InkSpacing.s4),
                      InkIcon(
                        InkIcons.chevronRight,
                        size: InkGeometry.mediumIcon,
                        color: ink.fg2,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

const double _barSwatch = 40;

/// The least height of what can be touched in the bar.
const double _barTarget = 48;

/// What is over the page while a marker is highlighted: the marker and its
/// number of zones, which opens the list, and the way to turn it off.
class PageTryHighlightBar extends StatelessWidget {
  const PageTryHighlightBar({super.key, required this.session});

  final PageTrySession session;

  @override
  Widget build(BuildContext context) => PageTryUsedMarkers(
    session: session,
    builder: (BuildContext context, List<PageTryUsedMarker> used) {
      final PageTryUsedMarker? current = _find(
        used,
        session.highlightedMarkerId,
      );
      if (current == null) return const SizedBox.shrink();
      final AppLocalizations t = context.l10n;
      final InkColors ink = InkColors.of(context);
      final NameDisplayMode names = AppScope.of(context)
          .settings
          .nameDisplayMode;
      final words = _words(t, current, names, mixed: _mixed(used));
      final String zones = t.pageTryZones(current.zoneCount);
      void open() => unawaited(showPageTryHighlightSheet(context, session));
      void remove() => unawaited(session.setHighlight(null));

      final Widget marker = Semantics(
        key: const ValueKey<String>('page-try-highlight-change'),
        container: true,
        button: true,
        // Read out when it is turned on and when its count changes.
        liveRegion: true,
        label: t.pageTryHighlightSemantics(
          <String>[words.code, words.name, ?words.brand].join(', '),
          zones,
        ),
        hint: t.pageTryHighlightChange,
        onTap: open,
        excludeSemantics: true,
        child: InkWell(
          onTap: open,
          borderRadius: InkRadii.controlRadius,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: _barTarget),
            child: Row(
              children: <Widget>[
                SwatchBlock(
                  key: const ValueKey<String>('page-try-highlight-swatch'),
                  hex: current.marker?.hex ?? ink.unknownSwatchHex,
                  size: _barSwatch,
                  radius: InkRadii.control,
                  own: current.marker?.hasOwnColor ?? false,
                ),
                const SizedBox(width: InkSpacing.s12),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              words.code,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.code.copyWith(color: ink.fg),
                            ),
                          ),
                          const SizedBox(width: InkSpacing.s8),
                          Text(
                            zones,
                            maxLines: 1,
                            style: AppTypography.data.copyWith(color: ink.fg2),
                          ),
                          const SizedBox(width: InkSpacing.s4),
                          InkIcon(
                            InkIcons.chevronDown,
                            size: 16,
                            color: ink.fg2,
                          ),
                        ],
                      ),
                      // The strip has room for two lines here; the whole
                      // name is in the list.
                      Text.rich(
                        TextSpan(
                          children: <InlineSpan>[
                            if (words.brand case final String brand)
                              TextSpan(
                                text: '$brand  ',
                                style: AppTypography.data,
                              ),
                            TextSpan(text: words.name),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.secondary.copyWith(color: ink.fg2),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      return LayoutBuilder(
        key: const ValueKey<String>('page-try-highlight-bar'),
        builder: (BuildContext context, BoxConstraints box) {
          // The button keeps its word while the code and the count still fit
          // beside it; otherwise it is the cross alone.
          final double marked =
              _barSwatch +
              InkSpacing.s12 +
              pageTryTextWidth(context, words.code, AppTypography.code) +
              InkSpacing.s8 +
              pageTryTextWidth(context, zones, AppTypography.data) +
              InkSpacing.s4 +
              16;
          // Padding, icon, gap and border of the button.
          final double button =
              pageTryTextWidth(
                context,
                t.pageTryHighlightRemove,
                AppTypography.button,
              ) +
              2 * InkSpacing.gutter +
              16 +
              InkSpacing.s8 +
              2;
          final bool labelled = marked + InkSpacing.s8 + button <= box.maxWidth;
          return Row(
            children: <Widget>[
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: marker,
                ),
              ),
              const SizedBox(width: InkSpacing.s8),
              if (labelled)
                Semantics(
                  container: true,
                  button: true,
                  label: t.pageTryHighlightOff,
                  onTap: remove,
                  excludeSemantics: true,
                  child: InkButton.secondary(
                    key: const ValueKey<String>('page-try-highlight-remove'),
                    label: t.pageTryHighlightRemove,
                    icon: InkIcons.x,
                    onPressed: remove,
                  ),
                )
              else
                InkIconButton(
                  key: const ValueKey<String>('page-try-highlight-remove'),
                  icon: InkIcons.x,
                  tooltip: t.pageTryHighlightOff,
                  outlined: true,
                  scale: _barTarget / InkGeometry.target,
                  onPressed: remove,
                ),
            ],
          );
        },
      );
    },
  );
}
