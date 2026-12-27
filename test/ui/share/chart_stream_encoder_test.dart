import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/share/image_pdf.dart';
import 'package:ink_lab/ui/share/opaque_image_encoder.dart';

import '../../support/fake_share_sink.dart';

Uint8List _pixels(int width, int height) {
  final Random random = Random(width);
  return Uint8List.fromList(<int>[
    for (int i = 0; i < width * height; i++) ...<int>[
      random.nextInt(256),
      random.nextInt(256),
      random.nextInt(256),
      255,
    ],
  ]);
}

Future<Uint8List> _page(
  OpaqueEncoderSession session,
  OpaqueFormat format,
  int width,
  int height,
  int stripHeight,
  Uint8List rgba,
) async {
  await session.beginPage(width: width, height: height, format: format);
  for (int y = 0; y < height; y += stripHeight) {
    final int rows = min(stripHeight, height - y);
    await session.addStrip(
      firstRow: y,
      rows: rows,
      rgba: Uint8List.sublistView(rgba, y * width * 4, (y + rows) * width * 4),
    );
  }
  return session.finishPage();
}

int _crc32(Uint8List bytes) {
  int crc = 0xffffffff;
  for (final int byte in bytes) {
    crc ^= byte;
    for (int bit = 0; bit < 8; bit++) {
      crc = (crc >> 1) ^ ((crc & 1) * 0xedb88320);
    }
  }
  return crc ^ 0xffffffff;
}

