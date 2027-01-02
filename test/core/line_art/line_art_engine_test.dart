import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/line_art/line_art.dart'
    show PaintState, buildZones, cleanLineArt, renderTile, tilesForZone;
import 'package:ink_lab/core/line_art/line_art_engine.dart';
import 'package:ink_lab/core/line_art/zone_preview.dart';

const _width = 301;
const _height = 271;
const _marker = 0xffd23c87;
const _otherMarker = 0xff258b41;
const _params = LineArtParams(
  paperRadius: 20,
  bradleyWindow: 21,
  bradleyT: 0.12,
  minSpeck: 2,
  darkSpeckLuma: 53,
  solidInkPercent: 27,
  k: 0,
);

Uint8List _photo() {
  final bytes = Uint8List(_width * _height * 4);
  for (var y = 0, i = 0; y < _height; y++) {
    for (var x = 0; x < _width; x++, i += 4) {
      final line = x >= 117 && x <= 120 || y >= 151 && y <= 154;
      final value = line ? 60 : 249 - y * 12 ~/ _height;
      bytes[i] = value;
      bytes[i + 1] = value;
      bytes[i + 2] = value;
      bytes[i + 3] = 255;
    }
  }
  return bytes;
}

void _sameTiles(List<RgbaTile> actual, List<RgbaTile> expected) {
  expect(actual.length, expected.length);
  for (var i = 0; i < expected.length; i++) {
    final a = actual[i];
    final b = expected[i];
    expect(a.coordinates, b.coordinates);
    expect(a.width, b.width);
    expect(a.height, b.height);
    expect(a.rgba, orderedEquals(b.rgba));
  }
}

Future<LineArtEngine> _start() async {
  final engine = await LineArtEngine.start();
  addTearDown(engine.dispose);
  return engine;
}

Map<String, Object?> _metadata(Uint8List bytes) {
  final end = 24 + ByteData.sublistView(bytes).getUint32(8);
  return jsonDecode(utf8.decode(Uint8List.sublistView(bytes, 24, end)))
      as Map<String, Object?>;
}

Uint8List _withSections(
  Uint8List bytes, {
  Map<String, Object?>? metadata,
  String? metadataText,
  List<int>? gray,
  List<int>? mask,
}) {
  final header = ByteData.sublistView(bytes);
  final grayStart = 24 + header.getUint32(8);
  final maskStart = grayStart + header.getUint32(12);
  final json = utf8.encode(
    metadataText ??
        const JsonEncoder.withIndent('  ')
            .convert(metadata ?? _metadata(bytes)),
  );
  gray ??= Uint8List.sublistView(bytes, grayStart, maskStart);
  mask ??= Uint8List.sublistView(bytes, maskStart);
  final draft = Uint8List.fromList([
    ...Uint8List.sublistView(bytes, 0, 24),
    ...json,
    ...gray,
    ...mask,
  ]);
  var crc = 0xffffffff;
  for (var i = 24; i < draft.length; i++) {
    crc ^= draft[i];
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc >> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
    }
  }
  ByteData.sublistView(draft)
    ..setUint32(8, json.length)
    ..setUint32(12, gray.length)
    ..setUint32(16, mask.length)
    ..setUint32(20, crc ^ 0xffffffff);
  return draft;
}

/// The exact message `ZLibCodec` reports for bytes that are not zlib data.
String _zlibError(List<int> bytes) {
  try {
    ZLibCodec().decode(bytes);
  } on FormatException catch (error) {
    return error.message;
  }
  throw StateError('The bytes were valid zlib data.');
}

Future<LineArtSnapshot> _snapshot() async {
  final engine = await _start();
  await engine.preview(_photo(), _width, _height);
  await engine.commit();
  return engine.snapshot();
}

