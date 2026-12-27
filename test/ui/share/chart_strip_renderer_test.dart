import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/share/chart_strip_renderer.dart';
import 'package:ink_lab/ui/share/opaque_image_encoder.dart';

class _Encoder implements OpaqueEncoderSession {
  int pages = 0;
  final List<(int, int, int)> strips = <(int, int, int)>[];
  int finished = 0;
  bool closed = false;
  bool aborted = false;
  Future<void> Function()? acknowledge;
  void Function()? onFinish;

  @override
  Future<void> beginPage({
    required int width,
    required int height,
    required OpaqueFormat format,
  }) async {
    pages++;
  }

  @override
  Future<void> addStrip({
    required int firstRow,
    required int rows,
    required Uint8List rgba,
  }) async {
    strips.add((firstRow, rows, rgba.length));
    await acknowledge?.call();
  }

  @override
  Future<Uint8List> finishPage() async {
    finished++;
    onFinish?.call();
    return Uint8List(0);
  }

  @override
  Future<void> abort() async => aborted = true;

  @override
  Future<void> close() async => closed = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const int width = 17, height = 37, stripHeight = 11;
  late _Encoder encoder;
  late bool wanted;
  late int paints;
  late List<int> rasterHeights;
  setUp(() {
    encoder = _Encoder();
    wanted = true;
    paints = 0;
    rasterHeights = <int>[];
  });

  Future<Uint8List> render({
    Future<ByteData?> Function(ui.Image)? readback,
    void Function()? paint,
  }) => renderChartStrips(
    width: width,
    height: height,
    paint: (ui.Canvas canvas) {
      paints++;
      paint?.call();
      canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    },
    encoder: encoder,
    format: OpaqueFormat.png,
    stripHeight: stripHeight,
    wanted: () => wanted,
    readbackForTesting: (ui.Image image) {
      rasterHeights.add(image.height);
      return readback == null ? image.toByteData() : readback(image);
    },
  );

  test(
    'records once and draws only one strip ahead of the acknowledgement',
    () async {
      final Completer<void> firstStrip = Completer<void>();
      final Completer<void> firstAck = Completer<void>();
      encoder.acknowledge = () {
        if (firstStrip.isCompleted) return Future<void>.value();
        firstStrip.complete();
        return firstAck.future;
      };
      final Future<Uint8List> result = render();
      await firstStrip.future;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(rasterHeights, <int>[15, 19]);
      expect(encoder.strips, <Object>[(0, 11, 748)]);
      firstAck.complete();
      await result;
      expect(paints, 1);
      expect(rasterHeights, <int>[15, 19, 19, 8]);
      expect(encoder.strips, <Object>[
        (0, 11, 748),
        (11, 11, 748),
        (22, 11, 748),
        (33, 4, 272),
      ]);
      expect(encoder.finished, 1);
      expect(encoder.aborted, isFalse);
    },
  );

  test('cancellation before work skips recording and encoding', () async {
    wanted = false;
    await expectLater(render(), throwsA(isA<ChartExportCancelled>()));
    expect(paints, 0);
    expect(encoder.pages, 0);
    expect(rasterHeights, isEmpty);
  });

  test('cancellation during readback discards bytes before transfer', () async {
    ui.Image? strip;
    final Completer<void> reading = Completer<void>();
    final Completer<void> resume = Completer<void>();
    final Future<void> cancelled = expectLater(
      render(
        readback: (ui.Image image) async {
          strip = image;
          reading.complete();
          await resume.future;
          return image.toByteData();
        },
      ),
      throwsA(isA<ChartExportCancelled>()),
    );
    await reading.future;
    wanted = false;
    resume.complete();
    await cancelled;
    expect(strip!.debugDisposed, isTrue);
    expect(encoder.strips, isEmpty);
    expect(encoder.finished, 0);
    expect(encoder.aborted, isTrue);
  });

  test(
    'cancellation during acknowledgement prevents the next readback',
    () async {
      final Completer<void> started = Completer<void>();
      final Completer<void> ack = Completer<void>();
      encoder.acknowledge = () {
        started.complete();
        return ack.future;
      };
      final Future<void> cancelled = expectLater(
        render(),
        throwsA(isA<ChartExportCancelled>()),
      );
      await started.future;
      wanted = false;
      ack.complete();
      await cancelled;
      expect(rasterHeights, hasLength(1));
      expect(encoder.finished, 0);
      expect(encoder.aborted, isTrue);
    },
  );

  test(
    'null readback and encoder failure release the strip and abort',
    () async {
      ui.Image? strip;
      await expectLater(
        render(
          readback: (ui.Image image) async {
            strip = image;
            return null;
          },
        ),
        throwsStateError,
      );
      expect(strip!.debugDisposed, isTrue);
      expect(encoder.strips, isEmpty);
      expect(encoder.aborted, isTrue);

      encoder = _Encoder()
        ..acknowledge = () async => throw StateError('failed');
      await expectLater(
        render(
          readback: (ui.Image image) {
            strip = image;
            return image.toByteData();
          },
        ),
        throwsStateError,
      );
      expect(strip!.debugDisposed, isTrue);
      expect(encoder.strips, hasLength(1));
      expect(encoder.finished, 0);
      expect(encoder.aborted, isTrue);
    },
  );

  test(
    'a throwing painter releases the recording and skips readback',
    () async {
      await expectLater(
        render(paint: () => throw StateError('paint failed')),
        throwsStateError,
      );
      expect(rasterHeights, isEmpty);
      expect(encoder.finished, 0);
    },
  );

  test(
    'pages use one session, and cancellation between pages closes it',
    () async {
      int starts = 0;
      Future<List<Uint8List>> renderPages() => renderChartPages(
        pages: <int>[1, 2],
        width: 3,
        height: 3,
        paint: (ui.Canvas canvas, int page) => paints++,
        format: OpaqueFormat.png,
        wanted: () => wanted,
        startEncoderForTesting: () async {
          starts++;
          return encoder;
        },
      );
      expect(await renderPages(), hasLength(2));
      expect(starts, 1);
      expect(encoder.pages, 2);
      expect(encoder.finished, 2);
      expect(encoder.closed, isTrue);

      encoder = _Encoder()..onFinish = () => Timer.run(() => wanted = false);
      paints = 0;
      await expectLater(renderPages(), throwsA(isA<ChartExportCancelled>()));
      expect(paints, 1);
      expect(encoder.finished, 1);
      expect(encoder.closed, isTrue);
    },
  );
}
