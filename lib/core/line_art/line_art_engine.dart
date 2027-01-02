import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../color_vision.dart';
import 'cut_off_drawing.dart';
import 'line_art.dart';
import 'line_art_png.dart';
import 'zone_preview.dart';

export 'cut_off_drawing.dart' show CutOffDrawing, CutOffSide;
export 'line_art_params.dart' show LineArtParams;
export 'prefilled_zones.dart' show PrefilledZone, ZonePhotoColors;
export 'tile_renderer.dart' show RgbaTile, TileCoordinates, tileSize;
export 'zone_map.dart' show PageZone, ZoneBounds;

part 'line_art_snapshot.dart';

/// An isolate lifecycle failure or a request rejected in the current phase.
class LineArtEngineException implements Exception {
  const LineArtEngineException(this.message);

  final String message;

  @override
  String toString() => 'LineArtEngineException: $message';
}

/// A newer preview request was submitted before this revision arrived.
final class PreviewSupersededException extends LineArtEngineException {
  PreviewSupersededException(this.revision)
    : super('Preview revision $revision was superseded.');

  final int revision;
}

/// A zone preview and its worker timings.
final class PreviewResult {
  PreviewResult._(this._data, this.rgba);

  // Keep only the metadata once the transferred buffer has been materialized.
  final _PreviewMetadata _data;

  int get revision => _data.revision;
  int get width => _data.width;
  int get height => _data.height;
  LineArtParams get params => _data.params;
  int get k => _data.k;
  int get zoneCount => _data.zoneCount;
  CutOffDrawing? get cutOffDrawing => _data.cutOffDrawing;
  Duration get cleanTime => _data.cleanTime;
  Duration get zonesTime => _data.zonesTime;
  Duration get cutOffTime => _data.cutOffTime;
  Duration get renderTime => _data.renderTime;

  /// Number of previews actually computed by this worker, including this one.
  int get debugComputationCount => _data.computationCount;

  /// Opaque RGBA8888 pixels in row-major order.
  final Uint8List rgba;
}

/// The fixed page dimensions and tile grid, available after commit or restore.
final class PageReady {
  const PageReady._(
    this.width,
    this.height,
    this.zoneCount,
    this.backgroundZones,
    this.zoneAreas,
    this.photoColors,
    this.cutOffDrawing,
  );

  final int width;
  final int height;
  final int zoneCount;
  final List<int> backgroundZones;

  /// Paper pixels per zone label, with the ink pixel count at index zero.
  final List<int> zoneAreas;

  /// Detected from the original photo when committing a new page.
  final ZonePhotoColors? photoColors;

  /// Detection from the committed preview, available for freshly loaded photos.
  final CutOffDrawing? cutOffDrawing;
  List<PrefilledZone> get prefilledZones =>
      photoColors?.prefilledZones ?? const [];
  bool get hasBackground => backgroundZones.isNotEmpty;
  int get tileColumns => (width + tileSize - 1) ~/ tileSize;
  int get tileRows => (height + tileSize - 1) ~/ tileSize;

  /// All tile coordinates in row-major order, ready to request via [LineArtEngine.tiles].
  Iterable<TileCoordinates> get tiles sync* {
    for (var y = 0; y < tileRows; y++) {
      for (var x = 0; x < tileColumns; x++) {
        yield (x: x, y: y);
      }
    }
  }
}

/// The result of a paint command, including the tiles it invalidated.
final class PaintResult {
  PaintResult._(this.zones, this.revision, this.tiles);

  /// The changed zones, or an empty list when the command had no effect.
  final List<int> zones;
  int? get zone => zones.firstOrNull;

  /// The paint state's revision after this command.
  final int revision;

  bool get changed => zones.isNotEmpty;

  /// Tiles intersecting the changed zones' bounds, including their owned ink.
  final List<RgbaTile> tiles;
}

/// Owns one line-art page in a long-lived worker isolate.
final class LineArtEngine {
  static int _starts = 0;

  /// Completed worker starts in this isolate, for tests and measurements.
  static int get debugStartCount => _starts;

