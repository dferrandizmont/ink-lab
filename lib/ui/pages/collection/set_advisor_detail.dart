import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/models.dart';
import '../../../core/set_advisor.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_overflow_menu.dart';
import '../settings/dialogs.dart';
import 'set_advisor_model.dart';
import 'set_advisor_widgets.dart';

/// The page of one set of the Set advisor (phones and narrow windows).
class SetAdvisorSetPage extends StatefulWidget {
  const SetAdvisorSetPage({super.key, required this.set});

  final OhuhuSet set;

  static Future<void> open(BuildContext context, OhuhuSet set) =>
      AppScope.push(context, SetAdvisorSetPage(set: set));

  @override
  State<SetAdvisorSetPage> createState() => _SetAdvisorSetPageState();
}

class _SetAdvisorSetPageState extends State<SetAdvisorSetPage> {
  SetAdvisorModel? _model;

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
      appBar: AppBar(
        // A long set name is scaled down, never cut.
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(setAdvisorName(context.l10n, widget.set)),
        ),
      ),
      body: InkReadableWidth(
        child: ListenableBuilder(
          listenable: model,
          builder: (BuildContext context, Widget? _) {
            if (model.data == null) {
              return model.failed
                  ? EmptyState.error(
                      title: context.l10n.swatchesLoadFailedTitle,
                      message: context.l10n.swatchesLoadFailedBody,
                      scrollable: true,
                    )
                  : const Center(child: CircularProgressIndicator());
            }
            return SetAdvisorDetail(model: model, set: widget.set);
          },
        ),
      ),
    );
  }
}

/// What one set would add: the colours unlike the user's, the look-alikes next
/// to the owned marker, the dried-out ones it replaces, and the button that
/// puts the different ones on the wishlist, pinned at the bottom.
///
/// In the detail pane of a wide page ([pane]) it starts with the set's name.
class SetAdvisorDetail extends StatelessWidget {
  const SetAdvisorDetail({
    super.key,
    required this.model,
    required this.set,
    this.pane = false,
  });

  /// With data.
  final SetAdvisorModel model;
  final OhuhuSet set;
  final bool pane;

  @override
  Widget build(BuildContext context) {
    final SetAdvisorData data = model.data!;
    final SetAdviceEntry? entry = data.entryOf(set);
    final AppLocalizations l10n = context.l10n;
    if (entry == null) {
      return EmptyState(
        icon: InkIcons.check,
        title: l10n.setAdvisorSetOwned,
        scrollable: true,
      );
    }
    final InkColors ink = InkColors.of(context);
    final double side = pane ? InkSpacing.sheet : InkSpacing.gutter;
    final double scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    // Both names of a marker are two lines.
    final int codeLines = data.nameDisplayMode == NameDisplayMode.both ? 2 : 1;
    final double line = (16 * scale).ceilToDouble();
    final List<MarkerColor> dried = data.driedOf(set);
    final String? sameAs = setAdvisorSameAs(l10n, entry);

    Widget text(String value, TextStyle style, {bool header = false}) =>
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: InkSpacing.group),
            child: Semantics(
              header: header,
              child: Text(value, style: style),
            ),
          ),
        );
    Widget heading(String value) => text(
      value,
      AppTypography.section.copyWith(color: ink.fg),
      header: true,
    );
    Widget grid(double extent, double height, List<Widget> cells) => SliverGrid(
      delegate: SliverChildListDelegate(cells),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: extent * scale,
        mainAxisExtent: height,
        crossAxisSpacing: InkSpacing.s4,
        mainAxisSpacing: InkSpacing.s10,
      ),
    );
    Widget rule() => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: InkSpacing.block),
        child: Divider(
          height: InkGeometry.border,
          thickness: InkGeometry.border,
          color: ink.line,
        ),
      ),
    );
    final double swatchHeight = 44 + InkSpacing.s4 + codeLines * line + 2;
    Widget swatch(MarkerColor color, String group) => _SetSwatch(
      key: ValueKey<String>('set-advisor-$group-${color.colorId}'),
      color: color,
      mode: data.nameDisplayMode,
    );

    final List<Widget> slivers = <Widget>[
      if (pane)
        text(
          setAdvisorName(l10n, set),
          AppTypography.sheetTitle.copyWith(color: ink.fg),
          header: true,
        ),
      if (sameAs != null)
        text(sameAs, AppTypography.secondary.copyWith(color: ink.fg2)),
      heading(
        data.ownsNothing
            ? l10n.setAdvisorColoursHeading(entry.freshColors)
            : l10n.setAdvisorFreshHeading(entry.freshColors),
      ),
      grid(pane ? 72 : 56, swatchHeight, <Widget>[
        for (final MarkerColor c in entry.freshMarkers) swatch(c, 'fresh'),
      ]),
      if (entry.similarMarkers.isNotEmpty) ...<Widget>[
        rule(),
        heading(l10n.setAdvisorSimilarHeading(entry.similarMarkers.length)),
        text(
          l10n.setAdvisorSimilarHint,
          AppTypography.secondary.copyWith(color: ink.fg2),
        ),
        grid(
          pane ? 72 : 60,
          40 + InkSpacing.s4 + 2 * codeLines * line + 2,
          <Widget>[
            for (final SimilarMarker pair in entry.similarMarkers)
              _LookAlike(
                key: ValueKey<String>(
                  'set-advisor-similar-${pair.color.colorId}',
                ),
                pair: pair,
                mode: data.nameDisplayMode,
              ),
          ],
        ),
      ],
      if (dried.isNotEmpty) ...<Widget>[
        rule(),
        heading(l10n.setAdvisorDriedHeading(dried.length)),
        grid(pane ? 72 : 56, swatchHeight, <Widget>[
          for (final MarkerColor c in dried) swatch(c, 'dried'),
        ]),
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: CustomScrollView(
            key: ValueKey<String>('set-advisor-detail-${set.id}'),
            primary: !pane,
            slivers: <Widget>[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  side,
                  pane ? InkSpacing.sheet : InkSpacing.block,
                  side,
                  InkSpacing.block,
                ),
                sliver: SliverMainAxisGroup(slivers: slivers),
              ),
            ],
          ),
        ),
        _WishlistDock(model: model, entry: entry, side: side),
      ],
    );
  }
}

