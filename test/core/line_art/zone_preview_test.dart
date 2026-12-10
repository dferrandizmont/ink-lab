import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/line_art/line_art.dart';
import 'package:ink_lab/core/line_art/zone_preview.dart';

(int, int, int) _rgb(int c) => (c >> 16 & 255, c >> 8 & 255, c & 255);

void main() {
  test('the zone tints are soft: light and low in saturation', () {
    for (var label = 1; label <= 400; label++) {
      final (r, g, b) = _rgb(zonePreviewColor(label));
      final channels = [r, g, b];
      // Light enough to read as a soft map.
      expect(
        channels.reduce(math.min),
        greaterThanOrEqualTo(160),
        reason: '$label',
      );
      // A visible tint (not paper white) but never a strong one.
      final spread = channels.reduce(math.max) - channels.reduce(math.min);
      expect(spread, inInclusiveRange(10, 80), reason: '$label');
    }
  });

  test(
    'the tint of a label is deterministic and the first labels stay apart',
    () {
      expect(zonePreviewColor(7), zonePreviewColor(7));
      final colors = [for (var l = 1; l <= 12; l++) _rgb(zonePreviewColor(l))];
      for (var i = 0; i < colors.length; i++) {
        for (var j = i + 1; j < colors.length; j++) {
          final (r1, g1, b1) = colors[i];
          final (r2, g2, b2) = colors[j];
          final d = math.sqrt(
            math.pow(r1 - r2, 2) + math.pow(g1 - g2, 2) + math.pow(b1 - b2, 2),
          );
          expect(d, greaterThanOrEqualTo(8), reason: '${i + 1} vs ${j + 1}');
        }
      }
    },
  );

  test('paper tints, ink keeps its gray and alpha is optional', () {
    // Two paper columns separated by a one-pixel ink column.
    const w = 5, h = 3;
    final ink = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      ink[y * w + 2] = 1;
    }
    final zones = buildZones(ink, w, h, k: 0);
    final gray = Uint8List.fromList([
      for (var i = 0; i < w * h; i++) ink[i] == 1 ? 0 : 255,
    ]);
    final rgba = renderZonePreview(gray, zones);
    final rgb = renderZonePreview(gray, zones, includeAlpha: false);
    expect(rgba.length, w * h * 4);
    expect(rgb.length, w * h * 3);
    // Ink is black whatever its owner; paper takes the tint of its label.
    expect(rgba.sublist(2 * 4, 2 * 4 + 4), [0, 0, 0, 255]);
    final (r, g, b) = _rgb(zonePreviewColor(zones.labels[0]));
    expect(rgba.sublist(0, 4), [r, g, b, 255]);
    expect(rgb.sublist(0, 3), [r, g, b]);
    expect(zones.labels[0], isNot(zones.labels[4]));
  });
}
