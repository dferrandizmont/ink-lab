import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_typography.dart';
import '../theme/text_size.dart';
import '../theme/tokens.dart';
import 'choice_semantics.dart';

/// One option of an [InkSegmented] control.
@immutable
class InkSegment<T> {
  const InkSegment({
    required this.value,
    required this.label,
    this.semantic,
    this.reserve,
  });

  final T value;
  final String label;

  /// The widest text this segment takes on (a count in the longest language):
  /// the segment is never narrower than it, so a count changing moves
  /// nothing.
  final String? reserve;

  /// Spoken label when [label] alone is unclear (e.g. "3 colours").
  final String? semantic;
}

/// The segmented control (spec §4 "Segmented control").
///
/// Container at least 48 high, control radius, 1 px `strong`, padding 3, gap 2,
/// `surface`. Segments at least 40 high, min width 44, segment radius, growing
/// together when scaled or wrapped text needs more room. Selected: `action`
/// fill, `onAction` text; others transparent with `fg`. [numeric] segments
/// use `code` type (Palette size 3/4/5), others `button`. Exposed to
/// assistive technology as a radio group.
class InkSegmented<T> extends StatelessWidget {
  const InkSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.numeric = false,
    this.expand = false,
    this.stackIfCramped = false,
    this.stackAlsoFor = const <List<String>>[],
    this.semanticLabel,
    this.selectedKey,
  });

  final List<InkSegment<T>> segments;

  /// The marked segment, or `null` when none is (the control still takes
  /// taps, each of which chooses its segment).
  final T? selected;
  final ValueChanged<T>? onChanged;
  final bool numeric;

  /// Gives every segment an equal share of the available width.
  final bool expand;

  /// With [expand]: when the share of a segment is narrower than its longest
  /// word (a large text size, a long translation), the segments go one above
  /// the other, full width, instead of breaking the word in the middle. Only
  /// at large text sizes: at the usual one the segments stay in a row.
  final bool stackIfCramped;

  /// With [stackIfCramped]: the labels of the same segments in other
  /// languages. The control stacks if it would for any of them, so changing
  /// the language never changes how it is laid out.
  final List<List<String>> stackAlsoFor;
  final String? semanticLabel;

  /// Put on the selected segment, so a scrolling parent can bring it into
  /// view (see [InkScrollableSegmented]).
  final GlobalKey? selectedKey;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final Duration duration = InkMotion.accessible(
      context,
      InkMotion.crossFade,
    );
    final TextStyle base = numeric ? AppTypography.code : AppTypography.button;

    // Natural (one-line) width of each label, so "expand" shares the width in
    // proportion to the labels instead of equally. At large text sizes every
    // label may wrap, and the tallest option sets the height for all states.
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    final TextDirection direction = Directionality.of(context);
    double widthOf(String text) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: text, style: base),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final double width = painter.width;
      painter.dispose();
      return width;
    }

    double natural(InkSegment<T> s) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: s.label, style: base),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final double width = painter.width;
      painter.dispose();
      final String? widest = s.reserve;
      return widest == null ? width : math.max(width, widthOf(widest));
    }

    double longestWord(String label) {
      var longest = 0.0;
      for (final String word in label.split(RegExp(r'\s+'))) {
        if (word.isEmpty) continue;
        longest = math.max(longest, widthOf(word));
      }
      return longest;
    }

    Widget segment(InkSegment<T> s, {bool stacked = false}) {
      final bool on = selected != null && s.value == selected;
      final VoidCallback? onTap = onChanged == null || on
          ? null
          : () => onChanged!(s.value);
      final Widget child = ChoiceSemantics(
        label: s.semantic ?? s.label,
        selected: on,
        enabled: onChanged != null,
        onTap: onTap,
        child: InkWell(
          onTap: onTap,
          customBorder: const RoundedRectangleBorder(
            borderRadius: InkRadii.segmentRadius,
          ),
          // The segment takes the full height of the control, so the hit
          // area is 46 high around the 40-high visual segment.
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: AnimatedContainer(
              key: on ? selectedKey : null,
              duration: duration,
              curve: InkMotion.crossFadeCurve,
              constraints: BoxConstraints(
                minWidth: s.reserve == null
                    ? InkGeometry.target
                    : widthOf(s.reserve!) + 20,
                minHeight: InkGeometry.segmentHeight,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              alignment: Alignment.center,
              decoration: ShapeDecoration(
                color: on ? ink.action : Colors.transparent,
                shape: const RoundedRectangleBorder(
                  borderRadius: InkRadii.segmentRadius,
                ),
              ),
              child: Text(
                s.label,
                maxLines: expand ? null : 1,
                softWrap: expand,
                textAlign: TextAlign.center,
                style: base.copyWith(color: on ? ink.onAction : ink.fg),
              ),
            ),
          ),
        ),
      );
      return expand && !stacked
          ? Expanded(flex: (natural(s) + 20).round(), child: child)
          : child;
    }

    // Whether some segment gets a share that cannot hold its longest word,
    // with the 10 dp of padding on each side, in these labels.
    bool crampedFor(List<String> labels, double width) {
      // [width] is inside the padding and the border already.
      final double room = width - 2 * (labels.length - 1);
      final double total = labels.fold<double>(
        0,
        (double sum, String l) => sum + widthOf(l) + 20,
      );
      return labels.any(
        (String l) => room * (widthOf(l) + 20) / total < longestWord(l) + 20,
      );
    }

    bool cramped(double width) {
      if (!expand ||
          !stackIfCramped ||
          segments.length < 2 ||
          !inkLargeText(scaler)) {
        return false;
      }
      return crampedFor(<String>[
            for (final InkSegment<T> s in segments) s.label,
          ], width) ||
          stackAlsoFor.any(
            (List<String> labels) =>
                labels.length == segments.length && crampedFor(labels, width),
          );
    }

    Widget row() => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < segments.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 2),
            segment(segments[i]),
          ],
        ],
      ),
    );

    return Semantics(
      container: true,
      label: semanticLabel,
      child: Container(
        constraints: const BoxConstraints(
          minHeight: InkGeometry.segmentedHeight,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: ShapeDecoration(
          color: ink.surface,
          shape: RoundedRectangleBorder(
            borderRadius: InkRadii.controlRadius,
            side: BorderSide(color: ink.strong),
          ),
        ),
        child: expand && stackIfCramped && inkLargeText(scaler)
            // Only this one measures its room: a LayoutBuilder cannot sit in
            // an intrinsic-size parent, which the others may.
            ? LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) =>
                    cramped(constraints.maxWidth)
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          for (int i = 0; i < segments.length; i++) ...<Widget>[
                            if (i > 0) const SizedBox(height: 2),
                            segment(segments[i], stacked: true),
                          ],
                        ],
                      )
                    : row(),
              )
            : row(),
      ),
    );
  }
}