/// A code on one line, or two when both names are shown; scaled down rather
/// than cut.
class _Codes extends StatelessWidget {
  const _Codes(this.code, {this.prefix = '', required this.color});

  final String code;
  final String prefix;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final List<String> parts = code.split(' / ');
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int i = 0; i < parts.length; i++)
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              i == 0 ? '$prefix${parts[i]}' : parts[i],
              maxLines: 1,
              style: AppTypography.data.copyWith(color: color),
            ),
          ),
      ],
    );
  }
}

/// A colour of a set with its code; a tap shows its name.
class _SetSwatch extends StatelessWidget {
  const _SetSwatch({super.key, required this.color, required this.mode});

  final MarkerColor color;
  final NameDisplayMode mode;

  @override
  Widget build(BuildContext context) {
    final String code = color.displayCode(mode);
    final String name = color.displayName(mode);
    return Tooltip(
      message: name,
      triggerMode: TooltipTriggerMode.tap,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        label: '$code, $name',
        excludeSemantics: true,
        child: ColoredBox(
          color: Colors.transparent,
          child: Column(
            children: <Widget>[
              SwatchBlock(
                hex: color.hex,
                size: 44,
                radius: InkRadii.cell,
                own: color.hasOwnColor,
              ),
              const SizedBox(height: InkSpacing.s4),
              _Codes(code, color: InkColors.of(context).fg),
            ],
          ),
        ),
      ),
    );
  }
}

/// A colour of a set (left half) next to the owned marker it looks like.
class _LookAlike extends StatelessWidget {
  const _LookAlike({super.key, required this.pair, required this.mode});

  final SimilarMarker pair;
  final NameDisplayMode mode;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final String code = pair.color.displayCode(mode);
    final String owned = pair.owned.displayCode(mode);
    Widget half(MarkerColor color) => Expanded(
      child: ColoredBox(
        color: swatchColor(color.hex),
        child: Stack(
          children: <Widget>[
            if (color.hasOwnColor)
              OwnColorMark(color: swatchContentColor(color.hex)),
          ],
        ),
      ),
    );
    return Tooltip(
      message:
          '${pair.color.displayName(mode)} ≈ ${pair.owned.displayName(mode)}',
      triggerMode: TooltipTriggerMode.tap,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        label: context.l10n.setAdvisorPairSemantics(code, owned),
        excludeSemantics: true,
        child: ColoredBox(
          color: Colors.transparent,
          child: Column(
            children: <Widget>[
              Container(
                height: 40,
                constraints: const BoxConstraints(maxWidth: 56),
                clipBehavior: Clip.antiAlias,
                foregroundDecoration: BoxDecoration(
                  borderRadius: InkRadii.cellRadius,
                  border: Border.all(color: ink.edge),
                ),
                decoration: const BoxDecoration(
                  borderRadius: InkRadii.cellRadius,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    half(pair.color),
                    SizedBox(width: 1, child: ColoredBox(color: ink.surface)),
                    half(pair.owned),
                  ],
                ),
              ),
              const SizedBox(height: InkSpacing.s4),
              _Codes(code, color: ink.fg),
              _Codes(owned, prefix: '≈ ', color: ink.fg2),
            ],
          ),
        ),
      ),
    );
  }
}

/// The note and the wishlist button, in one place and with one height in every
/// state: each slot is as large as the longest of its texts.
class _WishlistDock extends StatelessWidget {
  const _WishlistDock({
    required this.model,
    required this.entry,
    required this.side,
  });

  final SetAdvisorModel model;
  final SetAdviceEntry entry;
  final double side;

  /// From this width the note and the button share a line.
  static const double _rowWidth = 560;

