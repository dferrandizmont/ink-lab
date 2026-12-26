import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import 'color_swatch_tile.dart';

/// One continuous gradient, without cuts: the colour stops are already mixed
/// in OKLab (see `gradient_preview.dart`), close enough that Flutter's sRGB
/// mixing between two of them does not show.
///
/// By default it carries the `line` hairline all round. With [swatchEdges] the
/// hairline follows the swatch edge rule along the strip instead: `edge`
/// around the pale part, the colour itself elsewhere, fading from one to the
/// other so that the line never stops short in the middle of a blend.
class GradientStrip extends StatelessWidget {
  const GradientStrip({
    super.key,
    required this.stops,
    required this.height,
    this.positions,
    this.swatchEdges = false,
    this.boxKey,
  });

  /// Hex colours, first to last.
  final List<String> stops;

  /// Where each of [stops] sits, 0 to 1; equally spaced when `null`.
  final List<double>? positions;

  final double height;
  final bool swatchEdges;

  /// Key of the painted box.
  final Key? boxKey;

  /// How much luminance the hairline takes to fade in, centred on the
  /// threshold of the swatch edge rule.
  static const double _fade = 0.3;

  static Color _edgeOf(InkColors ink, Color c) => Color.lerp(
    c,
    ink.edge,
    ((c.computeLuminance() - ink.edgeAt) / _fade + 0.5).clamp(0.0, 1.0),
  )!;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final List<Color> colors = <Color>[
      for (final String hex in stops) swatchColor(hex),
    ];
    final Widget box = Container(
      key: boxKey,
      height: height,
      decoration: BoxDecoration(
        borderRadius: InkRadii.controlRadius,
        border: swatchEdges ? null : Border.all(color: ink.line),
        gradient: LinearGradient(colors: colors, stops: positions),
      ),
    );
    if (!swatchEdges) return box;
    return CustomPaint(
      foregroundPainter: _EdgePainter(
        colors: <Color>[for (final Color c in colors) _edgeOf(ink, c)],
        positions: positions,
      ),
      child: box,
    );
  }
}

class _EdgePainter extends CustomPainter {
  const _EdgePainter({required this.colors, required this.positions});

  final List<Color> colors;
  final List<double>? positions;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    canvas.drawRRect(
      InkRadii.controlRadius.toRRect(rect).deflate(InkGeometry.border / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = InkGeometry.border
        ..shader = LinearGradient(
          colors: colors,
          stops: positions,
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      old.positions != positions || !_sameColors(old.colors, colors);

  static bool _sameColors(List<Color> a, List<Color> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