  LineArtEngine._(this._isolate, this._events) {
    _events.listen(_onMessage);
  }

  final Isolate _isolate;
  final ReceivePort _events;
  final _ready = Completer<SendPort>();
  final _exited = Completer<void>();
  final _pending = <int, Completer<Object?>>{};
  final _previewUpdates = <_Request>[];
  late final SendPort _commands;
  LineArtEngineException? _closeError;
  int _nextId = 0;
  int? _pendingPreview;
  int? _lastSentUpdate;
  PageReady? _page;

  /// Starts a worker with no page loaded.
  static Future<LineArtEngine> start() async {
    final events = ReceivePort();
    final Isolate isolate;
    try {
      isolate = await Isolate.spawn(
        _runWorker,
        events.sendPort,
        onError: events.sendPort,
        onExit: events.sendPort,
      );
    } catch (error) {
      events.close();
      throw LineArtEngineException('Could not start the worker: $error');
    }
    final engine = LineArtEngine._(isolate, events);
    engine._commands = await engine._ready.future;
    _starts++;
    return engine;
  }

  /// True after disposal or a fatal worker error.
  bool get isClosed => _closeError != null;

  /// The committed or restored page, if available.
  PageReady? get page => _page;

  /// Stops the worker, fails pending requests and waits for its exit.
  /// Repeated calls wait for the same exit.
  Future<void> dispose() {
    _close(const LineArtEngineException('The engine was disposed.'));
    return _exited.future;
  }

  /// Simulates an uncaught worker error for lifecycle tests.
  Future<void> debugCrashWorker() => _request<void>(_Operation.debugCrash);

  /// Simulates an encoder failure on the next committed export for tests.
  Future<void> debugFailNextExport() =>
      _request<void>(_Operation.debugFailNextExport);

  /// Cleans premultiplied RGBA8888 and previews the zones for a new photo.
  ///
  /// The worker retains its own copy until [commit], replacement or disposal.
  /// The effective gap-closing distance defaults to [LineArtParams.k].
  Future<PreviewResult> preview(
    Uint8List rgbaPremultiplied,
    int width,
    int height, {
    LineArtParams params = const LineArtParams(),
    int? k,
  }) async {
    _checkOpen();
    final closure = k ?? params.k;
    if (!_validDimensions(width, height) ||
        rgbaPremultiplied.length != width * height * 4) {
      throw ArgumentError('Invalid dimensions or RGBA buffer length.');
    }
    _checkPreviewParams(params, closure);
    return _preview(_Operation.preview, (
      rgba: _transfer(rgbaPremultiplied),
      width: width,
      height: height,
      params: params,
      k: closure,
    ));
  }

  /// Updates the preview using the worker's photo and the latest settings.
  ///
  /// Changing only [k] reuses the cleaned ink. If [params] is supplied, its
  /// [LineArtParams.k] applies unless overridden. Otherwise the previous value
  /// is kept. An outstanding preview fails with [PreviewSupersededException].
  Future<PreviewResult> updatePreview({LineArtParams? params, int? k}) async {
    _checkOpen();
    _checkPreviewParams(params, k ?? params?.k);
    return _preview(_Operation.updatePreview, (params: params, k: k));
  }

  Future<PreviewResult> _preview(_Operation operation, Object payload) async {
    final old = _pendingPreview;
    if (old != null) {
      _pending.remove(old)!.completeError(PreviewSupersededException(old));
    }
    _pendingPreview = _nextId;
    final result = await _request<_WirePreview>(operation, payload);
    return PreviewResult._(result.metadata, _materialize(result.rgba));
  }

  /// Fixes the latest preview, releases the photo and starts empty paint.
  ///
  /// Request initial tiles through [tiles] in batches sized for the client.
  Future<PageReady> commit() => _openPage(_Operation.commit);

  /// Paints the zone at the pixel with an opaque ARGB color.
  /// Taps without a resolvable zone leave the revision unchanged.
  Future<PaintResult> tap(int x, int y, int color) async {
    _checkOpen();
    _checkColor(color);
    return _edit(_Operation.tap, (x: x, y: y, color: color));
  }

