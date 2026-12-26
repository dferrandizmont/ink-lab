import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/models.dart';
import '../../../core/set_advisor.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand_label.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_disclosure.dart';
import '../../widgets/ink_header_page.dart';
import '../../widgets/ink_segmented.dart';
import '../../widgets/section_card.dart';
import 'brand_picker.dart';
import 'set_advisor_detail.dart';
import 'set_advisor_model.dart';
import 'set_advisor_widgets.dart';

/// "Set advisor": the retail sets the user does not own, ranked by how many
/// colours unlike theirs each one adds (see `adviseSets`).
///
/// The list is narrowed by line with a segmented control. A tap opens the set
/// on its own page; from [InkLayout.twoPaneBreakpoint] the chosen set stays
/// next to the list, as in Swatches.
class SetAdvisorPage extends StatefulWidget {
  const SetAdvisorPage({super.key});

  /// Key of the page body.
  static const Key pageKey = Key('set-advisor-page');

  /// Width of the list next to the detail pane.
  static const double listWidth = 440;

  /// Pushes the page on the nearest navigator.
  static Future<void> open(BuildContext context) =>
      AppScope.push(context, const SetAdvisorPage());

  @override
  State<SetAdvisorPage> createState() => _SetAdvisorPageState();
}

class _SetAdvisorPageState extends State<SetAdvisorPage> {
  SetAdvisorModel? _model;

  final GlobalKey _headerKey = GlobalKey();
  final GlobalKey _slotKey = GlobalKey();

  /// `null`: every line.
  MarkerLine? _line;

  /// The set chosen for the detail pane.
  OhuhuSet? _selected;

