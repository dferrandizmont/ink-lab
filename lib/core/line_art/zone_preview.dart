import 'dart:math' as math;
import 'dart:typed_data';

import 'zone_map.dart';

/// Lightness steps of the zone tints (OKLCH), cycled by label. Neighbouring
/// zones usually differ in hue, but the three steps also keep apart two zones
/// that happen to land on a similar hue.
const _zoneLightness = <double>[0.88, 0.91, 0.935];

/// Chroma steps of the zone tints (OKLCH), cycled every third label: low
/// enough to read as a calm, soft map, high enough to tell zones apart.
const _zoneChroma = <double>[0.045, 0.06];

/// Golden angle in degrees: successive labels land far apart on the hue wheel.
const _goldenAngle = 137.507764;

/// The soft tint of paintable zone [label] (1 or more) as packed `0xRRGGBB`.
///
/// Deterministic: the same label always gives the same colour. The hue goes
/// round the wheel by the golden angle; lightness (88 to 93.5 %) and chroma
/// (0.045 to 0.06) stay in a narrow, light, low-saturation band.
int zonePreviewColor(int label) {
  final hue = (label * _goldenAngle % 360) * math.pi / 180;
  final lightness = _zoneLightness[label % _zoneLightness.length];
  final chroma =
      _zoneChroma[(label ~/ _zoneLightness.length) % _zoneChroma.length];
  return _oklchToRgb(lightness, chroma, hue);
}

int _oklchToRgb(double lightness, double chroma, double hue) {
  final a = chroma * math.cos(hue);
  final b = chroma * math.sin(hue);
  final l = math.pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3);
  final m = math.pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3);
  final s = math.pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3);
  final r = _encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s);
  final g = _encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s);
  final bl = _encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s);
  return (r << 16) | (g << 8) | bl;
}

int _encode(num linear) {
  final c = linear.clamp(0.0, 1.0).toDouble();
  final v = c <= 0.0031308 ? 12.92 * c : 1.055 * math.pow(c, 1 / 2.4) - 0.055;
  return (v * 255).round().clamp(0, 255);
}

/// Renders the deterministic soft zone map used by the probe and the engine.
///
/// Pixels are packed in row-major order. Ink retains its neutral gray.
Uint8List renderZonePreview(
  Uint8List gray,
  ZoneMap zones, {
  bool includeAlpha = true,
}) {
  final palette = Uint32List(zones.zoneCount + 1);
  palette[0] = 0xffffff;
  for (var label = 1; label < palette.length; label++) {
    palette[label] = zonePreviewColor(label);
  }
  final labels = zones.labels;
  final channels = includeAlpha ? 4 : 3;
  final pixels = Uint8List(labels.length * channels);
  for (var i = 0, j = 0; i < labels.length; i++, j += channels) {
    final color = palette[labels[i]];
    final shade = gray[i];
    pixels[j] = (color >> 16) * shade ~/ 255;
    pixels[j + 1] = (color >> 8 & 255) * shade ~/ 255;
    pixels[j + 2] = (color & 255) * shade ~/ 255;
    if (includeAlpha) pixels[j + 3] = 255;
  }
  return pixels;
}