/// An [InkSegmented] that scrolls sideways when its segments do not fit the
/// width (a narrow phone, a large text size), and keeps the selected segment
/// in view: on the first build, and every time the selection changes.
///
/// The scroll honours the platform's "remove animations" setting.
class InkScrollableSegmented<T> extends StatefulWidget {
  const InkScrollableSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.numeric = false,
    this.semanticLabel,
  });

  final List<InkSegment<T>> segments;
  final T selected;
  final ValueChanged<T>? onChanged;
  final bool numeric;
  final String? semanticLabel;

  @override
  State<InkScrollableSegmented<T>> createState() =>
      _InkScrollableSegmentedState<T>();
}

class _InkScrollableSegmentedState<T> extends State<InkScrollableSegmented<T>> {
  final GlobalKey _selectedKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _reveal(animate: false);
  }

  @override
  void didUpdateWidget(InkScrollableSegmented<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) _reveal(animate: true);
  }

  /// Scrolls the selected segment to the middle of the visible part, or as
  /// near as the ends of the control allow. Done after the frame, once the
  /// segments are laid out.
  void _reveal({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final BuildContext? target = _selectedKey.currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0.5,
        duration: animate
            ? InkMotion.accessible(context, InkMotion.crossFade)
            : Duration.zero,
        curve: InkMotion.crossFadeCurve,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: InkSegmented<T>(
        segments: widget.segments,
        selected: widget.selected,
        onChanged: widget.onChanged,
        numeric: widget.numeric,
        semanticLabel: widget.semanticLabel,
        selectedKey: _selectedKey,
      ),
    );
  }
}