void main() {
  test(
    'export orders paint, grouped edits, undo and redo with snapshots',
    () async {
      final engine = await _start();
      await engine.preview(_photo(), _width, _height, params: _params);
      await engine.commit();
      final one = (await engine.resolveZone(point: (x: 60, y: 80)))!;
      final two = (await engine.resolveZone(point: (x: 220, y: 80)))!;
      final paint = engine.tap(60, 80, _marker);
      final single = engine.exportPng(includeSnapshot: true);
      final group = engine.paintZones({one: _otherMarker, two: _marker});
      final grouped = engine.exportPng(includeSnapshot: true);
      final undo = engine.undo();
      final undone = engine.exportPng(includeSnapshot: true);
      final redo = engine.redo();
      final redone = engine.exportPng(includeSnapshot: true);
      final singleResult = await single;
      final groupedResult = await grouped;
      expect(singleResult.revision, (await paint).revision);
      expect(groupedResult.revision, (await group).revision);
      expect((await undone).revision, (await undo).revision);
      expect((await redone).revision, (await redo).revision);
      expect((await undone).png, singleResult.png);
      expect((await redone).png, groupedResult.png);
      for (final (result, version) in [
        (singleResult, 1),
        (groupedResult, 2),
        (await undone, 2),
        (await redone, 2),
      ]) {
        final bytes = result.snapshot!.toBytes();
        expect(ByteData.sublistView(bytes).getUint32(4), version);
        final restored = await LineArtEngine.restoreFromBytes(bytes);
        try {
          final exported = await restored.exportPng(includeSnapshot: true);
          expect(exported.revision, result.revision);
          expect(exported.png, result.png);
          expect(exported.snapshot!.toBytes(), bytes);
        } finally {
          await restored.dispose();
        }
      }
    },
  );

  test('lists every zone in reading order by a point inside it', () async {
    final engine = await _start();
    final photo = _photo();
    // A box of ink around 3x3 pixels of paper: a speck a tap can still paint.
    for (var y = 20; y < 29; y++) {
      for (var x = 220; x < 229; x++) {
        if (x >= 223 && x < 226 && y >= 23 && y < 26) continue;
        photo.fillRange((y * _width + x) * 4, (y * _width + x) * 4 + 3, 60);
      }
    }
    await engine.preview(photo, _width, _height, params: _params);
    await expectLater(
      engine.zoneList(),
      throwsA(isA<LineArtEngineException>()),
    );
    final page = await engine.commit();
    final zones = await engine.zoneList();
    expect(page.zoneCount, 5);
    expect(zones.map((z) => z.zone).toSet(), {1, 2, 3, 4, 5});
    for (final entry in zones) {
      expect(
        await engine.resolveZone(point: (x: entry.x, y: entry.y)),
        entry.zone,
      );
      expect(entry.x, inInclusiveRange(entry.bounds.minX, entry.bounds.maxX));
      expect(entry.y, inInclusiveRange(entry.bounds.minY, entry.bounds.maxY));
    }
    // The speck is high on the page, right of the middle; then top left, top
    // right, bottom left and bottom right.
    expect(
      [for (final z in zones) (z.x > 120, z.y > 151)],
      [
        (true, false),
        (false, false),
        (true, false),
        (false, true),
        (true, true),
      ],
    );
    expect((zones.first.x, zones.first.y), (224, 24));
  });

  test('export rejects previews and fails pending work on shutdown', () async {
    final engine = await _start();
    await engine.preview(_photo(), _width, _height);
    final failure = throwsA(isA<LineArtEngineException>());
    await expectLater(engine.exportPng(includeSnapshot: false), failure);
    await engine.commit();
    final pending = expectLater(
      engine.exportPng(includeSnapshot: true),
      failure,
    );
    await engine.dispose();
    await pending;
  });

  test('an encoder failure leaves the page and its history usable', () async {
    final engine = await _start();
    await engine.preview(_photo(), _width, _height);
    await engine.commit();
    final paint = await engine.tap(60, 80, _marker);
    await engine.debugFailNextExport();
    await expectLater(
      engine.exportPng(includeSnapshot: true),
      throwsA(isA<LineArtEngineException>()),
    );
    expect(engine.isClosed, isFalse);
    expect(
      (await engine.exportPng(includeSnapshot: false)).revision,
      paint.revision,
    );
    expect((await engine.undo()).changed, isTrue);
  });

  test('highlight reports only tiles whose pixels change', () async {
    final engine = await _start();
    await engine.preview(_photo(), _width, _height, params: _params);
    final page = await engine.commit();
    final left = (await engine.tap(50, 50, _marker)).zone!;
    final lower = (await engine.tap(50, 200, _otherMarker)).zone!;
    final normal = await engine.tiles(page.tiles);
    final before = await engine.tiles(page.tiles, highlightedZones: {left});
    final after = await engine.tiles(page.tiles, highlightedZones: {lower});
    expect(page.zoneAreas.reduce((a, b) => a + b), _width * _height);
    expect(await engine.tilesChangedByHighlight({left}, {lower}), [
      (x: 0, y: 0),
      (x: 0, y: 1),
    ]);
    for (var i = 0; i < before.length; i++) {
      final expected = before[i].coordinates.x == 0 ? isNot : equals;
      expect(after[i].rgba, expected(before[i].rgba));
    }
    _sameTiles(await engine.tiles(page.tiles), normal);
  });

  test(
    'preview updates and commit use the latest cut-off drawing hint',
    () async {
      final engine = await _start();
      final photo = Uint8List(_width * _height * 4)
        ..fillRange(0, _width * _height * 4, 255);
      for (var y = 45; y < _height; y++) {
        for (var x = 50; x <= 250; x++) {
          if (y >= 48 && x > 52 && x < 248) continue;
          final offset = (y * _width + x) * 4;
          photo.fillRange(offset, offset + 3, 140);
        }
      }

      final preview = await engine.preview(photo, _width, _height);
      expect(preview.cutOffDrawing?.sides, [CutOffSide.bottom]);
      expect(preview.cutOffDrawing?.score, greaterThan(0.6));

      final cleared = await engine.updatePreview(
        params: const LineArtParams(bradleyT: 0.9),
      );
      expect(cleared.cutOffDrawing, isNull);
      expect((await engine.commit()).cutOffDrawing, isNull);

      final nextEngine = await _start();
      final next = await nextEngine.preview(photo, _width, _height);
      final committed = await nextEngine.commit();
      expect(committed.cutOffDrawing?.sides, [CutOffSide.bottom]);
      expect(committed.cutOffDrawing?.score, next.cutOffDrawing?.score);
      final restored = await LineArtEngine.restore(await nextEngine.snapshot());
      addTearDown(restored.dispose);
      expect(restored.page?.cutOffDrawing, isNull);
    },
  );

  test(
    'el isolate pinta, deshace y rehace los mismos mosaicos que el núcleo',
    () async {
      final engine = await _start();
      final photo = _photo();
      final lines = cleanLineArt(photo, _width, _height, params: _params);
      final zones = buildZones(lines.ink, _width, _height, k: 2);
      final reference = PaintState();
      final preview = await engine.preview(
        photo,
        _width,
        _height,
        params: _params,
        k: 2,
      );
      expect(preview.zoneCount, 4);
      expect(preview.rgba.length, _width * _height * 4);
      final shade = lines.gray[118];
      expect(preview.rgba.sublist(118 * 4, 119 * 4), [
        shade,
        shade,
        shade,
        255,
      ]);
      // Paper takes the soft tint of its zone's label.
      final tint = zonePreviewColor(zones.labels[10]);
      expect(preview.rgba.sublist(10 * 4, 11 * 4), [
        tint >> 16,
        tint >> 8 & 255,
        tint & 255,
        255,
      ]);
      final page = await engine.commit();
      expect(engine.page, same(page));
      expect(
        (page.width, page.height, page.tileColumns, page.tileRows),
        (_width, _height, 2, 2),
      );

      RgbaTile direct(TileCoordinates tile) =>
          renderTile(lines.gray, zones, reference, tile.x, tile.y);
      final initial = await engine.tiles(page.tiles);
      _sameTiles(initial, page.tiles.map(direct).toList());
      final zone = zones.zoneAt(175, 172)!;
      final dirty = tilesForZone(zones, zone).toList();
      expect(dirty.length, 4);

      void checkEdit(PaintResult edit) {
        expect(edit.zone, zone);
        expect(edit.revision, reference.revision);
        _sameTiles(edit.tiles, dirty.map(direct).toList());
      }

      reference.paintZone(zone, _marker);
      final tap = await engine.tap(175, 172, _marker);
      checkEdit(tap);
      final tile = tap.tiles.first;
      for (var y = 158; y < tile.height; y++) {
        for (var x = 124; x < tile.width; x++) {
          final offset = (y * tile.width + x) * 4;
          final hex =
              (tile.rgba[offset + 3] << 24) |
              (tile.rgba[offset] << 16) |
              (tile.rgba[offset + 1] << 8) |
              tile.rgba[offset + 2];
          expect(hex, _marker);
        }
      }
      reference.undo();
      checkEdit(await engine.undo());
      reference.redo();
      checkEdit(await engine.redo());
      reference.eraseZone(zone);
      checkEdit(await engine.erase(175, 172));

      final outside = await engine.tap(-1, 0, _marker);
      expect(outside.changed, isFalse);
      expect(outside.zone, isNull);
      expect(outside.revision, reference.revision);
      expect(outside.tiles, isEmpty);

      final background = reference.fillBackground(zones, _otherMarker);
      final fill = await engine.fillBackground(_otherMarker);
      expect(fill.zones, background);
      expect(fill.revision, reference.revision);
      _sameTiles(
        fill.tiles,
        {for (final zone in background) ...tilesForZone(zones, zone)}
            .map(direct)
            .toList(),
      );
    },
  );

  test('una ráfaga de diez actualizaciones calcula como máximo dos', () async {
    final engine = await _start();
    final photo = _photo();
    final initial = await engine.preview(photo, _width, _height);
    expect(initial.k, const LineArtParams().k);
    final obsolete = [
      for (var i = 0; i < 9; i++)
        expectLater(
          engine.updatePreview(
            params: i == 3 ? _params : null,
            k: i == 8 ? 2 : (i + 3) % 4,
          ),
          throwsA(isA<PreviewSupersededException>()),
        ),
    ];
    // The last request carries no k: the penultimate one must be kept.
    final latestFuture = engine.updatePreview();
    final committed = engine.commit();

    final latest = await latestFuture;
    await Future.wait(obsolete);
    expect(
      latest.debugComputationCount - initial.debugComputationCount,
      inInclusiveRange(1, 2),
    );
    expect(latest.revision, initial.revision + 10);
    expect(latest.params.paperRadius, _params.paperRadius);
    expect(latest.k, 2);
    final direct = cleanLineArt(photo, _width, _height, params: _params);
    final zones = buildZones(direct.ink, _width, _height, k: latest.k);
    expect(latest.rgba, orderedEquals(renderZonePreview(direct.gray, zones)));
    expect((await committed).zoneCount, zones.zoneCount);
    final snapshot = await engine.snapshot();
    expect(snapshot.k, 2);
    expect(snapshot.params.paperRadius, _params.paperRadius);
    expect(snapshot.params.k, _params.k);
  });

  test('una actualización tras commit sin esperar se rechaza', () async {
    final engine = await _start();
    await engine.preview(_photo(), _width, _height, params: _params, k: 1);
    // Both updates are queued before the worker answers the commit.
    final before = expectLater(
      engine.updatePreview(k: 2),
      throwsA(isA<PreviewSupersededException>()),
    );
    final committed = engine.commit();
    final after = expectLater(
      engine.updatePreview(params: _params, k: 3),
      throwsA(
        isA<LineArtEngineException>().having(
          (e) => e.message,
          'message',
          'There is no active preview.',
        ),
      ),
    );
    await Future.wait([before, after]);
    expect((await committed).width, _width);
    final snapshot = await engine.snapshot();
    expect(snapshot.k, 2);
    expect(snapshot.params.k, _params.k);
    expect(snapshot.params.paperRadius, _params.paperRadius);
  });

  test(
    'dos actualizaciones solapadas descartan la revisión anterior',
    () async {
      final engine = await _start();
      final photo = _photo();
      final initial = await engine.preview(photo, _width, _height);
      final obsolete = expectLater(
        engine.updatePreview(params: _params),
        throwsA(
          isA<PreviewSupersededException>().having(
            (error) => error.revision,
            'revision',
            greaterThan(initial.revision),
          ),
        ),
      );
      final latest = await engine.updatePreview(k: 2);
      await obsolete;
      expect(latest.revision, initial.revision + 2);
      expect(latest.params.paperRadius, _params.paperRadius);
      expect(latest.k, 2);
      expect(latest.cleanTime, Duration.zero);
      final direct = cleanLineArt(photo, _width, _height, params: _params);
      expect(
        latest.zoneCount,
        buildZones(direct.ink, _width, _height, k: 2).zoneCount,
      );
      final page = await engine.commit();
      expect(page.zoneCount, latest.zoneCount);
      expect((await engine.snapshot()).k, 2);
    },
  );

  test('los toques concurrentes llegan en el orden enviado', () async {
    final engine = await _start();
    await engine.preview(_photo(), _width, _height);
    await engine.commit();
    final arrival = <int>[];
    await Future.wait([
      for (var i = 0; i < 5; i++)
        engine.tap(45, 48, _marker + i).then((result) {
          arrival.add(result.revision);
        }),
    ]);
    expect(arrival, [1, 2, 3, 4, 5]);
    final tile = (await engine.tiles([(x: 0, y: 0)])).single;
    final offset = (48 * tile.width + 45) * 4;
    expect(tile.rgba.sublist(offset, offset + 4), [210, 60, 139, 255]);
  });

  test(
    'el borrador restaura los píxeles y ambas pilas del historial',
    () async {
      final engine = await _start();
      await engine.preview(_photo(), _width, _height, params: _params, k: 2);
      final page = await engine.commit();
      await engine.tap(45, 48, _marker);
      await engine.tap(175, 172, _otherMarker);
      await engine.undo();
      final before = await engine.tiles(page.tiles);

      final original = await engine.snapshot();
      final bytes = original.toBytes();
      final snapshot = LineArtSnapshot.fromBytes(bytes);
      bytes.fillRange(0, bytes.length, 0);
      expect(snapshot.toBytes(), original.toBytes());
      expect(
        (snapshot.width, snapshot.height, snapshot.k),
        (_width, _height, 2),
      );
      expect(snapshot.params.paperRadius, _params.paperRadius);
      expect(snapshot.params.bradleyWindow, _params.bradleyWindow);
      expect(snapshot.params.bradleyT, _params.bradleyT);
      expect(snapshot.params.minSpeck, _params.minSpeck);
      expect(snapshot.params.darkSpeckLuma, _params.darkSpeckLuma);
      expect(snapshot.params.solidInkPercent, _params.solidInkPercent);
      expect(snapshot.params.k, _params.k);
      expect(snapshot.paintState, original.paintState);

      final restored = await LineArtEngine.restoreFromBytes(original.toBytes());
      addTearDown(restored.dispose);
      expect(restored.page!.zoneCount, page.zoneCount);
      _sameTiles(await restored.tiles(restored.page!.tiles), before);
      final operations = <Future<PaintResult> Function(LineArtEngine)>[
        (engine) => engine.redo(),
        (engine) => engine.undo(),
        (engine) => engine.undo(),
      ];
      for (final operation in operations) {
        final expected = await operation(engine);
        final actual = await operation(restored);
        expect(actual.zone, isNotNull);
        expect(actual.zone, expected.zone);
        expect(actual.revision, expected.revision);
        _sameTiles(actual.tiles, expected.tiles);
      }
    },
  );

  test('el lector rechaza campos adicionales en todos los niveles', () async {
    final bytes = (await _snapshot()).toBytes();
    final photo = base64Encode(Uint8List(256 * 1024));
    for (final extra in [
      {'photo': photo},
      {
        'params': {
          ..._metadata(bytes)['params']! as Map<String, Object?>,
          'photo': photo,
        },
      },
      {
        'paint': {
          ..._metadata(bytes)['paint']! as Map<String, Object?>,
          'photo': photo,
        },
      },
      {
        'paint': {
          ..._metadata(bytes)['paint']! as Map<String, Object?>,
          'colors': {'photo': photo},
        },
      },
    ]) {
      final draft = _withSections(
        bytes,
        metadata: {..._metadata(bytes), ...extra},
      );
      expect(() => LineArtSnapshot.fromBytes(draft), throwsFormatException);
    }
    final oversized = _withSections(
      bytes,
      metadata: {
        ..._metadata(bytes),
        'photo': base64Encode(Uint8List(1024 * 1024)),
      },
    );
    expect(
      () => LineArtSnapshot.fromBytes(oversized),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'Oversized snapshot metadata.',
        ),
      ),
    );
  });

  test(
    'la ida y vuelta solo codifica los datos validados del esquema',
    () async {
      final snapshot = await _snapshot();
      final original = snapshot.toBytes();
      final gray = ZLibCodec().decode(snapshot.compressedGray);
      final draft = _withSections(
        original,
        gray: ZLibCodec(level: 0).encode(gray),
      );
      expect(draft, isNot(orderedEquals(original)));
      final reencoded = LineArtSnapshot.fromBytes(draft).toBytes();
      expect(reencoded, orderedEquals(original));
      final fields = _metadata(reencoded);
      expect(
        fields.keys,
        unorderedEquals(['width', 'height', 'k', 'zones', 'params', 'paint']),
      );
      expect(
        (fields['params']! as Map).keys,
        unorderedEquals([
          'paperRadius',
          'bradleyWindow',
          'bradleyT',
          'minSpeck',
          'darkSpeckLuma',
          'solidInkPercent',
          'k',
        ]),
      );
      expect(
        (fields['paint']! as Map).keys,
        unorderedEquals(['colors', 'undo', 'redo', 'revision']),
      );
      final restored = await LineArtEngine.restore(
        LineArtSnapshot.fromBytes(draft),
      );
      addTearDown(restored.dispose);
      expect(restored.page!.zoneCount, fields['zones']);
    },
  );

  Matcher formatMessage(String message) => throwsA(
    isA<FormatException>().having((e) => e.message, 'message', message),
  );

  test('el recuento de zonas declarado se contrasta al restaurar y al '
      'reexportar', () async {
    final bytes = (await _snapshot()).toBytes();
    final metadata = _metadata(bytes);
    final zones = metadata['zones']! as int;
    for (final declared in [zones + 1, zones - 1]) {
      final draft = _withSections(
        bytes,
        metadata: {...metadata, 'zones': declared},
      );
      final snapshot = LineArtSnapshot.fromBytes(draft);
      expect(snapshot.width, _width);
      const message = 'Snapshot zone count does not match the mask.';
      expect(snapshot.toBytes, formatMessage(message));
      await expectLater(
        LineArtEngine.restoreFromBytes(draft),
        formatMessage(message),
      );
    }
  });

  test('con CRC válido el worker rechaza pintura fuera de la página', () async {
    final bytes = (await _snapshot()).toBytes();
    final metadata = _metadata(bytes);
    final zones = metadata['zones']! as int;
    final paint = metadata['paint']! as Map<String, Object?>;
    final draft = _withSections(
      bytes,
      metadata: {
        ...metadata,
        'paint': {
          ...paint,
          'colors': {'${zones + 1}': _marker},
        },
      },
    );
    const message = 'Paint refers to a zone outside the page.';
    expect(() => LineArtSnapshot.fromBytes(draft), formatMessage(message));
    await expectLater(
      LineArtEngine.restoreFromBytes(draft),
      formatMessage(message),
    );
  });

  test('el lector limita el borrador a 2048 por 2048 píxeles', () async {
    final bytes = (await _snapshot()).toBytes();
    Uint8List draft(int height) => _withSections(
      bytes,
      metadata: {..._metadata(bytes), 'width': 2048, 'height': height},
    );
    expect(LineArtSnapshot.fromBytes(draft(2048)).height, 2048);
    final oversized = draft(2049);
    expect(() => LineArtSnapshot.fromBytes(oversized), throwsFormatException);
    await expectLater(
      LineArtEngine.restoreFromBytes(oversized),
      throwsFormatException,
    );
  });

  test(
    'una página de 2048 por 2048 supera todo el recorrido del motor',
    () async {
      const int side = 2048;
      final engine = await _start();
      final rgba = Uint8List(side * (side + 1) * 4);
      await expectLater(
        engine.preview(rgba, side, side + 1),
        throwsArgumentError,
      );

      rgba.fillRange(0, side * side * 4, 255);
      await engine.preview(
        Uint8List.sublistView(rgba, 0, side * side * 4),
        side,
        side,
      );
      final page = await engine.commit();
      expect((page.width, page.height), (side, side));
      final snapshot = await engine.snapshot();
      final restored = await LineArtEngine.restoreFromBytes(snapshot.toBytes());
      addTearDown(restored.dispose);
      expect((restored.page!.width, restored.page!.height), (side, side));
      final tile = (await restored.tiles([(x: 7, y: 7)])).single;
      expect(tile.rgba.sublist(tile.rgba.length - 4), [255, 255, 255, 255]);
    },
  );

  test('una raíz JSON que no es un objeto se rechaza como formato', () async {
    final bytes = (await _snapshot()).toBytes();
    for (final text in ['"abc"', '"abc"  ', '[]', '"a":1']) {
      final draft = _withSections(bytes, metadataText: text);
      if (text == '"a":1') {
        // Not JSON at all: jsonDecode already refuses it.
        expect(() => LineArtSnapshot.fromBytes(draft), throwsFormatException);
        await expectLater(
          LineArtEngine.restoreFromBytes(draft),
          throwsFormatException,
        );
        continue;
      }
      const message = 'Invalid line-art snapshot metadata.';
      expect(
        () => LineArtSnapshot.fromBytes(draft),
        formatMessage(message),
        reason: text,
      );
      await expectLater(
        LineArtEngine.restoreFromBytes(draft),
        formatMessage(message),
        reason: text,
      );
    }
  });

  test('el lector rechaza claves JSON duplicadas en cualquier nivel', () async {
    final bytes = (await _snapshot()).toBytes();
    final metadata = _metadata(bytes);
    final paint = metadata['paint']! as Map<String, Object?>;
    final withPhoto = jsonEncode({
      ...metadata,
      'paint': {...paint, 'photo': base64Encode(Uint8List(1024))},
    });
    final text = jsonEncode(metadata);
    final width = metadata['width'];
    final drafts = {
      // The first `paint` carries an unknown field and the last one is valid,
      // so a last-wins decoder would accept it.
      'first member extra':
          '${withPhoto.substring(0, withPhoto.length - 1)},'
          '"paint":${jsonEncode(paint)}}',
      'top level': '{"width":1,${text.substring(1)}',
      'escaped key': '{"\\u0077idth":1,${text.substring(1)}',
      'nested params': text.replaceFirst('"params":{', '"params":{"k":0,'),
      'nested paint': text.replaceFirst('"paint":{', '"paint":{"undo":[],'),
      'spaced': text.replaceFirst('"width":', '"width" : $width ,"width" :'),
    };
    for (final MapEntry(key: name, value: json) in drafts.entries) {
      expect(() => jsonDecode(json), returnsNormally, reason: name);
      final draft = _withSections(bytes, metadataText: json);
      expect(
        () => LineArtSnapshot.fromBytes(draft),
        formatMessage('Duplicate snapshot metadata key.'),
        reason: name,
      );
    }
    final clean = _withSections(bytes, metadataText: text);
    expect(LineArtSnapshot.fromBytes(clean).width, _width);
  });

  test(
    'con CRC válido se validan zlib, tamaño y coherencia de las imágenes',
    () async {
      final snapshot = await _snapshot();
      final bytes = snapshot.toBytes();
      final codec = ZLibCodec();
      const pixels = _width * _height;
      const maskLength = (pixels + 7) ~/ 8;
      final packed = Uint8List.fromList(codec.decode(snapshot.compressedMask));
      final gray = Uint8List.fromList(codec.decode(snapshot.compressedGray));
      expect(pixels % 8, isNonZero);
      final badPadding = Uint8List.fromList(packed)..last |= 0x80;
      const notZlib = [0, 1, 2, 3, 4];
      final zlibError = _zlibError(notZlib);
      final cases = <String, (Uint8List, String)>{
        'gray is not zlib': (_withSections(bytes, gray: notZlib), zlibError),
        'gray too short': (
          _withSections(
            bytes,
            gray: codec.encode(Uint8List.sublistView(gray, 0, pixels - 1)),
          ),
          'Truncated snapshot grayscale image.',
        ),
        'gray too long': (
          _withSections(bytes, gray: codec.encode([...gray, 0])),
          'Oversized snapshot grayscale image.',
        ),
        'mask too short': (
          _withSections(
            bytes,
            mask: codec.encode(
              Uint8List.sublistView(packed, 0, maskLength - 1),
            ),
          ),
          'Truncated snapshot mask image.',
        ),
        'mask too long': (
          _withSections(bytes, mask: codec.encode([...packed, 0])),
          'Oversized snapshot mask image.',
        ),
        'mask padding': (
          _withSections(bytes, mask: codec.encode(badPadding)),
          'Invalid snapshot mask padding.',
        ),
        // A blank mask has the right size and padding; only the cross-check
        // against the grayscale (and not the zone count) can reject it.
        'mask does not match gray': (
          _withSections(bytes, mask: codec.encode(Uint8List(maskLength))),
          'Snapshot mask does not match grayscale.',
        ),
      };
      for (final MapEntry(key: name, value: (draft, message))
          in cases.entries) {
        expect(LineArtSnapshot.fromBytes(draft).width, _width, reason: name);
        final matcher = formatMessage(message);
        await expectLater(
          LineArtEngine.restoreFromBytes(draft),
          matcher,
          reason: name,
        );
        expect(LineArtSnapshot.fromBytes(draft).toBytes, matcher, reason: name);
      }
    },
  );

  test('una bomba zlib se corta antes de llegar al checksum interno', () async {
    final bytes = (await _snapshot()).toBytes();
    final bomb = ZLibCodec().encode(Uint8List(16 * 1024 * 1024));
    final brokenChecksum = [...bomb]..[bomb.length - 1] ^= 1;
    for (final gray in [bomb, brokenChecksum]) {
      final draft = _withSections(bytes, gray: gray);
      expect(LineArtSnapshot.fromBytes(draft).width, _width);
      await expectLater(
        LineArtEngine.restoreFromBytes(draft),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Oversized snapshot grayscale image.',
          ),
        ),
      );
    }
  });

  test(
    'el borrador exige confirmar y solo codifica gris, máscara y pintura',
    () async {
      final engine = await _start();
      final photo = _photo();
      await engine.preview(photo, _width, _height);
      await expectLater(
        engine.snapshot(),
        throwsA(isA<LineArtEngineException>()),
      );
      expect(engine.isClosed, isFalse);
      await engine.commit();
      final snapshot = await engine.snapshot();
      final bytes = snapshot.toBytes();
      for (final buffer in [
        bytes,
        snapshot.compressedGray,
        snapshot.compressedMask,
      ]) {
        expect(buffer.length, isNot(photo.length));
        expect(buffer.buffer.lengthInBytes, isNot(photo.length));
      }
      expect(bytes.length, lessThan(photo.length ~/ 20));
      final codec = ZLibCodec();
      final gray = codec.decode(snapshot.compressedGray);
      final packed = codec.decode(snapshot.compressedMask);
      final direct = cleanLineArt(photo, _width, _height);
      expect(gray, orderedEquals(direct.gray));
      expect(packed.length, (_width * _height + 7) ~/ 8);
      expect([
        for (var i = 0; i < direct.ink.length; i++)
          packed[i >> 3] >> (i & 7) & 1,
      ], orderedEquals(direct.ink));
      expect(
        snapshot.paintState.keys,
        unorderedEquals(['colors', 'undo', 'redo', 'revision']),
      );
    },
  );

  test(
    'bytes corruptos, truncados o de otra versión dan FormatException',
    () async {
      final engine = await _start();
      await engine.preview(_photo(), _width, _height);
      await engine.commit();
      final snapshot = await engine.snapshot();
      final corrupt = snapshot.toBytes();
      corrupt[corrupt.length - 1] ^= 1;
      final wrongVersion = snapshot.toBytes();
      ByteData.sublistView(wrongVersion).setUint32(4, 3);
      final badLength = snapshot.toBytes();
      ByteData.sublistView(badLength).setUint32(8, 0xffffffff);
      final wrongMagic = snapshot.toBytes()..[0] = 0;
      final bytes = snapshot.toBytes();
      for (final invalid in [
        Uint8List(0),
        corrupt,
        wrongVersion,
        badLength,
        wrongMagic,
        Uint8List.sublistView(bytes, 0, bytes.length - 1),
        Uint8List(bytes.length + 1)..setAll(0, bytes),
      ]) {
        expect(() => LineArtSnapshot.fromBytes(invalid), throwsFormatException);
      }
    },
  );

  test('dispose falla las peticiones pendientes y cierra el motor', () async {
    final engine = await _start();
    final preview = expectLater(
      engine.preview(_photo(), _width, _height),
      throwsA(isA<LineArtEngineException>()),
    );
    final commit = expectLater(
      engine.commit(),
      throwsA(isA<LineArtEngineException>()),
    );
    final dispose = engine.dispose();
    expect(engine.isClosed, isTrue);
    await Future.wait([preview, commit, dispose, engine.dispose()]);
    await expectLater(engine.undo(), throwsA(isA<LineArtEngineException>()));
  });

  test('una muerte inesperada falla todas las peticiones en vuelo', () async {
    final engine = await _start();
    final typedError = throwsA(isA<LineArtEngineException>());
    final crash = expectLater(engine.debugCrashWorker(), typedError);
    final preview = expectLater(
      engine.preview(_photo(), _width, _height),
      typedError,
    );
    final commit = expectLater(engine.commit(), typedError);
    expect(engine.isClosed, isFalse);

    await Future.wait([crash, preview, commit]);
    expect(engine.isClosed, isTrue);
    await expectLater(engine.undo(), typedError);
    await engine.dispose();
  });
}