  /// Clears the paint in the zone at the pixel, if one can be resolved.
  Future<PaintResult> erase(int x, int y) =>
      _edit(_Operation.erase, (x: x, y: y));

  /// Paints the detected background zones as one edit.
  Future<PaintResult> fillBackground(int color) async {
    _checkOpen();
    _checkColor(color);
    return _edit(_Operation.fillBackground, color);
  }

  /// Paints multiple zones with individual opaque ARGB colors as one edit.
  Future<PaintResult> paintZones(Map<int, int> colors) async {
    _checkOpen();
    final page = _page;
    if (page == null) {
      throw const LineArtEngineException(
        'This command requires a committed page.',
      );
    }
    RangeError.checkValueInInterval(
      colors.length,
      0,
      PaintState.maxZonesPerStep,
    );
    for (final MapEntry(key: zone, value: color) in colors.entries) {
      RangeError.checkValueInInterval(zone, 1, page.zoneCount, 'zone');
      _checkColor(color);
    }
    return _edit(_Operation.paintZones, colors);
  }

  /// Reverts the last applied paint edit, if there is one.
  Future<PaintResult> undo() => _edit(_Operation.undo);

  /// Reapplies the last undone paint edit, if there is one.
  Future<PaintResult> redo() => _edit(_Operation.redo);

  /// Keeps the newest [length] undo steps without changing the page or redo.
  Future<void> retainUndoHistory(int length) {
    RangeError.checkValueInInterval(length, 0, PaintState.maxHistory, 'length');
    return _request<void>(_Operation.retainUndoHistory, length);
  }

  /// Resolves the same label used by a tap, or the background without a point.
  /// This is a read-only query for callers tracking marker identity.
  Future<int?> resolveZone({TileCoordinates? point}) async {
    final result = await _request<({int? zone})>(_Operation.resolveZone, point);
    return result.zone;
  }

  /// The zones of a committed page in reading order, see
  /// [ZoneMap.readingOrder]. Computed on each call.
  Future<List<PageZone>> zoneList() =>
      _request<List<PageZone>>(_Operation.zoneList);

  /// Renders the requested tile coordinates in input order.
  ///
  /// [highlightedZones] is an optional view for this request. Other painted
  /// zones blend 75% toward white, bare paper is white, and unrelated black
  /// ink fades to RGB 128. [simulation] is applied after highlighting.
  /// Paint and history are independent of these views.
  Future<List<RgbaTile>> tiles(
    Iterable<TileCoordinates> coordinates, {
    Set<int>? highlightedZones,
    ColorVisionType? simulation,
  }) async {
    _checkOpen();
    final result = await _request<List<_WireTile>>(_Operation.tiles, (
      coordinates: coordinates.toList(),
      highlighted: highlightedZones,
      simulation: simulation,
    ));
    return _readTiles(result);
  }

  /// Lists the tiles whose pixels differ between two highlight selections.
  ///
  /// Pass null for the ordinary painted view. Uses the current paint for
  /// both selections and returns coordinates in row-major order.
  Future<List<TileCoordinates>> tilesChangedByHighlight(
    Set<int>? before,
    Set<int>? after,
  ) => _request<List<TileCoordinates>>(_Operation.tilesChangedByHighlight, (
    before: before,
    after: after,
  ));

  /// Captures a committed page's cleaned ink, mask, colors and edit history.
  /// This request is rejected during preview.
  Future<LineArtSnapshot> snapshot() async {
    final bytes = await _request<TransferableTypedData>(_Operation.snapshot);
    return _readSnapshot(bytes);
  }

  /// Exports ordinary painted pixels and, optionally, the matching editable
  /// snapshot. Both come from the same committed paint revision.
  Future<({Uint8List png, int revision, LineArtSnapshot? snapshot})> exportPng({
    required bool includeSnapshot,
  }) async {
    final result = await _request<_WireExport>(
      _Operation.exportPng,
      includeSnapshot,
    );
    final snapshot = result.snapshot;
    return (
      png: _materialize(result.png),
      revision: result.revision,
      snapshot: snapshot == null ? null : _readSnapshot(snapshot),
    );
  }

