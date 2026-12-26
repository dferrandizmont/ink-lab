import 'package:flutter/material.dart';

import '../../../core/models.dart';
import '../../../core/set_advisor.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';

/// The name of a set where sets of every line meet: "Oahu 320".
String setAdvisorName(AppLocalizations l10n, OhuhuSet set) =>
    l10n.packFullLabel(set.line.label, l10n.packSetLabel(set));

/// "Same markers as ...", or `null` when no other set holds the same ones.
String? setAdvisorSameAs(AppLocalizations l10n, SetAdviceEntry entry) =>
    entry.identicalSets.isEmpty
    ? null
    : l10n.setAdvisorSameAs(
        <String>[
          for (final OhuhuSet set in entry.identicalSets)
            setAdvisorName(l10n, set),
        ].join(', '),
      );

/// The three parts of a set, told apart by their fill, never by colour alone.
enum SetShare { different, similar, owned }

void _paintShare(Canvas canvas, Rect rect, SetShare share, InkColors ink) {
  switch (share) {
    case SetShare.different:
      canvas.drawRect(rect, Paint()..color = ink.action);
    case SetShare.similar:
      canvas
        ..save()
        ..clipRect(rect);
      final Paint hatch = Paint()
        ..color = ink.fg2
        ..strokeWidth = 1.5;
      for (double x = rect.left - rect.height; x < rect.right; x += 4) {
        canvas.drawLine(
          Offset(x, rect.bottom),
          Offset(x + rect.height, rect.top),
          hatch,
        );
      }
      canvas.restore();
    case SetShare.owned:
      canvas.drawRect(
        rect.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = ink.strong,
      );
  }
}

/// The proportion bar of a set: different (solid), look-alikes (hatched) and
/// owned (outline). Its width compares sizes: the whole width is a set of
/// [largest] colours. Decorative for screen readers: the row says the counts.
class SetShareBar extends StatelessWidget {
  const SetShareBar({super.key, required this.entry, required this.largest});

  final SetAdviceEntry entry;
  final int largest;

  static const double height = 11;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(double.infinity, height),
      painter: _SetSharePainter(
        different: entry.freshColors,
        similar: entry.similarMarkers.length,
        owned: entry.ownedCount,
        largest: largest,
        ink: InkColors.of(context),
      ),
    );
  }
}

class _SetSharePainter extends CustomPainter {
  _SetSharePainter({
    required this.different,
    required this.similar,
    required this.owned,
    required this.largest,
    required this.ink,
  });

  final int different, similar, owned, largest;
  final InkColors ink;

  static const double _gap = 2;

  @override
  void paint(Canvas canvas, Size size) {
    if (largest <= 0) return;
    double x = 0;
    for (final (int count, SetShare share) in <(int, SetShare)>[
      (different, SetShare.different),
      (similar, SetShare.similar),
      (owned, SetShare.owned),
    ]) {
      if (count == 0) continue;
      final double width = size.width * count / largest;
      // The gap comes out of the part, so the bar never grows past its size.
      final double drawn = width > _gap + 1 ? width - _gap : width;
      _paintShare(canvas, Rect.fromLTWH(x, 0, drawn, size.height), share, ink);
      x += width;
    }
  }

  @override
  bool shouldRepaint(_SetSharePainter old) =>
      old.different != different ||
      old.similar != similar ||
      old.owned != owned ||
      old.largest != largest ||
      old.ink != ink;
}

class _KeyPainter extends CustomPainter {
  _KeyPainter(this.share, this.ink);

  final SetShare share;
  final InkColors ink;

  @override
  void paint(Canvas canvas, Size size) =>
      _paintShare(canvas, Offset.zero & size, share, ink);

  @override
  bool shouldRepaint(_KeyPainter old) => old.share != share || old.ink != ink;
}

