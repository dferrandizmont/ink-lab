import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../../core/color_utils.dart';
import '../../../core/white_balance.dart';
import '../match/color_sampling.dart';

// What method B keeps while a photo of a chart is tapped (spec §4.8): which
// marker is next, the colours assigned and not saved yet, and the way back
// from the last assignment. Plain Dart, so the rules are tested without a
// screen.

/// Radius of a tap, as a fraction of the photo's short side (spec §4.8):
/// smaller than Match's 0.02, so one swatch of a maker's chart is read, not
/// its neighbours.
const double chartTapRadiusFraction = 0.008;

/// The colour (`rrggbb`, lower case) read where the finger is, with
/// [balance] applied (as Match does), or `null` when the point is not a place
/// to read: the square that would be averaged must lie inside the photo.
String? sampleChartTap(
  SampledImage image,
  ui.Offset fraction, {
  WhiteBalance? balance,
}) {
  final int radius = math.max(
    1,
    (chartTapRadiusFraction * math.min(image.width, image.height)).round(),
  );
  final int x = (fraction.dx * image.width).round();
  final int y = (fraction.dy * image.height).round();
  if (x - radius < 0 ||
      y - radius < 0 ||
      x + radius > image.width - 1 ||
      y + radius > image.height - 1) {
    return null;
  }
  final int raw = averageColorOfRegion(
    image,
    fraction,
    radiusFraction: chartTapRadiusFraction,
  );
  final int colour = balance?.apply(raw) ?? raw;
  return colorIntToHex(colour).toLowerCase();
}

/// One assignment, with what it replaced in this visit, so Undo can put it
/// back.
final class _Step {
  const _Step(this.code, this.replaced);

  final String code;

  /// The colour this code had been given earlier in the visit, if any.
  final String? replaced;
}

/// The state of one visit to "Tap each swatch".
final class ChartTapSession {
  /// [order] is the set in its order; [todo] the codes the visit is about:
  /// the ones without a colour, or all of them when every marker has one.
  ChartTapSession({required List<String> order, required Iterable<String> todo})
    : order = List<String>.unmodifiable(order),
      todo = Set<String>.unmodifiable(todo) {
    current = nextFrom(null, (String _) => false);
  }

  final List<String> order;
  final Set<String> todo;

  /// Colours given and not saved yet, in the order they were given.
  final Map<String, String> pending = <String, String>{};

  /// Codes whose colour was saved in this visit.
  final Set<String> saved = <String>{};
  final List<_Step> _history = <_Step>[];

  /// The code the next tap is for; `null` when nothing is left to do.
  String? current;

  /// Whether [code] still has to be given a colour in this visit.
  bool _needs(String code, bool Function(String code) coloured) =>
      todo.contains(code) &&
      !pending.containsKey(code) &&
      !(saved.contains(code) && coloured(code));

  /// The next code to do after [from] in set order, going round to the start;
  /// [from] itself is the last choice. `null` when none is left.
  String? nextFrom(String? from, bool Function(String code) coloured) {
    final int start = from == null ? -1 : order.indexOf(from);
    for (int i = 1; i <= order.length; i++) {
      final String code = order[(start + i) % order.length];
      if (code == from) continue;
      if (_needs(code, coloured)) return code;
    }
    return from != null && _needs(from, coloured) ? from : null;
  }

  /// The last assignment still standing, for the line under the dock.
  ({String code, String hex})? get last {
    if (_history.isEmpty) return null;
    final String code = _history.last.code;
    return (code: code, hex: pending[code]!);
  }

  bool get canUndo => _history.isNotEmpty;

  /// Whether Skip has anywhere to go.
  bool canSkip(bool Function(String code) coloured) {
    final String? code = current;
    if (code == null) return false;
    final String? next = nextFrom(code, coloured);
    return next != null && next != code;
  }

  /// Gives [hex] to the current code and moves to the next one. One call per
  /// gesture: the screen calls it from the finger lifting.
  void assign(String hex, bool Function(String code) coloured) {
    final String? code = current;
    if (code == null) return;
    _history.add(_Step(code, pending[code]));
    pending[code] = hex;
    current = nextFrom(code, coloured);
  }

  /// Takes back the last assignment and makes its code the current one;
  /// returns that code.
  String? undo() {
    if (_history.isEmpty) return null;
    final _Step step = _history.removeLast();
    final String? before = step.replaced;
    if (before == null) {
      pending.remove(step.code);
    } else {
      pending[step.code] = before;
    }
    return current = step.code;
  }

  void skip(bool Function(String code) coloured) {
    if (canSkip(coloured)) current = nextFrom(current, coloured);
  }

  /// Makes [code] the one the next tap is for, whatever it has now.
  void choose(String code) => current = code;

  /// The pending colours were written: [written] are the codes that got one.
  void saveDone(Iterable<String> written, bool Function(String code) coloured) {
    saved.addAll(written);
    pending.clear();
    _history.clear();
    current = nextFrom(null, coloured);
  }
}