  /// Opens a committed page from a snapshot in a fresh worker.
  static Future<LineArtEngine> restore(LineArtSnapshot snapshot) async =>
      restoreFromBytes(snapshot._encodeForRestore());

  /// Opens an encoded draft and reconstructs the page inside a fresh worker.
  /// A malformed draft throws [FormatException] after the worker is disposed.
  static Future<LineArtEngine> restoreFromBytes(Uint8List bytes) async {
    LineArtSnapshot._readHeader(bytes);
    final data = _transfer(bytes);
    final engine = await start();
    try {
      await engine._openPage(_Operation.restore, data);
      return engine;
    } catch (_) {
      await engine.dispose();
      rethrow;
    }
  }

  Future<PageReady> _openPage(_Operation operation, [Object? payload]) async {
    final result = await _request<PageReady>(operation, payload);
    _page = result;
    return result;
  }

  Future<PaintResult> _edit(_Operation operation, [Object? payload]) async {
    final result = await _request<_WirePaint>(operation, payload);
    return PaintResult._(
      List<int>.unmodifiable(result.zones),
      result.revision,
      _readTiles(result.tiles),
    );
  }

  Future<T> _request<T>(_Operation operation, [Object? payload]) async {
    _checkOpen();
    final id = _nextId++;
    final response = Completer<Object?>();
    _pending[id] = response;
    final request = (id: id, operation: operation, payload: payload);
    if (operation == _Operation.updatePreview) {
      _previewUpdates.add(request);
      if (_lastSentUpdate == null) _sendPreviewUpdates();
    } else {
      // A commit or a new photo must follow all earlier settings changes.
      _sendPreviewUpdates();
      _commands.send(request);
    }
    return await response.future as T;
  }

  void _sendPreviewUpdates() {
    if (_previewUpdates.isEmpty) return;
    _lastSentUpdate = _previewUpdates.last.id;
    _commands.send(_previewUpdates);
    _previewUpdates.clear();
  }

  void _checkOpen() {
    final error = _closeError;
    if (error != null) throw error;
  }

  void _onMessage(Object? message) {
    switch (message) {
      case SendPort():
        _ready.complete(message);
      case (id: final int id, :final value, error: final Exception? error):
        final pending = _pending.remove(id);
        if (_pendingPreview == id) _pendingPreview = null;
        if (error == null) {
          pending?.complete(value);
        } else {
          pending?.completeError(error);
        }
        if (_lastSentUpdate == id) {
          _lastSentUpdate = null;
          _sendPreviewUpdates();
        }
      case [final String error, final String stack]:
        _close(
          LineArtEngineException('The worker failed: $error'),
          StackTrace.fromString(stack),
        );
      case null:
        _close(const LineArtEngineException('The worker exited.'));
        _events.close();
        _exited.complete();
    }
  }

  void _close(LineArtEngineException error, [StackTrace? stack]) {
    if (isClosed) return;
    _closeError = error;
    _isolate.kill(priority: Isolate.immediate);
    if (!_ready.isCompleted) _ready.completeError(error, stack);
    for (final pending in _pending.values) {
      pending.completeError(error, stack);
    }
    _pending.clear();
    _previewUpdates.clear();
    _pendingPreview = null;
    _lastSentUpdate = null;
  }
}

enum _Operation {
  preview,
  updatePreview,
  commit,
  tap,
  erase,
  fillBackground,
  paintZones,
  resolveZone,
  zoneList,
  undo,
  redo,
  retainUndoHistory,
  tiles,
  tilesChangedByHighlight,
  snapshot,
  exportPng,
  restore,
  debugCrash,
  debugFailNextExport,
}