/// What the three fills of [SetShareBar] mean.
class SetShareLegend extends StatelessWidget {
  const SetShareLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    Widget entry(SetShare share, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        CustomPaint(
          size: const Size(16, SetShareBar.height),
          painter: _KeyPainter(share, ink),
        ),
        const SizedBox(width: InkSpacing.s6),
        Text(label, style: AppTypography.secondary.copyWith(color: ink.fg2)),
      ],
    );
    return Wrap(
      spacing: InkSpacing.block,
      runSpacing: InkSpacing.s4,
      children: <Widget>[
        entry(SetShare.different, l10n.setAdvisorLegendDifferent),
        entry(SetShare.similar, l10n.setAdvisorLegendSimilar),
        entry(SetShare.owned, l10n.setAdvisorLegendOwned),
      ],
    );
  }
}

/// The width of the number column: the same in every row, so that the bars of
/// all rows share one scale.
double setAdvisorNumberWidth(BuildContext context) {
  final AppLocalizations l10n = context.l10n;
  final TextScaler scaler = MediaQuery.textScalerOf(context);
  double width(String text, TextStyle style) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final double result = painter.width;
    painter.dispose();
    return result;
  }

  double result = width('888', AppTypography.sheetTitle);
  for (final String unit in <String>[
    for (final int count in <int>[1, 2]) ...<String>[
      l10n.setAdvisorDifferentUnit(count),
      l10n.setAdvisorColoursUnit(count),
    ],
  ]) {
    final double needed = width(unit, AppTypography.secondary);
    if (needed > result) result = needed;
  }
  return result.ceilToDouble();
}

/// A set of the ranking: name, counts, bar and the number of colours that are
/// really different from the user's.
class SetAdviceRow extends StatelessWidget {
  const SetAdviceRow({
    super.key,
    required this.entry,
    required this.largest,
    required this.numberWidth,
    required this.ownsNothing,
    required this.onTap,
    this.selected = false,
  });

  final SetAdviceEntry entry;
  final int largest;
  final double numberWidth;
  final bool ownsNothing;
  final VoidCallback onTap;

  /// Whether it is the set of the detail pane.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final String? sameAs = setAdvisorSameAs(l10n, entry);
    final TextStyle secondary = AppTypography.secondary.copyWith(
      color: ink.fg2,
    );
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? ink.pale : Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: InkSpacing.card,
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          setAdvisorName(l10n, entry.set),
                          style: AppTypography.textTheme.titleMedium!.copyWith(
                            color: ink.fg,
                          ),
                        ),
                        if (!ownsNothing)
                          Text(
                            l10n.setAdvisorRowCounts(
                              entry.similarMarkers.length,
                              entry.ownedCount,
                            ),
                            style: AppTypography.data.copyWith(color: ink.fg2),
                          ),
                        if (sameAs != null) Text(sameAs, style: secondary),
                        const SizedBox(height: InkSpacing.s6),
                        SetShareBar(entry: entry, largest: largest),
                      ],
                    ),
                  ),
                  const SizedBox(width: InkSpacing.s12),
                  SizedBox(
                    width: numberWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Text(
                          '${entry.freshColors}',
                          style: AppTypography.sheetTitle.copyWith(
                            color: ink.fg,
                          ),
                        ),
                        Text(
                          ownsNothing
                              ? l10n.setAdvisorColoursUnit(entry.freshColors)
                              : l10n.setAdvisorDifferentUnit(entry.freshColors),
                          textAlign: TextAlign.end,
                          style: secondary,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: InkSpacing.s4),
                  InkIcon(
                    InkIcons.chevronRight,
                    size: InkGeometry.smallIcon,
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

/// A set that adds no colour: its name and how many of its colours the user
/// has. Nothing to open.
class SetNothingNewRow extends StatelessWidget {
  const SetNothingNewRow({super.key, required this.entry});

  final SetAdviceEntry entry;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final String? sameAs = setAdvisorSameAs(l10n, entry);
    return MergeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: InkSpacing.card,
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      setAdvisorName(l10n, entry.set),
                      style: AppTypography.secondary.copyWith(color: ink.fg),
                    ),
                    if (sameAs != null)
                      Text(
                        sameAs,
                        style: AppTypography.secondary.copyWith(color: ink.fg2),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: InkSpacing.s12),
              Text(
                l10n.setAdvisorOwnedCount(entry.ownedCount),
                style: AppTypography.data.copyWith(color: ink.fg2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