void _checkPng(Uint8List png, Uint8List rgba, int width, int height) {
  expect(png.sublist(0, 8), <int>[137, 80, 78, 71, 13, 10, 26, 10]);
  final ByteData bytes = ByteData.sublistView(png);
  final BytesBuilder compressed = BytesBuilder();
  final List<String> types = <String>[];
  for (int at = 8; at < png.length;) {
    final int length = bytes.getUint32(at);
    final int end = at + 8 + length;
    final String type = ascii.decode(png.sublist(at + 4, at + 8));
    types.add(type);
    expect(
      _crc32(Uint8List.sublistView(png, at + 4, end)),
      bytes.getUint32(end),
    );
    switch (type) {
      case 'IHDR':
        expect(length, 13);
        expect(bytes.getUint32(at + 8), width);
        expect(bytes.getUint32(at + 12), height);
        expect(png.sublist(at + 16, end), <int>[8, 2, 0, 0, 0]);
      case 'IDAT':
        expect(length, inInclusiveRange(1, 64 * 1024));
        compressed.add(Uint8List.sublistView(png, at + 8, end));
      case 'IEND':
        expect(length, 0);
    }
    at = end + 4;
  }
  expect(types.first, 'IHDR');
  expect(types.last, 'IEND');
  expect(types.sublist(1, types.length - 1), everyElement('IDAT'));
  expect(types.where((String type) => type == 'IDAT').length, greaterThan(1));
  final List<int> filtered = zlib.decode(compressed.takeBytes());
  expect(filtered.length, (width * 3 + 1) * height);
  final Uint8List expected = Uint8List(filtered.length);
  for (int y = 0, src = 0, dst = 0; y < height; y++) {
    expected[dst++] = 2;
    for (int x = 0; x < width; x++, src += 4) {
      for (int c = 0; c < 3; c++) {
        expected[dst++] =
            (rgba[src + c] - (y == 0 ? 0 : rgba[src + c - width * 4])) & 255;
      }
    }
  }
  expect(filtered, expected);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'desktop benchmark PDF stream and assembly',
    () async {
      const int width = 4096, height = 2896, stripRows = 128;
      final Uint8List strip = _pixels(width, 1);
      final Uint8List rgba = Uint8List(width * stripRows * 4);
      for (int row = 0; row < stripRows; row++) {
        rgba.setRange(row * strip.length, (row + 1) * strip.length, strip);
      }
      final Stopwatch watch = Stopwatch()..start();
      final OpaqueEncoderSession session = await startOpaqueEncoder();
      addTearDown(session.close);
      await session.beginPage(
        width: width,
        height: height,
        format: OpaqueFormat.pdfRgb,
      );
      for (int y = 0; y < height; y += stripRows) {
        final int rows = min(stripRows, height - y);
        await session.addStrip(
          firstRow: y,
          rows: rows,
          rgba: Uint8List.sublistView(rgba, 0, width * rows * 4),
        );
      }
      final Uint8List compressed = await session.finishPage();
      await session.close();
      watch.stop();
      final ImagePdf pdf = ImagePdf(title: 'Desktop benchmark')
        ..addCompressedPage(
          width: 420,
          height: 297,
          columns: width,
          rows: height,
          data: compressed,
        );
      final Stopwatch assembly = Stopwatch()..start();
      final Uint8List document = pdf.build();
      assembly.stop();
      // ignore: avoid_print
      print(
        'A3 RGB encode and worker lifecycle: ${watch.elapsedMilliseconds} ms, '
        'strip=${rgba.length} bytes, compressed=${compressed.length} bytes, '
        'PDF=${document.length} bytes, assembly=${assembly.elapsedMicroseconds} µs',
      );
    },
    skip: true,
    timeout: const Timeout(Duration(seconds: 55)),
  );

  test('one worker round trips PNG pages across every strip size', () async {
    final OpaqueEncoderSession session = await startOpaqueEncoder();
    addTearDown(session.close);
    const int height = 259;
    for (final int rows in <int>[1, 7, 128, 256]) {
      final int width = 90 + rows;
      final Uint8List rgba = _pixels(width, height);
      final Uint8List png = await _page(
        session,
        OpaqueFormat.png,
        width,
        height,
        rows,
        rgba,
      );
      _checkPng(png, rgba, width, height);
      final ui.Codec codec = await ui.instantiateImageCodec(png);
      final ui.Image image = (await codec.getNextFrame()).image;
      try {
        expect(Uint8List.sublistView((await image.toByteData())!), rgba);
      } finally {
        image.dispose();
        codec.dispose();
      }
    }
  });

  test(
    'PDF retains RGB, paper sizes, stream lengths and byte offsets',
    () async {
      final OpaqueEncoderSession session = await startOpaqueEncoder();
      addTearDown(session.close);
      final ImagePdf pdf = ImagePdf(title: 'Blå');
      final List<Uint8List> pixels = <Uint8List>[];
      final List<int> lengths = <int>[];
      for (final (int width, int height, double mmWidth, double mmHeight)
          in <(int, int, double, double)>[
            (12, 9, 297, 210),
            (7, 3, 420, 297),
          ]) {
        final Uint8List rgba = _pixels(width, height);
        final Uint8List rgb = await _page(
          session,
          OpaqueFormat.pdfRgb,
          width,
          height,
          7,
          rgba,
        );
        pixels.add(rgba);
        lengths.add(rgb.length);
        pdf.addCompressedPage(
          width: mmWidth,
          height: mmHeight,
          columns: width,
          rows: height,
          data: rgb,
        );
      }
      final Uint8List bytes = pdf.build();
      final String document = latin1.decode(bytes);
      expect(pdfPages(bytes), <Object>[
        (width: 297, height: 210),
        (width: 420, height: 297),
      ]);
      expect(document, contains('/Kids [4 0 R 7 0 R]'));
      expect(document, contains('/PrintScaling /None'));
      expect(document, contains('/Title <FEFF0042006c00e5>'));
      final List<RegExpMatch> streams = RegExp(
        r'/Subtype /Image /Width (\d+) /Height (\d+) /ColorSpace /DeviceRGB '
        r'/BitsPerComponent 8 /Filter /FlateDecode /Length (\d+) >>\nstream\n',
      ).allMatches(document).toList();
      expect(streams, hasLength(2));
      for (int i = 0; i < streams.length; i++) {
        final RegExpMatch stream = streams[i];
        final int length = int.parse(stream[3]!);
        expect(length, lengths[i]);
        expect(
          int.parse(stream[1]!) * int.parse(stream[2]!) * 4,
          pixels[i].length,
        );
        expect(
          document.substring(stream.end + length),
          startsWith('\nendstream\n'),
        );
        expect(
          zlib.decode(bytes.sublist(stream.end, stream.end + length)),
          <int>[
            for (int p = 0; p < pixels[i].length; p++)
              if (p % 4 != 3) pixels[i][p],
          ],
        );
      }
      final int xref = int.parse(
        RegExp(r'startxref\n(\d+)').firstMatch(document)![1]!,
      );
      expect(document.substring(xref), startsWith('xref\n0 10\n'));
      final List<String> entries = document
          .substring(xref)
          .split('\n')
          .sublist(3, 12);
      for (int i = 0; i < entries.length; i++) {
        expect(
          document.substring(int.parse(entries[i].substring(0, 10))),
          startsWith('${i + 1} 0 obj\n'),
        );
      }
    },
  );

  test(
    'rejects invalid sequences and allows only one outstanding strip',
    () async {
      final OpaqueEncoderSession session = await startOpaqueEncoder();
      addTearDown(session.close);
      Future<void> begin(int width, int height) => session.beginPage(
        width: width,
        height: height,
        format: OpaqueFormat.png,
      );
      Future<void> add(int first, int rows, int length) => session.addStrip(
        firstRow: first,
        rows: rows,
        rgba: Uint8List(length),
      );
      await expectLater(add(0, 1, 8), throwsStateError);
      await expectLater(begin(0, 2), throwsArgumentError);
      await expectLater(begin(1, 0x80000000), throwsArgumentError);
      await begin(2, 2);
      await expectLater(begin(2, 2), throwsStateError);
      await expectLater(add(1, 1, 8), throwsArgumentError);
      await expectLater(add(0, 0, 0), throwsArgumentError);
      await expectLater(add(0, 3, 24), throwsArgumentError);
      await expectLater(add(0, 1, 7), throwsArgumentError);
      final Future<void> first = add(0, 1, 8);
      await expectLater(add(1, 1, 8), throwsStateError);
      await first;
      await expectLater(add(0, 1, 8), throwsArgumentError);
      await expectLater(session.finishPage(), throwsStateError);
      await add(1, 1, 8);
      await session.finishPage();
      await expectLater(session.finishPage(), throwsStateError);
      await session.close();
      await session.close();
      await session.abort();
      await expectLater(begin(2, 2), throwsStateError);
    },
  );

  test(
    'aborting discards a pending acknowledgement and closes the worker',
    () async {
      final OpaqueEncoderSession session = await startOpaqueEncoder();
      addTearDown(session.close);
      await session.beginPage(width: 8, height: 2, format: OpaqueFormat.png);
      final Future<void> failure = expectLater(
        session.addStrip(firstRow: 0, rows: 1, rgba: _pixels(8, 1)),
        throwsStateError,
      );
      await session.abort();
      await failure;
      await session.abort();
      await expectLater(session.finishPage(), throwsStateError);
    },
  );

  for (final bool withError in <bool>[false, true]) {
    test(
      'unexpected worker exit (error: $withError) unblocks the client',
      () async {
        final OpaqueEncoderSession session = await startOpaqueEncoder(
          workerForTesting: withError ? _errorWorker : _exitWorker,
        );
        addTearDown(session.close);
        await expectLater(
          session.beginPage(width: 1, height: 1, format: OpaqueFormat.png),
          throwsA(withError ? isA<RemoteError>() : isA<StateError>()),
        );
        await session.close();
      },
    );
  }
}

void _errorWorker(SendPort replies) => _dyingWorker(replies, true);
void _exitWorker(SendPort replies) => _dyingWorker(replies, false);

void _dyingWorker(SendPort replies, bool withError) {
  final ReceivePort commands = ReceivePort();
  replies.send(commands.sendPort);
  commands.listen((Object? _) {
    if (withError) throw StateError('worker failed');
    Isolate.exit();
  });
}
