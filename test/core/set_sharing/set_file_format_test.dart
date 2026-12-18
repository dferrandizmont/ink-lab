import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/custom_import_preview.dart';
import 'package:ink_lab/core/model/custom_marker.dart';
import 'package:ink_lab/core/set_sharing/set_file_format.dart';
import 'package:ink_lab/core/set_sharing/shared_set.dart';

void main() {
  test('exports only shared fields in order and uses the existing preview', () {
    final CustomCatalog catalog = CustomCatalog(
      revision: 1,
      sets: [
        CustomMarkerSet(
          id: 's00000001',
          name: 'Café',
          codes: const ['X1', 'A0', '0'],
          createdAtEpochMs: 42,
        ),
      ],
      markers: {
        'A0': CustomMarker(
          uid: 'aaaaaaaaaaaaa',
          code: 'A0',
          name: 'White',
          hex: 'ffffff',
          blender: true,
          source: CustomColorSource.chart,
          updatedAtEpochMs: 16,
        ),
        'X1': CustomMarker(
          uid: 'bbbbbbbbbbbbb',
          code: 'X1',
          ownPending: true,
          updatedAtEpochMs: 18,
        ),
        '0': CustomMarker(
          uid: 'ccccccccccccc',
          code: '0',
          hex: '000000',
          source: CustomColorSource.typed,
          updatedAtEpochMs: 17,
        ),
      },
    );
    final Uint8List bytes = encodeSetFile(
      SharedSet.fromCatalog(catalog, 's00000001'),
    );
    expect(jsonDecode(utf8.decode(bytes)), {
      'format': 'ink-lab-set',
      'version': 1,
      'name': 'Café',
      'markers': [
        {'code': 'X1'},
        {'code': 'A0', 'name': 'White', 'hex': 'ffffff', 'blender': true},
        {'code': '0', 'hex': '000000'},
      ],
    });
    final SharedSet decoded = decodeSetFile(bytes);
    expect(encodeSetFile(decoded), bytes);
    final CustomImportPreview preview = decoded.previewImport(
      CustomCatalog.empty,
      const CustomImportTarget.newSet('Café'),
      prefix: 'TEST-',
      ownNew: false,
    );
    expect(preview.rows.map((row) => row.code), [
      'TEST-X1',
      'TEST-A0',
      'TEST-0',
    ]);
    expect(preview.rows.map((row) => row.blender), [false, true, false]);
    expect(preview.ownNew, isFalse);
  });

  test('filename NFC, exclusions, mark reordering, Hangul and scalar cap', () {
    expect(
      setFileName('..  Cafe\u0301 / A: B?  .. '),
      'Café _ A_ B_.inklab-set.json',
    );
    expect(setFileName('\u0344'), '\u0308\u0301.inklab-set.json');
    expect(setFileName('A\u0315\u0300'), 'À\u0315.inklab-set.json');
    expect(setFileName('\u1100\u1161\u11a8'), '각.inklab-set.json');
    expect(setFileName(' . . '), 'inklab-set.inklab-set.json');
    expect(
      setFileName('/\\:*?"<>|\u0000\u0085'),
      '${'_' * 11}.inklab-set.json',
    );
    expect(setFileName('🎨' * 61), '${'🎨' * 60}.inklab-set.json');
    expect(setFileMimeType, 'application/json');
  });

  test(
    'sanitizes ASCII filenames and trims edges exposed by the scalar cap',
    () {
      expect(setFileName('..  Ohuhu / A?  .. '), 'Ohuhu _ A_.inklab-set.json');
      final String prefix = 'a' * 59;
      expect(setFileName('$prefix  b'), '$prefix.inklab-set.json');
      expect(setFileName('$prefix.b'), '$prefix.inklab-set.json');
    },
  );

  test(
    'checks the byte limit before reading and checks the actual bytes again',
    () async {
      bool called = false;
      await expectLater(
        readSetFile(setFileMaxBytes + 1, () async {
          called = true;
          return Uint8List(0);
        }),
        throwsA(_failure('size')),
      );
      expect(called, isFalse);
      await expectLater(
        readSetFile(1, () async => Uint8List(setFileMaxBytes + 1)),
        throwsA(_failure('size')),
      );
      final Uint8List bytes = _doc();
      final Uint8List boundary = Uint8List(setFileMaxBytes)
        ..fillRange(0, setFileMaxBytes, 32);
      boundary.setRange(0, bytes.length, bytes);
      expect(
        (await readSetFile(boundary.length, () async => boundary)).name,
        'X',
      );
    },
  );

  test('refuses malformed input and names the offending field', () {
    final Map<String, Uint8List> invalid = {
      'document': utf8.encode('[]'),
      'format': _doc({'format': 'different'}),
      'version': _doc({'version': 0}),
      'name': _doc({'name': '🎨' * 41}),
      'private': _doc({'private': false}),
      'markers': _doc({'markers': []}),
      'markers[0]': _rows([null]),
      'markers[0].uid': _rows([
        {'code': 'A1', 'uid': 'private'},
      ]),
      'markers[0].code': _rows([
        {'code': 'a1'},
      ]),
      'markers[0].name': _rows([
        {'code': 'A1', 'name': 'Multi\nline'},
      ]),
      'markers[0].hex': _rows([
        {'code': 'A1', 'hex': 'FFFFFF'},
      ]),
      'markers[0].blender': _rows([
        {'code': 'A1', 'blender': true},
      ]),
      'markers[1].code': _rows([
        {'code': 'A-1'},
        {'code': 'A1'},
      ]),
    };
    for (final entry in invalid.entries) {
      expect(() => decodeSetFile(entry.value), throwsA(_failure(entry.key)));
    }
    for (final Object? hex in [null, 123, '#ffffff', 'abc', 'gggggg']) {
      expect(
        () => decodeSetFile(
          _rows([
            {'code': 'A1', 'hex': hex},
          ]),
        ),
        throwsA(_failure('markers[0].hex')),
      );
    }
    for (final String name in ['\u0000', '\u2028', '', 'A\nB']) {
      expect(
        () => decodeSetFile(_doc({'name': name})),
        throwsA(_failure('name')),
      );
    }
    expect(
      () => decodeSetFile(
        _rows([
          {'code': '006'},
          {'code': '6'},
        ]),
      ),
      throwsA(_failure('markers[1].code')),
    );
    expect(
      () => decodeSetFile(
        _rows([
          {'code': 'A1'},
          {'code': 'A1'},
        ]),
      ),
      throwsA(_failure('markers[1].code')),
    );
    expect(
      () => decodeSetFile(
        _rows(List.filled(customMaxMarkersPerSet + 1, {'code': 'A1'})),
      ),
      throwsA(_failure('markers')),
    );
    expect(
      () => decodeSetFile(Uint8List.fromList([0xc3, 0x28])),
      throwsA(_failure('document')),
    );
    expect(
      () => decodeSetFile(utf8.encode('{')),
      throwsA(_failure('document')),
    );
    expect(
      () => decodeSetFile(
        utf8.encode(
          r'{"format":"ink-lab-set","version":1,"name":"X","markers":[{"code":"A1","name":"\ud800"}]}',
        ),
      ),
      throwsA(_failure('markers[0].name')),
    );
    expect(
      () => SharedSet(name: 'X', markers: const []),
      throwsA(_failure('markers')),
    );
  });

  test('refuses whitespace-only and untrimmed set names', () {
    for (final String name in ['   ', ' X ', 'X ', ' X']) {
      expect(
        () => decodeSetFile(_doc({'name': name})),
        throwsA(_failure('name')),
      );
      expect(
        () => SharedSet(
          name: name,
          markers: const [SharedMarker(code: 'A1')],
        ),
        throwsA(_failure('name')),
      );
    }
  });

  test('refuses a blender with a non-white colour', () {
    expect(
      () => decodeSetFile(
        _rows([
          {'code': 'A1', 'blender': true, 'hex': '123456'},
        ]),
      ),
      throwsA(_failure('markers[0].blender')),
    );
  });

  test('checks format and version before applying the v1 root schema', () {
    final Uint8List future = utf8.encode(
      '{"format":"ink-lab-set","version":2,"newField":true}',
    );
    expect(
      () => decodeSetFile(future),
      throwsA(_failure('version').having((e) => e.newerVersion, 'version', 2)),
    );
    expect(
      () => decodeSetFile(
        _doc({'format': 'different', 'version': 2, 'newField': true}),
      ),
      throwsA(_failure('format')),
    );
    expect(
      () => decodeSetFile(_doc({'version': 1, 'newField': true})),
      throwsA(_failure('newField')),
    );
  });

  test(
    'required keys and exact types, with a separate newer-version error',
    () {
      for (final String field in ['format', 'version', 'name', 'markers']) {
        expect(
          () =>
              decodeSetFile(utf8.encode(jsonEncode(_object()..remove(field)))),
          throwsA(_failure(field)),
        );
      }
      expect(
        () => decodeSetFile(
          _rows([
            {'name': 'X'},
          ]),
        ),
        throwsA(_failure('markers[0].code')),
      );
      expect(
        () => decodeSetFile(_doc({'version': 1.0})),
        throwsA(_failure('version')),
      );
      expect(
        () => decodeSetFile(
          _rows([
            {'code': 'A1', 'blender': 'true'},
          ]),
        ),
        throwsA(_failure('markers[0].blender')),
      );
      expect(
        () => decodeSetFile(_doc({'version': 2})),
        throwsA(
          _failure('version').having((e) => e.newerVersion, 'newerVersion', 2),
        ),
      );
    },
  );
}

Map<String, Object?> _object() => {
  'format': 'ink-lab-set',
  'version': 1,
  'name': 'X',
  'markers': [
    {'code': 'A1'},
  ],
};

Uint8List _doc([Map<String, Object?> fields = const {}]) =>
    utf8.encode(jsonEncode({..._object(), ...fields}));

Uint8List _rows(List<Object?> rows) => _doc({'markers': rows});

TypeMatcher<SetSharingException> _failure(String field) =>
    isA<SetSharingException>().having((e) => e.field, 'field', field);
