import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/set_sharing/base45.dart';
import 'package:ink_lab/core/set_sharing/set_file_format.dart';
import 'package:ink_lab/core/set_sharing/set_qr_payload.dart';
import 'package:ink_lab/core/set_sharing/shared_set.dart';

void main() {
  test('RFC 9285 Base45 vectors and strict rejection', () {
    const Map<String, String> vectors = {
      '': '',
      'AB': 'BB8',
      'Hello!!': '%69 VD92EX0',
      'base-45': 'UJCLQE7W581',
      'ietf!': 'QED8WEX0',
    };
    for (final entry in vectors.entries) {
      expect(encodeBase45(utf8.encode(entry.key)), entry.value);
      expect(utf8.decode(decodeBase45(entry.value)), entry.key);
    }
    for (final String text in [
      '0',
      '0000',
      'bb8',
      'BB\n',
      '00 ',
      ':::',
      '::',
      '0é',
    ]) {
      expect(() => decodeBase45(text), throwsFormatException, reason: text);
    }
    expect(decodeBase45('0/0'), [7, 143]);
    expect(getCrc32(utf8.encode('123456789')), 0xcbf43926);
  });

  test('Base45 accepts the maximum pair and triplet values only', () {
    expect(encodeBase45(Uint8List.fromList([255])), 'U5');
    expect(decodeBase45('U5'), [255]);
    expect(() => decodeBase45('V5'), throwsFormatException);
    expect(encodeBase45(Uint8List.fromList([255, 255])), 'FGW');
    expect(decodeBase45('FGW'), [255, 255]);
    expect(() => decodeBase45('GGW'), throwsFormatException);
  });

  for (final int count in [1, 2, 8]) {
    test('independent golden vector for $count QR parts', () {
      final Map<String, Object?> fixture = _fixture(count);
      final SharedSet expected = decodeSetFile(
        utf8.encode(jsonEncode(fixture['expected'])),
      );
      final Uint8List body = base64Decode(fixture['body']! as String);
      final Uint8List compressed = base64Decode(
        fixture['compressed']! as String,
      );
      final List<String> parts = (fixture['parts']! as List<Object?>)
          .cast<String>();
      final String shareId = fixture['shareId']! as String;
      final SetQrExport encoded = encodeSetQr(expected, shareId: shareId);
      // Valid level-9 output can differ between zlib implementations.
      final List<int> runtimeStream = ZLibCodec(
        raw: true,
        level: 9,
      ).encode(body);
      expect(encodeSetQrBody(expected), body);
      expect(encodeSetFile(decodeSetQrBody(body)), encodeSetFile(expected));
      expect(encoded.cardCount, count);
      expect(encoded.compressedBytes, runtimeStream.length);
      expect(encoded.parts, _parts(runtimeStream, shareId: shareId));
      expect(
        encodeSetFile(decodeSetQr(encoded.parts)),
        encodeSetFile(expected),
      );
      expect(parts.map((part) => decodeSetQrPart(part).text), parts);
      expect(_chunkBytes(parts).expand((bytes) => bytes), compressed);
      expect(
        decodeSetQrPart(parts.first).group.crc32
            .toRadixString(16)
            .padLeft(8, '0')
            .toUpperCase(),
        fixture['crc'],
      );
      expect(
        encodeSetFile(decodeSetQr(parts.reversed)),
        encodeSetFile(expected),
      );
      expect(
        encodeSetFile(decodeSetQr([...parts, parts.first])),
        encodeSetFile(expected),
      );
      final List<int> lengths = _chunkBytes(parts)
          .map((part) => part.length)
          .toList();
      final int balanced = (compressed.length + count - 1) ~/ count;
      expect(lengths.take(count - 1), List<int>.filled(count - 1, balanced));
      expect(lengths.last, compressed.length - (count - 1) * balanced);
    });
  }

  test('strict body counts, versions, flags, codes, lengths and UTF-8', () {
    // version, name length, name, count, flags, code length, code, name...
    final List<int> body = [1, 1, 88, 1, 0, 1, 65];
    expect(decodeSetQrBody(Uint8List.fromList(body)).markers.single.code, 'A');
    void refuse(List<int> data, String field) {
      expect(
        () => decodeSetQrBody(Uint8List.fromList(data)),
        throwsA(_failure(field)),
      );
    }

    expect(
      () => decodeSetQrBody(Uint8List.fromList([0])),
      throwsA(_failure('version').having((e) => e.newerVersion, 'version', 0)),
    );
    refuse([1, 0x81, 0, ...body.skip(2)], 'name');
    refuse([1, 0x80, 0x80, 0x80, 1], 'name');
    refuse([1, 0], 'name');
    refuse([1, 0xa1, 1], 'name');
    refuse([1, 1, 0xff, ...body.skip(3)], 'name');
    refuse([1, 1, 10, ...body.skip(3)], 'name');
    refuse([1, 1, 88, 0], 'markers');
    refuse([1, 1, 88, 0xf5, 3], 'markers');
    for (final int flag in [2, 8, 128, 255]) {
      refuse([...body.take(4), flag, ...body.skip(5)], 'markers[0].flags');
    }
    for (final int length in [0, 13, 0x11, 0xff]) {
      refuse([...body.take(5), length, 65], 'markers[0].code');
    }
    for (final int code in [97, 45, 0xff]) {
      refuse([...body.take(6), code], 'markers[0].code');
    }
    refuse([...body.take(3), 2, 0, 0, 1, 65, 0x20], 'markers[1].code');
    refuse([...body.take(3), 2, 0, 0, 1, 65, 0x10], 'markers[1].code');
    refuse([...body.take(4), 3, 1, 65, 1, 2, 3], 'markers[0].blender');
    refuse([...body.take(4), 4, 1, 65, 0], 'markers[0].name');
    refuse([...body.take(4), 4, 1, 65, 1, 0xff], 'markers[0].name');
    refuse([...body.take(4), 4, 1, 65, 2, 65], 'markers[0].name');
    refuse([...body, 0], 'body');
  });

  test('refuses whitespace-only and untrimmed QR set names', () {
    for (final String name in ['   ', ' X ', ' X', 'X ']) {
      final List<int> nameBytes = utf8.encode(name);
      final Uint8List body = Uint8List.fromList([
        1,
        nameBytes.length,
        ...nameBytes,
        1,
        0,
        1,
        65,
      ]);
      expect(() => decodeSetQrBody(body), throwsA(_failure('name')));
      final List<String> parts = _parts(ZLibCodec(raw: true).encode(body));
      expect(() => decodeSetQr(parts), throwsA(_failure('name')));
    }
  });

  test('uses the maximum valid Unicode scalars and marker count', () {
    final SharedSet set = SharedSet(
      name: '🎨' * 40,
      markers: [
        for (int i = 0; i < 500; i++)
          SharedMarker(
            code: 'COLOR-${i.toString().padLeft(6, '0')}',
            name: '🎨' * 40,
            hex: '123456',
          ),
      ],
    );
    final Uint8List body = encodeSetQrBody(set);
    expect(body.length, lessThan(setQrMaxInflatedBytes));
    expect(encodeSetFile(decodeSetQrBody(body)), encodeSetFile(set));
    expect(
      encodeSetFile(decodeSetQr(encodeSetQr(set).parts)),
      encodeSetFile(set),
    );
  });

  test('first five slashes only, version, range, case and LEN', () {
    final SetQrPart part = decodeSetQrPart('ILS1/12/K3X9QZ/9F1C22AB/3/0/0');
    expect(part.number, 1);
    expect(part.group, (shareId: 'K3X9QZ', count: 2, crc32: 0x9f1c22ab));
    expect(part.text, 'ILS1/12/K3X9QZ/9F1C22AB/3/0/0');
    expect(
      () => decodeSetQrPart('ILS3/12/K3X9QZ/9F1C22AB/3/0/0'),
      throwsA(_failure('header').having((e) => e.newerVersion, 'version', 3)),
    );
    for (final (String text, String field) in [
      ('ils1/12/K3X9QZ/9F1C22AB/3/0/0', 'header'),
      ('ILS0/12/K3X9QZ/9F1C22AB/3/0/0', 'header'),
      ('ILS1/02/K3X9QZ/9F1C22AB/3/0/0', 'part'),
      ('ILS1/21/K3X9QZ/9F1C22AB/3/0/0', 'part'),
      ('ILS1/19/K3X9QZ/9F1C22AB/3/0/0', 'part'),
      ('ILS1/12/k3X9QZ/9F1C22AB/3/0/0', 'shareId'),
      ('ILS1/12/K3X9QZ/9F1c22AB/3/0/0', 'crc32'),
      ('ILS1/12/K3X9QZ/9F1C22AB/4/0/0', 'length'),
      ('ILS1/12/K3X9QZ/9F1C22AB/03/0/0', 'length'),
      ('ILS1/12/K3X9QZ/9F1C22AB/0/', 'length'),
      ('ILS1/12/K3X9QZ/9F1C22AB/3/00 ', 'chunk'),
      ('ILS1/12/K3X9QZ/9F1C22AB/1/0', 'chunk'),
    ]) {
      expect(
        () => decodeSetQrPart(text),
        throwsA(_failure(field)),
        reason: text,
      );
    }
  });

  test('preserves leading zeroes in a QR part checksum', () {
    const String part = 'ILS1/11/ZERO00/0000000A/2/00';
    expect(decodeSetQrPart(part).text, part);
  });

  test('reports multi-digit future QR header versions', () {
    for (final int version in [10, 123]) {
      expect(
        () => decodeSetQrPart('ILS$version/future-header'),
        throwsA(
          _failure('header').having((e) => e.newerVersion, 'version', version),
        ),
      );
    }
    expect(
      () => decodeSetQrPart('ILS99999999999999999999/future-header'),
      throwsA(
        _failure('header')
            .having((e) => e.newerVersion, 'version', greaterThan(1)),
      ),
    );
    for (final String header in ['ILS01/', 'ILS+10/', 'ILS10X/']) {
      expect(
        () => decodeSetQrPart(header),
        throwsA(
          _failure('header').having((e) => e.newerVersion, 'version', isNull),
        ),
      );
    }
  });

  test(
    'all card counts balance within the QR budget, including the last part',
    () {
      final Random random = Random(783);
      final List<SharedMarker> rows = [
        for (int i = 0; i < 500; i++)
          SharedMarker(
            code: 'A$i',
            hex: random.nextInt(0x1000000).toRadixString(16).padLeft(6, '0'),
            name: String.fromCharCodes(
              List.generate(40, (_) => 0x4e00 + random.nextInt(1000)),
            ),
          ),
      ];
      int offset = 1;
      SetQrExport encodePrefix() => encodeSetQr(
        SharedSet(name: 'Random', markers: rows.take(offset)),
        shareId: 'RANDOM',
      );
      for (int count = 1; count <= setQrMaxParts + 1; count++) {
        SetQrExport encoded = encodePrefix();
        while (encoded.cardCount < count && offset < rows.length - 4) {
          offset += 4;
          encoded = encodePrefix();
        }
        expect(encoded.cardCount, count);
        if (count > setQrMaxParts) {
          expect(encoded.parts, isEmpty);
          expect(encoded.fits, isFalse);
        } else {
          expect(encoded.fits, isTrue);
          expect(encoded.parts, hasLength(count));
          expect(encoded.parts.every((part) => part.length <= 1994), isTrue);
          final List<int> lengths = _chunkBytes(encoded.parts)
              .map((part) => part.length)
              .toList();
          expect(lengths.first, lessThanOrEqualTo(setQrPartBytes));
          expect(lengths.take(count - 1), everyElement(lengths.first));
          expect(lengths.last, lessThanOrEqualTo(lengths.first));
          expect(
            decodeSetQr(encoded.parts.reversed).markers,
            hasLength(offset),
          );
        }
      }
      final SharedSet set = SharedSet(name: 'Random', markers: rows);
      final SetQrExport noNames = encodeSetQr(set, includeNames: false);
      expect(noNames.fits, isTrue);
      expect(
        decodeSetQr(noNames.parts).markers.map((m) => m.name),
        everyElement(isEmpty),
      );
    },
  );

  test('missing, conflicting, mixed, unbalanced and bad-checksum parts', () {
    final List<String> parts = (_fixture(2)['parts']! as List<Object?>)
        .cast<String>();
    expect(() => decodeSetQr(parts.take(1)), throwsA(_failure('group')));
    expect(
      () => decodeSetQr([parts[0], parts[1].replaceFirst('GOLD02', 'OTHER2')]),
      throwsA(_failure('group')),
    );
    expect(
      () => decodeSetQr([parts[0], _different(parts[0]), parts[1]]),
      throwsA(_failure('part')),
    );
    expect(
      () => decodeSetQr([parts[0], _different(parts[1])]),
      throwsA(_failure('crc32')),
    );
    final Uint8List compressed = base64Decode(
      _fixture(2)['compressed']! as String,
    );
    expect(
      () => decodeSetQr(_parts(compressed, firstWidth: 1000)),
      throwsA(_failure('part')),
    );
  });

  test('rejects inflate bomb, incomplete final block, trailing bytes and extra streams', () {
    final Uint8List body = base64Decode(_fixture(1)['body']! as String);
    List<int> compressed(List<int> bytes, {int level = 9}) =>
        ZLibCodec(raw: true, level: level).encode(bytes);
    final List<int> stored = compressed(body, level: 0);
    final List<int> fixed = ZLibCodec(
      raw: true,
      strategy: ZLibOption.strategyFixed,
    ).encode(body);
    expect(decodeSetQr(_parts(stored)).name, 'Golden 🎨 1');
    expect(decodeSetQr(_parts(fixed)).name, 'Golden 🎨 1');
    expect(
      decodeSetQr(_parts([stored.first & 254, ...stored.skip(1), 3, 0])).name,
      'Golden 🎨 1',
    );
    for (final List<int> bytes in [
      compressed(Uint8List(setQrMaxInflatedBytes + 1)),
      stored.sublist(0, stored.length - 1),
      fixed.sublist(0, fixed.length - 1),
      [stored.first & 254, ...stored.skip(1)],
      [...stored, 0],
      [...stored, ...stored],
      ZLibCodec().encode(body),
      [0xff],
    ]) {
      expect(() => decodeSetQr(_parts(bytes)), throwsA(_failure('deflate')));
    }
  });

  test('rejects a multi-megabyte inflate bomb that fits in QR parts', () {
    final List<int> compressed = ZLibCodec(
      raw: true,
      level: 9,
    ).encode(Uint8List(4 * 1024 * 1024));
    final List<String> parts = _parts(compressed);
    expect(parts.length, inInclusiveRange(1, setQrMaxParts));
    expect(
      () => decodeSetQr(parts),
      throwsA(
        _failure('deflate').having(
          (e) => e.message,
          'message',
          'Inflated data exceeds the size limit',
        ),
      ),
    );
  });

  test('session reassembles mixed groups and ignores identical replays', () {
    final List<String> a = (_fixture(2)['parts']! as List<Object?>)
        .cast<String>();
    final List<String> b = a
        .map((part) => part.replaceFirst('GOLD02', 'SECOND'))
        .toList();
    final SetQrImportSession session = SetQrImportSession();
    final SetQrImageResult first = session.addImage([
      a[1],
      a[1],
      b[0],
      'unrelated',
    ]);
    expect(first.completed, isEmpty);
    expect(first.problems, hasLength(1));
    expect(session.pendingGroups.values, [
      [2],
      [1],
    ]);
    final SetQrImageResult second = session.addImage([a[0], a[0], b[1]]);
    expect(second.completed.keys.map((key) => key.shareId), [
      'GOLD02',
      'SECOND',
    ]);
    expect(second.problems, isEmpty);
    expect(session.pendingGroups, isEmpty);
    final SetQrImageResult replay = session.addImage(a);
    expect(replay.completed, isEmpty);
    expect(replay.problems, isEmpty);
  });

  test(
    'a conflicting duplicate refuses the whole group, even in one image',
    () {
      final List<String> parts = (_fixture(2)['parts']! as List<Object?>)
          .cast<String>();
      final SetQrImportSession session = SetQrImportSession();
      final SetQrImageResult result = session.addImage([
        ...parts,
        _different(parts.first),
      ]);
      expect(result.completed, isEmpty);
      expect(result.problems.single.field, 'part');
      expect(session.pendingGroups, isEmpty);
      expect(session.bufferedBytes, 0);
      final SetQrImageResult replay = session.addImage(parts);
      expect(replay.completed, isEmpty);
      expect(replay.problems, hasLength(parts.length));
      expect(
        replay.problems,
        everyElement(
          _failure('group')
              .having((e) => e.message, 'message', 'QR group already refused'),
        ),
      );
      expect(session.bufferedBytes, 0);
    },
  );

  test('session drops oldest pending groups for count, bytes and images', () {
    final SetQrImportSession session = SetQrImportSession();
    final List<String> part = (_fixture(2)['parts']! as List<Object?>)
        .cast<String>();
    final List<String> groups = [
      for (int i = 0; i < 9; i++) part.first.replaceFirst('GOLD02', 'GROUP$i'),
    ];
    final SetQrImageResult result = session.addImage(groups);
    expect(result.droppedGroups.single.shareId, 'GROUP0');
    expect(session.pendingGroups, hasLength(setQrMaxPendingGroups));
    final List<String> single = (_fixture(1)['parts']! as List<Object?>)
        .cast<String>();
    final SetQrImageResult complete = session.addImage(single);
    expect(complete.completed, hasLength(1));
    expect(complete.droppedGroups, isEmpty);
    expect(session.pendingGroups, hasLength(setQrMaxPendingGroups));
    for (int i = 2; i < setQrMaxImages; i++) {
      expect(session.addImage(const []).imageLimitReached, isFalse);
    }
    final SetQrImageResult over = session.addImage([part.first]);
    expect(over.imageLimitReached, isTrue);
    expect(over.droppedGroups.single.shareId, 'GROUP1');

    final SetQrImportSession buffered = SetQrImportSession();
    final List<String> eight = (_fixture(8)['parts']! as List<Object?>)
        .cast<String>();
    buffered.addImage(eight.take(7));
    buffered.addImage(
      eight.take(6).map((text) => text.replaceFirst('GOLD08', 'SECOND')),
    );
    expect(buffered.pendingGroups, hasLength(2));
    final SetQrImageResult overflow = buffered.addImage([
      eight[6].replaceFirst('GOLD08', 'SECOND'),
    ]);
    expect(overflow.droppedGroups.single.shareId, 'GOLD08');
    expect(buffered.bufferedBytes, lessThanOrEqualTo(setQrMaxBufferedBytes));
  });

  test(
    'fuzzes invalid bodies, QR strings and DEFLATE without unexpected errors',
    () {
      final Random random = Random(1703);
      for (int i = 0; i < 350; i++) {
        final Uint8List bytes = Uint8List.fromList(
          List<int>.generate(
            1 + random.nextInt(80),
            (_) => random.nextInt(256),
          ),
        );
        final String text = String.fromCharCodes(bytes);
        for (final void Function() read in <void Function()>[
          () => decodeSetQrBody(bytes),
          () => decodeSetQrPart(text),
          () => decodeSetQr(_parts(bytes)),
        ]) {
          try {
            read();
            fail('Unexpected valid fuzz input $i');
          } on SetSharingException {
            // A malformed input is refused through the codec's public error.
          }
        }
      }
    },
  );
}

