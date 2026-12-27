import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// Encodes opaque RGBA pixels as an RGB PNG on a background isolate.
Future<Uint8List> encodeOpaquePng(Uint8List rgba, int width, int height) =>
    _encodePage(rgba, width, height, OpaqueFormat.png);

/// Compresses opaque RGBA pixels as the RGB stream used by a PDF image.
Future<Uint8List> compressOpaqueRgb(Uint8List rgba, int width, int height) =>
    _encodePage(rgba, width, height, OpaqueFormat.pdfRgb);

Future<Uint8List> _encodePage(
  Uint8List rgba,
  int width,
  int height,
  OpaqueFormat format,
) async {
  final OpaqueEncoderSession encoder = await startOpaqueEncoder();
  try {
    await encoder.beginPage(width: width, height: height, format: format);
    await encoder.addStrip(firstRow: 0, rows: height, rgba: rgba);
    return await encoder.finishPage();
  } finally {
    await encoder.close();
  }
}

enum OpaqueFormat { png, pdfRgb }

/// One encoder worker for an export. Submit rows in order and await each
/// acknowledgement before producing more pixels.
abstract interface class OpaqueEncoderSession {
  Future<void> beginPage({
    required int width,
    required int height,
    required OpaqueFormat format,
  });

  Future<void> addStrip({
    required int firstRow,
    required int rows,
    required Uint8List rgba,
  });

  Future<Uint8List> finishPage();
  Future<void> abort();
  Future<void> close();
}

/// Starts the worker and waits for its command port.
Future<OpaqueEncoderSession> startOpaqueEncoder({
  void Function(SendPort)? workerForTesting,
}) async {
  final _EncoderSession session = _EncoderSession();
  await Future.wait<void>(<Future<void>>[
    session._ready.future,
    session._spawn(workerForTesting ?? _encodePages),
  ], eagerError: true);
  return session;
}

final class _EncoderSession implements OpaqueEncoderSession {
  _EncoderSession() {
    _replies.listen(_receive);
  }

  final ReceivePort _replies = ReceivePort();
  final Completer<void> _ready = Completer<void>();
  final Completer<void> _exited = Completer<void>();
  Isolate? _worker;
  SendPort? _commands;
  Completer<Object?>? _pending;
  int _requestId = 0;
  bool _closed = false;

  Future<void> _spawn(void Function(SendPort) worker) async {
    try {
      final Isolate workerIsolate = await Isolate.spawn(
        worker,
        _replies.sendPort,
        onError: _replies.sendPort,
        onExit: _replies.sendPort,
        debugName: 'chart encoder',
      );
      if (!_exited.isCompleted) _worker = workerIsolate;
    } catch (error, stack) {
      _fail(error, stack);
      _onExit();
    }
  }

  void _receive(Object? message) {
    switch (message) {
      case final SendPort port when !_closed:
        _commands = port;
        _ready.complete();
      case (final int id, final Object? result) when id == _requestId:
        final Completer<Object?>? pending = _pending;
        _pending = null;
        if (result case _ProtocolError(:final error)) {
          pending?.completeError(error);
        } else {
          pending?.complete(result);
        }
      case [final String message, final String trace]:
        final RemoteError error = RemoteError(message, trace);
        _fail(error, error.stackTrace);
      case null:
        _onExit();
    }
  }

  void _fail(Object error, [StackTrace? stack]) {
    _closed = true;
    if (!_ready.isCompleted) _ready.completeError(error, stack);
    _pending?.completeError(error, stack);
    _pending = null;
    _commands = null;
  }

  void _onExit() {
    _fail(StateError('The chart encoder exited.'));
    _replies.close();
    _worker = null;
    _exited.complete();
  }

  Future<Object?> _send(Object Function() command) async {
    final SendPort? port = _commands;
    if (port == null) throw StateError('The chart encoder is closed.');
    if (_pending != null) {
      throw StateError('A chart encoder request is still pending.');
    }
    final Completer<Object?> reply = Completer<Object?>();
    port.send((++_requestId, command()));
    _pending = reply;
    return reply.future;
  }

  @override
  Future<void> beginPage({
    required int width,
    required int height,
    required OpaqueFormat format,
  }) async {
    await _send(() => (width, height, format));
  }

  @override
  Future<void> addStrip({
    required int firstRow,
    required int rows,
    required Uint8List rgba,
  }) async {
    await _send(
      () => (firstRow, rows, TransferableTypedData.fromList(<Uint8List>[rgba])),
    );
  }

  @override
  Future<Uint8List> finishPage() async {
    final TransferableTypedData data =
        (await _send(() => _Command.finish))! as TransferableTypedData;
    return data.materialize().asUint8List();
  }

  @override
  Future<void> abort() => close();

  @override
  Future<void> close() {
    if (!_closed) {
      _fail(StateError('The chart encoder was closed.'));
      _worker?.kill(priority: Isolate.immediate);
    }
    return _exited.future;
  }
}

enum _Command { finish }

/// Validation failures leave the active page intact. Any other exception
/// terminates the worker and is reported through the isolate's error port.
final class _ProtocolError implements Exception {
  _ProtocolError(this.error);
  final Error error;
}