typedef _Request = ({int id, _Operation operation, Object? payload});
typedef _PhotoInput = ({
  TransferableTypedData rgba,
  int width,
  int height,
  LineArtParams params,
  int k,
});
typedef _PreviewUpdate = ({LineArtParams? params, int? k});
typedef _PreviewMetadata = ({
  int revision,
  int width,
  int height,
  LineArtParams params,
  int k,
  int zoneCount,
  CutOffDrawing? cutOffDrawing,
  int computationCount,
  Duration cleanTime,
  Duration zonesTime,
  Duration cutOffTime,
  Duration renderTime,
});
typedef _WirePreview = ({
  _PreviewMetadata metadata,
  TransferableTypedData rgba,
});
typedef _WireTile = ({
  TileCoordinates coordinates,
  int width,
  int height,
  TransferableTypedData rgba,
});
typedef _WirePaint = ({List<int> zones, int revision, List<_WireTile> tiles});
typedef _WireExport = ({
  TransferableTypedData png,
  int revision,
  TransferableTypedData? snapshot,
});
typedef _Tap = ({int x, int y, int color});
typedef _TileRequest = ({
  List<TileCoordinates> coordinates,
  Set<int>? highlighted,
  ColorVisionType? simulation,
});
typedef _HighlightChange = ({Set<int>? before, Set<int>? after});

TransferableTypedData _transfer(Uint8List bytes) =>
    TransferableTypedData.fromList([bytes]);

Uint8List _materialize(TransferableTypedData bytes) =>
    bytes.materialize().asUint8List();

LineArtSnapshot _readSnapshot(TransferableTypedData bytes) =>
    LineArtSnapshot._read(_materialize(bytes), generated: true);

List<RgbaTile> _readTiles(List<_WireTile> tiles) => [
  for (final tile in tiles)
    RgbaTile(
      tile.coordinates,
      tile.width,
      tile.height,
      _materialize(tile.rgba),
    ),
];

void _checkColor(int color) =>
    RangeError.checkValueInInterval(color, 0xff000000, 0xffffffff, 'color');

// A common pixel budget for preview, committed pages and snapshots.
const int _maxPagePixels = 2048 * 2048;

bool _validDimensions(int width, int height) =>
    width > 0 && height > 0 && width <= _maxPagePixels ~/ height;

bool _validK(int k) => k >= 0 && k <= 3;

bool _validParams(LineArtParams params) =>
    _inRange(params.paperRadius ?? 1, 1, 0x7fffffff) &&
    _inRange(params.bradleyWindow ?? 1, 1, 0x7fffffff) &&
    _inRange(params.minSpeck ?? 0, 0, 0x7fffffff) &&
    params.bradleyT >= 0 &&
    params.bradleyT < 1 &&
    _inRange(params.darkSpeckLuma, 0, 255) &&
    _inRange(params.solidInkPercent, 0, 100) &&
    _validK(params.k);

bool _inRange(int value, int low, int high) => value >= low && value <= high;

void _checkPreviewParams(LineArtParams? params, int? k) {
  if (params != null && !_validParams(params) || k != null && !_validK(k)) {
    throw ArgumentError('Invalid line-art parameters.');
  }
}

void _runWorker(SendPort client) {
  final commands = ReceivePort();
  final worker = _Worker();
  client.send(commands.sendPort);
  void reject(int id, Exception error) {
    client.send((id: id, value: null, error: error));
  }

  void run(_Request request) {
    try {
      client.send((id: request.id, value: worker.run(request), error: null));
    } on LineArtEngineException catch (error) {
      reject(request.id, error);
    } on FormatException catch (error) {
      reject(request.id, error);
    } on PaintRevisionLimitException catch (error) {
      reject(request.id, error);
    }
  }

  commands.listen((message) {
    if (message is List<_Request>) {
      final latest = message.last;
      LineArtParams? params;
      int? k;
      for (final request in message) {
        final update = request.payload as _PreviewUpdate;
        params = update.params ?? params;
        k = update.k ?? update.params?.k ?? k;
        if (request.id != latest.id) {
          reject(request.id, PreviewSupersededException(request.id));
        }
      }
      run((
        id: latest.id,
        operation: latest.operation,
        payload: (params: params, k: k),
      ));
    } else {
      run(message as _Request);
    }
  });
}