  bool _noneOpen = false;
  bool _olderOpen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppScope scope = AppScope.of(context);
    if (!identical(scope, _model?.scope)) {
      _model?.dispose();
      _model = SetAdvisorModel(scope);
    }
  }

  @override
  void dispose() {
    _model?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SetAdvisorModel model = _model!;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.setAdvisorTitle)),
      body: ListenableBuilder(
        key: SetAdvisorPage.pageKey,
        listenable: model,
        builder: (BuildContext context, Widget? _) => _body(context, model),
      ),
    );
  }

  Widget _body(BuildContext context, SetAdvisorModel model) {
    final AppLocalizations l10n = context.l10n;
    final SetAdvisorData? data = model.data;
    if (data == null) {
      return model.failed
          ? EmptyState.error(
              title: l10n.swatchesLoadFailedTitle,
              message: l10n.swatchesLoadFailedBody,
              scrollable: true,
            )
          : const Center(child: CircularProgressIndicator());
    }
    if (!data.supported) {
      return EmptyState(
        key: const ValueKey<String>('set-advisor-no-sets'),
        icon: InkIcons.info,
        title: l10n.setAdvisorNoSetsTitle(brandLabel(l10n, data.brand)),
        message: l10n.setAdvisorNoSetsBody,
        actionLabel: l10n.setAdvisorChangeBrand,
        onAction: () => showBrandPicker(context, scope: model.scope),
        scrollable: true,
      );
    }
    if (data.advice.isEmpty) {
      return EmptyState(
        key: const ValueKey<String>('set-advisor-all-owned'),
        icon: InkIcons.check,
        title: l10n.setAdvisorAllOwnedTitle,
        message: l10n.setAdvisorAllOwnedBody,
        scrollable: true,
      );
    }
    final SetAdvisorView view = data.view(_line);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (!InkLayout.isTwoPane(constraints.maxWidth)) {
          return InkReadableWidth(child: _list(context, data, view, null));
        }
        // The pane always shows a set of the list on screen.
        final List<OhuhuSet> shown = <OhuhuSet>[
          for (final SetAdviceEntry e in view.ranked) e.set,
          for (final SetAdviceEntry e in view.olderRanked) e.set,
        ];
        final OhuhuSet? selected = shown.contains(_selected)
            ? _selected
            : shown.firstOrNull;
        final InkColors ink = InkColors.of(context);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: SetAdvisorPage.listWidth,
              child: _list(context, data, view, selected, pane: true),
            ),
            Expanded(
              child: DecoratedBox(
                key: const ValueKey<String>('set-advisor-pane'),
                decoration: BoxDecoration(
                  color: ink.raised,
                  border: BorderDirectional(start: BorderSide(color: ink.line)),
                ),
                child: selected == null
                    ? EmptyState(
                        icon: InkIcons.check,
                        title: l10n.setAdvisorNothingNew,
                        scrollable: true,
                      )
                    : SetAdvisorDetail(
                        key: ValueKey<OhuhuSet>(selected),
                        model: _model!,
                        set: selected,
                        pane: true,
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _header(BuildContext context, SetAdvisorData data) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final TextStyle note = AppTypography.secondary.copyWith(color: ink.fg2);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        InkSpacing.gutter,
        InkSpacing.s8,
        InkSpacing.gutter,
        InkSpacing.s8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (!data.brand.hasRetailSets) ...<Widget>[
            Text(l10n.setAdvisorOhuhuSets, style: note),
            const SizedBox(height: InkSpacing.group),
          ],
          InkSegmented<int>(
            key: const ValueKey<String>('set-advisor-lines'),
            semanticLabel: l10n.setAdvisorLines,
            expand: true,
            stackIfCramped: true,
            segments: <InkSegment<int>>[
              InkSegment<int>(value: -1, label: l10n.setAdvisorAllLines),
              for (final MarkerLine line in MarkerLine.values)
                InkSegment<int>(value: line.index, label: line.label),
            ],
            selected: _line?.index ?? -1,
            onChanged: (int index) {
              jumpToContentTop(_slotKey, _headerKey, headerScrolls: false);
              setState(() {
                _line = index < 0 ? null : MarkerLine.values[index];
              });
            },
          ),
          const SizedBox(height: InkSpacing.s12),
          if (data.ownsNothing)
            Text(
              l10n.setAdvisorNothingOwned,
              key: const ValueKey<String>('set-advisor-nothing-owned'),
              style: note,
            )
          else
            const SetShareLegend(),
        ],
      ),
    );
  }

  Widget _list(
    BuildContext context,
    SetAdvisorData data,
    SetAdvisorView view,
    OhuhuSet? selected, {
    bool pane = false,
  }) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final double numberWidth = setAdvisorNumberWidth(context);
    Widget row(SetAdviceEntry entry) => SetAdviceRow(
      key: ValueKey<String>('set-advisor-row-${entry.set.id}'),
      entry: entry,
      largest: data.largestSet,
      numberWidth: numberWidth,
      ownsNothing: data.ownsNothing,
      selected: entry.set == selected,
      onTap: () {
        if (pane) {
          setState(() => _selected = entry.set);
        } else {
          SetAdvisorSetPage.open(context, entry.set);
        }
      },
    );

    final List<Widget> groups = <Widget>[
      if (view.noNew.isNotEmpty)
        InkDisclosure(
          key: const ValueKey<String>('set-advisor-none'),
          title: l10n.setAdvisorNoneNew(view.noNew.length),
          subtitle: l10n.setAdvisorNoneNewHint,
          expanded: _noneOpen,
          onToggle: () => setState(() => _noneOpen = !_noneOpen),
          child: _divided(<Widget>[
            for (final SetAdviceEntry entry in view.noNew)
              SetNothingNewRow(
                key: ValueKey<String>('set-advisor-none-${entry.set.id}'),
                entry: entry,
              ),
          ]),
        ),
      if (view.olderRanked.isNotEmpty || view.olderNoNew.isNotEmpty)
        InkDisclosure(
          key: const ValueKey<String>('set-advisor-older'),
          title: l10n.setAdvisorOlder,
          subtitle: l10n.setAdvisorOlderHint,
          expanded: _olderOpen,
          onToggle: () => setState(() => _olderOpen = !_olderOpen),
          child: _divided(<Widget>[
            for (final SetAdviceEntry entry in view.olderRanked) row(entry),
            for (final SetAdviceEntry entry in view.olderNoNew)
              SetNothingNewRow(
                key: ValueKey<String>('set-advisor-none-${entry.set.id}'),
                entry: entry,
              ),
          ]),
        ),
    ];

    return InkHeaderPage(
      headerKey: _headerKey,
      slotKey: _slotKey,
      header: _header(context, data),
      slivers: <Widget>[
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            InkSpacing.s4,
            InkSpacing.gutter,
            InkSpacing.pageBottomOf(context),
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (view.ranked.isNotEmpty)
                  InkListCard(
                    children: <Widget>[
                      for (final SetAdviceEntry entry in view.ranked)
                        row(entry),
                    ],
                  )
                else
                  Text(
                    l10n.setAdvisorNothingNew,
                    key: const ValueKey<String>('set-advisor-nothing-new'),
                    style: AppTypography.body.copyWith(color: ink.fg),
                  ),
                if (groups.isNotEmpty) ...<Widget>[
                  const SizedBox(height: InkSpacing.s12),
                  InkListCard(children: groups),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The rows of an open group, each under a hairline.
  Widget _divided(List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      for (final Widget row in rows) ...<Widget>[const Divider(), row],
    ],
  );
}
