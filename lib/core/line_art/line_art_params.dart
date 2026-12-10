/// Settings shared by line cleaning and region labeling.
final class LineArtParams {
  const LineArtParams({
    this.paperRadius,
    this.bradleyWindow,
    this.bradleyT = 0.15,
    this.minSpeck,
    this.darkSpeckLuma = 55,
    this.solidInkPercent = 28,
    this.k = defaultK,
  });

  /// Default gap-closing distance in pixels.
  static const int defaultK = 1;

  /// Paper estimation radius. Defaults to 1/8 of the shorter side, rounded,
  /// with a minimum of 1 pixel.
  final int? paperRadius;

  /// Bradley window width. Defaults to 1/16 of the shorter side, rounded,
  /// with a minimum of 3 pixels.
  final int? bradleyWindow;

  /// Bradley contrast threshold in [0, 1).
  final double bradleyT;

  /// Minimum area for light ink specks. Defaults to 0.002% of the image area,
  /// rounded, with a minimum of 4 pixels. Set to 0 to disable filtering.
  final int? minSpeck;

  /// Specks with a mean luminance at or below this value are kept.
  final int darkSpeckLuma;

  /// Pixels this dark relative to paper are solid ink regardless of contrast.
  final int solidInkPercent;

  /// Gap-closing distance to pass to the zone builder, from 0 to 3 pixels.
  final int k;
}