final class _Worker {
  Uint8List? _photo;
  LineArtPhoto? _photoAnalysis;
  Uint8List? _gray;
  Uint8List? _ink;
  LineArt? _lines;
  ZoneMap? _zones;
  CutOffDrawing? _cutOffDrawing;
  PaintState? _paint;
  late int _width;
  late int _height;
  late LineArtParams _params;
  late int _k;
  int _previewComputations = 0;
  bool _failNextExport = false;

  Object? run(_Request request) {
    final payload = request.payload;
    switch (request.operation) {
      case _Operation.preview:
        if (_paint != null) {
          throw const LineArtEngineException('This page is already committed.');
        }
        final input = payload as _PhotoInput;
        _photo = _materialize(input.rgba);
        _width = input.width;
        _height = input.height;
        _photoAnalysis = LineArtPhoto(_photo!, _width, _height);
        _params = input.params;
        _k = input.k;
        return _preview(request.id, clean: true);
      case _Operation.updatePreview:
        if (_photo == null) {
          throw const LineArtEngineException('There is no active preview.');
        }
        final update = payload as _PreviewUpdate;
        final params = update.params;
        _params = params ?? _params;
        _k = update.k ?? _k;
        return _preview(request.id, clean: params != null);
      case _Operation.commit:
        final photo = _photo;
        if (photo == null) {
          throw const LineArtEngineException('There is no preview to commit.');
        }
        final photoColors = analyzeZonePhotoColors(_lines!, photo, _zones!);
        _lines = null;
        _photo = null;
        _photoAnalysis = null;
        _paint = PaintState();
        return _page(photoColors, _cutOffDrawing);
      case _Operation.restore:
        return _restore(payload as TransferableTypedData);
      case _Operation.debugCrash:
        throw StateError('Simulated worker failure.');
      case _Operation.debugFailNextExport:
        _failNextExport = true;
        return null;
      default:
        return _runPaintRequest(request);
    }
  }

  _WirePreview _preview(int revision, {required bool clean}) {
    // Release the old map before allocating a replacement.
    _zones = null;
    final timer = Stopwatch()..start();
    if (clean) {
      _gray = null;
      _ink = null;
      _lines = null;
      final lines = _lines = _photoAnalysis!.clean(_params);
      _gray = lines.gray;
      _ink = lines.ink;
    }
    final cleanTime = clean ? timer.elapsed : Duration.zero;
    timer.reset();
    final zones = _zones = buildZones(_ink!, _width, _height, k: _k);
    final zonesTime = timer.elapsed;
    timer.reset();
    final cutOffDrawing = _cutOffDrawing = detectCutOffDrawing(zones);
    final cutOffTime = timer.elapsed;
    timer.reset();
    final rgba = _transfer(renderZonePreview(_gray!, zones));
    return (
      metadata: (
        revision: revision,
        width: _width,
        height: _height,
        params: _params,
        k: _k,
        zoneCount: zones.zoneCount,
        cutOffDrawing: cutOffDrawing,
        computationCount: ++_previewComputations,
        cleanTime: cleanTime,
        zonesTime: zonesTime,
        cutOffTime: cutOffTime,
        renderTime: timer.elapsed,
      ),
      rgba: rgba,
    );
  }

  PageReady _page([
    ZonePhotoColors? photoColors,
    CutOffDrawing? cutOffDrawing,
  ]) => PageReady._(
    _width,
    _height,
    _zones!.zoneCount,
    _zones!.backgroundZones,
    _zones!.areas,
    photoColors,
    cutOffDrawing,
  );

  PageReady _restore(TransferableTypedData data) {
    final snapshot = LineArtSnapshot._read(_materialize(data));
    final (gray, ink, zones) = snapshot._decodeVerified();
    final paint = PaintState.fromJson(snapshot.paintState);
    _width = snapshot.width;
    _height = snapshot.height;
    _params = snapshot.params;
    _k = snapshot.k;
    _gray = gray;
    _ink = ink;
    _zones = zones;
    _paint = paint;
    return _page();
  }