Map<String, Object?> _fixture(int count) => jsonDecode(
  File('test/fixtures/set_sharing/qr_${count}_parts.json').readAsStringSync(),
) as Map<String, Object?>;

List<Uint8List> _chunkBytes(Iterable<String> parts) => [
  for (final String part in parts)
    decodeBase45(part.split('/').skip(5).join('/')),
];

List<String> _parts(
  List<int> compressed, {
  int? firstWidth,
  String shareId = 'TEST00',
}) {
  final String crc = getCrc32(compressed)
      .toRadixString(16)
      .padLeft(8, '0')
      .toUpperCase();
  final int count = (compressed.length + setQrPartBytes - 1) ~/ setQrPartBytes;
  final int width = firstWidth ?? (compressed.length + count - 1) ~/ count;
  return [
    for (int i = 0; i < count; i++)
      _wire(
        i + 1,
        count,
        shareId,
        crc,
        encodeBase45(
          Uint8List.fromList(
            compressed.sublist(
              i * width,
              min((i + 1) * width, compressed.length),
            ),
          ),
        ),
      ),
  ];
}

String _wire(int k, int n, String shareId, String crc, String chunk) =>
    'ILS1/$k$n/$shareId/$crc/${chunk.length}/$chunk';

String _different(String part) {
  final List<String> segments = part.split('/');
  final String chunk = segments.skip(5).join('/');
  final Uint8List bytes = decodeBase45(chunk);
  bytes[0] ^= 1;
  return '${segments.take(5).join('/')}/${encodeBase45(bytes)}';
}

TypeMatcher<SetSharingException> _failure(String field) =>
    isA<SetSharingException>().having((e) => e.field, 'field', field);
