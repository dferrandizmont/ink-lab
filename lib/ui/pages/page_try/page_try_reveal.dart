import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// How long the photo takes to turn into the drawing.
const Duration pageTryRevealDuration = Duration(milliseconds: 1200);

/// The one authored moment of "Try on a page": the photo of the page turns
/// to paper while its black lines are drawn on it, top to bottom, and the
/// zones tint in as the pen reaches the end. It ends exactly on the plain
/// preview ([preview] filling the page), so nothing jumps when it stops.
///
/// [progress] runs 0 to 1. The page is laid out at the aspect of [preview],
/// the same rectangle `BoxFit.contain` gives it, so both pictures line up.
/// Only transforms of paint are animated: no layout moves.
class PageTryReveal extends StatelessWidget {
  const PageTryReveal({
    super.key,
    required this.photo,
    required this.preview,
    required this.progress,
    this.previewKey,
  });

  /// The photo as it was cut.
  final ui.Image photo;

  /// The cleaned lines with each zone in a tone of its own.
  final ui.Image preview;
  final Animation<double> progress;

  /// Put on the zone picture, the one that ends up as the plain preview.
  final Key? previewKey;

  // The phases, as fractions of the whole.
  static const Interval _photoFade = Interval(
    0,
    0.6,
    curve: Curves.easeInOutCubic,
  );
  static const Interval _sweep = Interval(
    0.08,
    0.78,
    curve: Curves.easeInOutSine,
  );
  static const Interval _zonesIn = Interval(0.62, 1, curve: Curves.easeOut);
  static const Interval _linesOut = Interval(0.8, 1, curve: Curves.easeIn);

  /// How much of the page the soft edge of the sweep covers.
  static const double _soft = 0.3;

  /// Turns the picture into its ink only: dark pixels stay (black, by how
  /// dark they are), the pastel of the zones and the paper go clear.
  static const ColorFilter _inkOnly = ColorFilter.matrix(<double>[
    0, 0, 0, 0, 0, //
    0, 0, 0, 0, 0,
    0, 0, 0, 0, 0,
    -1.196, -2.348, -0.456, 0, 660,
  ]);

  @override
  Widget build(BuildContext context) {
    final double ratio = preview.width / preview.height;
    return Center(
      child: AspectRatio(
        aspectRatio: ratio,
        child: AnimatedBuilder(
          animation: progress,
          builder: (BuildContext context, Widget? _) {
            final double t = progress.value;
            final double front = _sweep.transform(t) * (1 + _soft);
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                const ColoredBox(color: Colors.white),
                Opacity(
                  opacity: 1 - _photoFade.transform(t),
                  child: RawImage(
                    image: photo,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                Opacity(
                  opacity: _zonesIn.transform(t),
                  child: RawImage(
                    key: previewKey,
                    image: preview,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                Opacity(
                  opacity: 1 - _linesOut.transform(t),
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (Rect bounds) => LinearGradient(
                      begin: const Alignment(-0.35, -1),
                      end: const Alignment(0.35, 1),
                      colors: const <Color>[
                        Colors.white,
                        Colors.white,
                        Color(0x00FFFFFF),
                        Color(0x00FFFFFF),
                      ],
                      stops: <double>[
                        0,
                        (front - _soft).clamp(0.0, 1.0),
                        front.clamp(0.0, 1.0),
                        1,
                      ],
                    ).createShader(bounds),
                    child: ColorFiltered(
                      colorFilter: _inkOnly,
                      child: RawImage(
                        image: preview,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