  Object? _runPaintRequest(_Request request) {
    final paint = _paint;
    if (paint == null) {
      throw const LineArtEngineException(
        'This command requires a committed page.',
      );
    }
    final zones = _zones!;
    final payload = request.payload;
    switch (request.operation) {
      case _Operation.tiles:
        final (:coordinates, :highlighted, :simulation) =
            payload as _TileRequest;
        if (coordinates.any(
          (tile) =>
              !_inRange(tile.x, 0, (_width - 1) ~/ tileSize) ||
              !_inRange(tile.y, 0, (_height - 1) ~/ tileSize),
        )) {
          throw const LineArtEngineException(
            'Tile coordinates outside the page.',
          );
        }
        return _render(
          coordinates,
          highlighted: highlighted,
          simulation: simulation,
        );
      case _Operation.tilesChangedByHighlight:
        final (:before, :after) = payload as _HighlightChange;
        return <TileCoordinates>[
          for (final tile in _page().tiles)
            if (tileChangesHighlight(_gray!, zones, paint, tile, before, after))
              tile,
        ];
      case _Operation.zoneList:
        return zones.readingOrder();
      case _Operation.snapshot:
        return _snapshot(zones, paint);
      case _Operation.exportPng:
        return _exportPng(zones, paint, includeSnapshot: payload as bool);
      case _Operation.retainUndoHistory:
        paint.retainUndoHistory(payload as int);
        return null;
      case _Operation.resolveZone:
        return (
          zone: payload is TileCoordinates
              ? zones.zoneAt(payload.x, payload.y)
              : zones.backgroundZone,
        );
      default:
        final changed = switch (request.operation) {
          _Operation.tap => [
            if (_tap(payload as _Tap) case final int zone) zone,
          ],
          _Operation.erase => [
            if (_erase(payload as TileCoordinates) case final int zone) zone,
          ],
          _Operation.fillBackground => paint.fillBackground(
            zones,
            payload as int,
          ),
          _Operation.paintZones => paint.paintZones(payload as Map<int, int>),
          _Operation.undo => paint.undo(),
          _Operation.redo => paint.redo(),
          _ => throw StateError('Unexpected paint operation.'),
        };
        return (
          zones: changed,
          revision: paint.revision,
          tiles: _render({
            for (final zone in changed) ...tilesForZone(zones, zone),
          }),
        );
    }
  }

  TransferableTypedData _snapshot(ZoneMap zones, PaintState paint) => _transfer(
    LineArtSnapshot._encode(_gray!, _ink!, zones, _params, _k, paint),
  );

  _WireExport _exportPng(
    ZoneMap zones,
    PaintState paint, {
    required bool includeSnapshot,
  }) {
    final revision = paint.revision;
    try {
      if (_failNextExport) {
        _failNextExport = false;
        throw StateError('Simulated PNG encoding failure.');
      }
      final png = encodeLineArtPng(
        _width,
        _height,
        _page().tiles.map(
          (tile) => renderTile(_gray!, zones, paint, tile.x, tile.y),
        ),
      );
      return (
        png: _transfer(png),
        revision: revision,
        snapshot: includeSnapshot ? _snapshot(zones, paint) : null,
      );
    } catch (error) {
      throw LineArtEngineException('Could not export the page: $error');
    }
  }

  int? _tap(_Tap tap) {
    final zone = _zones!.zoneAt(tap.x, tap.y);
    return zone != null && _paint!.paintZone(zone, tap.color) ? zone : null;
  }

  int? _erase(TileCoordinates pixel) {
    final zone = _zones!.zoneAt(pixel.x, pixel.y);
    return zone != null && _paint!.eraseZone(zone) ? zone : null;
  }

  List<_WireTile> _render(
    Iterable<TileCoordinates> coordinates, {
    Set<int>? highlighted,
    ColorVisionType? simulation,
  }) => [
    for (final (:x, :y) in coordinates)
      _wireTile(
        renderTile(
          _gray!,
          _zones!,
          _paint!,
          x,
          y,
          highlightedZones: highlighted,
          simulation: simulation,
        ),
      ),
  ];
}

_WireTile _wireTile(RgbaTile tile) => (
  coordinates: tile.coordinates,
  width: tile.width,
  height: tile.height,
  rgba: _transfer(tile.rgba),
);