void _encodePages(SendPort replies) {
  final ReceivePort commands = ReceivePort();
  replies.send(commands.sendPort);
  _EncoderPage? page;
  commands.listen((Object? message) {
    final (int id, Object command) = message as (int, Object);
    Object? result;
    try {
      switch (command) {
        case (final int width, final int height, final OpaqueFormat format):
          if (page != null) {
            throw _ProtocolError(StateError('A page is already active.'));
          }
          const int maxDimension = 0x7fffffff;
          if (width <= 0 ||
              height <= 0 ||
              width > maxDimension ||
              height > maxDimension) {
            throw _ProtocolError(ArgumentError('Invalid image dimensions.'));
          }
          page = _EncoderPage(width, height, format);
        case (
          final int firstRow,
          final int rows,
          final TransferableTypedData data,
        ):
          final _EncoderPage? active = page;
          if (active == null) {
            throw _ProtocolError(StateError('There is no active page.'));
          }
          active.addStrip(firstRow, rows, data.materialize().asUint8List());
        case _Command.finish:
          final _EncoderPage? active = page;
          if (active == null || active.rowsWritten != active.height) {
            throw _ProtocolError(StateError('There is no complete page.'));
          }
          result = TransferableTypedData.fromList(<Uint8List>[active.finish()]);
          page = null;
        default:
          throw StateError('Unknown chart encoder command.');
      }
    } on _ProtocolError catch (error) {
      result = error;
    }
    replies.send((id, result));
  });
}

final class _EncoderPage {
  _EncoderPage(this.width, this.height, OpaqueFormat format)
    : _png = format == OpaqueFormat.png,
      _output = _PageOutput(width, height, format) {
    _compressor = ZLibCodec().encoder.startChunkedConversion(_output);
  }

  final int width;
  final int height;
  final bool _png;
  final _PageOutput _output;
  late final ByteConversionSink _compressor;
  // Keep the conversion buffer bounded even when a caller submits a full page.
  late final Uint8List _converted = Uint8List(
    (width * 3 + (_png ? 1 : 0)) * math.min(height, 32),
  );
  late final Uint8List _previous = Uint8List(width * 3);
  int rowsWritten = 0;

  void addStrip(int firstRow, int rows, Uint8List rgba) {
    final int stride = width * 4;
    if (firstRow != rowsWritten ||
        rows <= 0 ||
        rows > height - rowsWritten ||
        rgba.length % stride != 0 ||
        rgba.length ~/ stride != rows) {
      throw _ProtocolError(
        ArgumentError('Invalid chart strip rows or byte length.'),
      );
    }
    final Uint8List converted = _converted;
    int input = 0, output = 0;
    for (int row = 0; row < rows; row++) {
      if (_png) {
        final Uint8List previous = _previous;
        converted[output++] = 2; // Up filter
        for (int component = 0; component < previous.length; input += 4) {
          for (int channel = 0; channel < 3; channel++, component++) {
            final int value = rgba[input + channel];
            converted[output++] = (value - previous[component]) & 255;
            previous[component] = value;
          }
        }
      } else {
        final int end = input + stride;
        for (; input < end; input += 4) {
          converted[output++] = rgba[input];
          converted[output++] = rgba[input + 1];
          converted[output++] = rgba[input + 2];
        }
      }
      if (output == converted.length || row == rows - 1) {
        _compressor.addSlice(converted, 0, output, false);
        output = 0;
      }
    }
    rowsWritten += rows;
  }

  Uint8List finish() {
    _compressor.close();
    return _output.bytes.takeBytes();
  }
}

final class _PageOutput extends ByteConversionSink {
  _PageOutput(int width, int height, OpaqueFormat format)
    : _png = format == OpaqueFormat.png {
    if (_png) {
      bytes.add(const <int>[137, 80, 78, 71, 13, 10, 26, 10]);
      final ByteData header = ByteData(13)
        ..setUint32(0, width)
        ..setUint32(4, height)
        ..setUint8(8, 8)
        ..setUint8(9, 2);
      _chunk(_ihdr, header.buffer.asUint8List());
    }
  }

  final bool _png;
  final BytesBuilder bytes = BytesBuilder(copy: false);
  static final Uint8List _ihdr = ascii.encode('IHDR');
  static final Uint8List _idat = ascii.encode('IDAT');
  static final Uint8List _iend = ascii.encode('IEND');
  static final Uint32List _crc32 = Uint32List.fromList(<int>[
    for (int byte = 0; byte < 256; byte++) _crcEntry(byte),
  ]);

  static int _crcEntry(int crc) {
    for (int bit = 0; bit < 8; bit++) {
      crc = (crc >> 1) ^ ((crc & 1) * 0xedb88320);
    }
    return crc;
  }

  @override
  void add(List<int> chunk) {
    if (!_png) {
      bytes.add(chunk);
      return;
    }
    final Uint8List data = chunk is Uint8List
        ? chunk
        : Uint8List.fromList(chunk);
    const int limit = 64 * 1024;
    for (int start = 0; start < data.length; start += limit) {
      _chunk(
        _idat,
        data.length <= limit
            ? data
            : Uint8List.sublistView(
                data,
                start,
                math.min(start + limit, data.length),
              ),
      );
    }
  }

  @override
  void close() {
    if (_png) _chunk(_iend, Uint8List(0));
  }

  void _chunk(Uint8List name, Uint8List data) {
    _addUint32(data.length);
    bytes.add(name);
    bytes.add(data);
    int crc = 0xffffffff;
    for (final int byte in name) {
      crc = (crc >> 8) ^ _crc32[(crc ^ byte) & 255];
    }
    for (final int byte in data) {
      crc = (crc >> 8) ^ _crc32[(crc ^ byte) & 255];
    }
    _addUint32(crc ^ 0xffffffff);
  }

  void _addUint32(int value) =>
      bytes.add((ByteData(4)..setUint32(0, value)).buffer.asUint8List());
}
