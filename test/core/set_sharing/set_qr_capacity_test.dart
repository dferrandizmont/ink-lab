import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/set_sharing/set_qr_payload.dart';
import 'package:ink_lab/core/set_sharing/shared_set.dart';

void main() {
  // Measured independently with raw DEFLATE at level 9 on the bundled data,
  // using the asset's current codes and names and the brand ID as the set name.
  // Allow for small size differences between zlib implementations.
  for (final (String brand, int? count, int named, int unnamed) in [
    ('ohuhu', null, 1190, 546), // Classic 80, including the blender.
    ('ohuhu', 200, 2619, 1190), // With names, near the two-card boundary.
    ('ohuhu', 500, 5969, 2679), // Without names, near the same boundary.
    ('copic', 200, 2213, 925),
    ('arrtx', 200, 2131, 815),
    ('touch_twin', 200, 2379, 1194),
  ]) {
    test('$brand ${count ?? 'Classic 80'} capacity with and without names', () {
      final SharedSet set = _setFromAsset(brand, count);
      final SetQrExport withNames = encodeSetQr(set, shareId: 'NAMED0');
      final SetQrExport noNames = encodeSetQr(
        set,
        includeNames: false,
        shareId: 'NONAME',
      );
      expect(withNames.compressedBytes, closeTo(named, named * 0.05));
      expect(noNames.compressedBytes, closeTo(unnamed, unnamed * 0.05));
      for (final SetQrExport result in [withNames, noNames]) {
        final int expectedCards =
            (result.compressedBytes + setQrPartBytes - 1) ~/ setQrPartBytes;
        expect(result.cardCount, expectedCards);
        expect(result.parts, hasLength(expectedCards));
        expect(result.parts.every((part) => part.length <= 1994), isTrue);
        expect(
          decodeSetQr(result.parts).markers,
          hasLength(set.markers.length),
        );
      }
    });
  }
}

SharedSet _setFromAsset(String brand, int? count) {
  final List<Object?> rows = jsonDecode(
    File('assets/data/${brand}_colors.json').readAsStringSync(),
  ) as List<Object?>;
  final Iterable<Map<String, Object?>> data = rows.cast<Map<String, Object?>>();
  return SharedSet(
    name: brand,
    markers:
        (count == null
                ? data.where(
                    (row) =>
                        (row['sets']! as List<Object?>).contains('classic_80'),
                  )
                : data.take(count))
            .map((row) {
              final String code = ((row['newCode'] ?? row['code'])! as String)
                  .toUpperCase();
              return SharedMarker(
                code: code,
                name: (row['newName'] ?? row['name'])! as String,
                hex: row['hex']! as String,
                blender: code == '0',
              );
            }),
  );
}