  Future<void> _act(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) {
        showMessage(context, context.l10n.customOperationFailed);
      }
    }
  }

  Future<void> _remove(BuildContext context) => _act(
    context,
    () => model.removeFromWishlist(
      entry.set,
      (int count) => confirmAction(
        context,
        title: context.l10n.setAdvisorRemoveCount(count),
        body: context.l10n.setAdvisorRemoveOverlap,
        confirmLabel: context.l10n.collectionRemoveConfirm,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final (:fresh, :wished, :pending, :added) = model.wishesFor(entry);
    final int state = pending.isNotEmpty
        ? 0
        : fresh.isEmpty
        ? 2
        : 1;
    final bool partial = pending.isNotEmpty && wished.isNotEmpty;
    final int reserveCount = int.parse('8' * fresh.length.toString().length);
    final languages = AppLocalizations.supportedLocales.map(
      lookupAppLocalizations,
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool wide = constraints.maxWidth >= _rowWidth;
        String withOwned(AppLocalizations strings, String note) =>
            wide && entry.ownedCount > 0
            ? <String>[
                if (note.isNotEmpty) note,
                strings.setAdvisorOwnedCount(entry.ownedCount),
              ].join(' · ')
            : note;
        Widget noteText(AppLocalizations strings, String value) => Text(
          withOwned(strings, value),
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: AppTypography.secondary.copyWith(color: ink.fg2),
        );
        final String similar = entry.similarMarkers.isEmpty
            ? ''
            : l10n.setAdvisorSimilarNotAdded;
        final Widget note = IndexedStack(
          index: state,
          alignment: wide ? AlignmentDirectional.centerStart : Alignment.center,
          children: <Widget>[
            noteText(
              l10n,
              partial ? l10n.setAdvisorAlreadyWished(wished.length) : similar,
            ),
            noteText(
              l10n,
              added.isEmpty
                  ? l10n.setAdvisorAlreadyWished(wished.length)
                  : l10n.setAdvisorAdded(added.length),
            ),
            noteText(l10n, l10n.setAdvisorNothingToAdd),
            for (final strings in languages) ...[
              noteText(strings, strings.setAdvisorNothingToAdd),
              if (entry.similarMarkers.isNotEmpty)
                noteText(strings, strings.setAdvisorSimilarNotAdded),
              for (final count in {1, reserveCount}) ...[
                noteText(strings, strings.setAdvisorAlreadyWished(count)),
                noteText(strings, strings.setAdvisorAdded(count)),
              ],
            ],
          ],
        );
        // One size for every button, the largest: the one on screen never
        // moves nor changes when the state does.
        final Widget buttons = IndexedStack(
          index: state,
          sizing: StackFit.expand,
          children: <Widget>[
            InkButton(
              key: const ValueKey<String>('set-advisor-add'),
              icon: InkIcons.bookmark,
              label: l10n.setAdvisorAdd(pending.length),
              maxLines: null,
              expand: true,
              onPressed: model.writing
                  ? null
                  : () => _act(
                      context,
                      () => model.addToWishlist(entry.set, pending),
                    ),
            ),
            InkButton.secondary(
              key: const ValueKey<String>('set-advisor-remove'),
              label: l10n.wishlistRemove,
              maxLines: null,
              expand: true,
              onPressed: model.writing ? null : () => _remove(context),
            ),
            InkButton(
              key: const ValueKey<String>('set-advisor-nothing'),
              label: l10n.wishlistAdd,
              maxLines: null,
              expand: true,
              onPressed: null,
            ),
            for (final strings in languages) ...[
              for (final count in {1, reserveCount})
                InkButton(
                  label: strings.setAdvisorAdd(count),
                  icon: InkIcons.bookmark,
                  maxLines: null,
                  expand: true,
                  onPressed: null,
                ),
              InkButton.secondary(
                label: strings.wishlistRemove,
                maxLines: null,
                expand: true,
                onPressed: null,
              ),
              InkButton(
                label: strings.wishlistAdd,
                maxLines: null,
                expand: true,
                onPressed: null,
              ),
            ],
          ],
        );
        final Widget actions = Row(
          children: [
            Expanded(child: IntrinsicHeight(child: buttons)),
            if (partial) ...<Widget>[
              const SizedBox(width: InkSpacing.s4),
              SizedBox.square(
                dimension: InkGeometry.target,
                child: InkOverflowMenu(
                  items: [
                    InkMenuItem(
                      label: l10n.wishlistRemove,
                      icon: InkIcons.x,
                      enabled: !model.writing,
                      onSelected: () => _remove(context),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: ink.line)),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              side,
              InkSpacing.group,
              side,
              InkSpacing.s12 + MediaQuery.paddingOf(context).bottom,
            ),
            child: wide
                ? Row(
                    children: <Widget>[
                      Expanded(child: note),
                      const SizedBox(width: InkSpacing.block),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth / 2,
                        ),
                        child: IntrinsicWidth(child: actions),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      note,
                      const SizedBox(height: InkSpacing.group),
                      actions,
                    ],
                  ),
          ),
        );
      },
    );
  }
}
