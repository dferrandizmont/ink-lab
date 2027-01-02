import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../app_scope.dart';
import '../../../core/color_vision.dart';
import '../../../core/line_art/line_art.dart'
    show
        PageQuadEvidence,
        PageQuadSuggestion,
        PaintState,
        suggestPageQuad,
        matchPrefilledZones;
import '../../../core/line_art/line_art_engine.dart';
import '../../../core/models.dart';
import '../../../core/natural_sort.dart';
import '../../../data/artwork_diary_repository.dart';
import '../../../data/page_try_draft.dart';
import '../match/color_sampling.dart';
import '../match/image_picker_service.dart';
import 'page_try_colors.dart';
import 'page_try_crop.dart';
import 'page_try_view.dart';

/// The step of the page the user is on.
enum PageTryStage {
  /// No photo yet.
  capture,

  /// The photo is turned and cut.
  crop,

  /// The zones are previewed and the two sliders are set.
  preview,

  /// The page is fixed and painted.
  paint,
}

/// Something the page tells the user, once.
enum PageTryNotice {
  cameraDenied,
  galleryDenied,
  pickFailed,
  decodeFailed,
  previewFailed,
  paintFailed,
  markerReplacementUnavailable,
  markerReplacementStale,
  photoDiscarded,
  draftDeleteFailed,
}

/// What a tap on the page does.
enum PageTryTool { paint, erase }

/// The outcome of keeping photographed colors or replacing a zone marker.
enum PageTryColorResult { applied, noMarkers, busy, stale, failed }

/// How replacing a page handles the stored draft.
enum PageTryDraftCleanup {
  keep,
  owned,
  confirmed,

  /// A readable Diary revision replaces a clean draft linked to its entry.
  superseded,
}

/// How the draft of the page stands against what is on screen.
enum PageTryDraftState {
  /// There is no page, or nothing of it needs writing.
  none,

  /// There are changes the next write takes.
  pending,
  saving,
  saved,

  /// The last write failed: the changes are only in memory.
  failed,
}

/// The marker at a point on the page. A stored ID can outlive its catalogue.
typedef PageTryZoneMarker = ({
  int generation,
  int zone,
  TileCoordinates point,
  String markerId,
  MarkerColor? marker,
  bool automaticallyMatched,
});

/// One marker's usage on the page. [marker] may be absent from the catalogue.
/// [areaShare] is the fraction of painted paper pixels, excluding all ink.
typedef PageTryUsedMarker = ({
  String markerId,
  MarkerColor? marker,
  int zoneCount,
  double areaShare,
});

/// Starts an engine with no page.
typedef PageTryEngineStarter = Future<LineArtEngine> Function();

/// Opens a committed page from a snapshot in a fresh engine.
typedef PageTryEngineRestorer = Future<LineArtEngine> Function(
  LineArtSnapshot snapshot,
);

typedef PageTryTileUploader = Future<ui.Image> Function(
  Uint8List rgba,
  int width,
  int height,
);

typedef PageTryCornerDetector = Future<PageQuadSuggestion?> Function(
  SampledImage photo,
);

/// The photo reduced to the side the engine works with (spec: 1600 px).
Future<SampledImage> _defaultDecoder(Uint8List bytes) =>
    decodePhoto(bytes, maxDimension: pageTryMaxSide);

Future<PageQuadSuggestion?> _detectCorners(SampledImage photo) async {
  if (kIsWeb) return suggestPageQuad(photo.rgba, photo.width, photo.height);
  return compute(_detectTransferredCorners, (
    rgba: TransferableTypedData.fromList([photo.rgba]),
    width: photo.width,
    height: photo.height,
  ));
}

PageQuadSuggestion? _detectTransferredCorners(
  ({TransferableTypedData rgba, int width, int height}) photo,
) => suggestPageQuad(
  photo.rgba.materialize().asUint8List(),
  photo.width,
  photo.height,
);

/// The "Intensity" slider as the contrast threshold of the line cleaner: the
/// higher the intensity, the lighter the strokes that still count as ink.
/// 1 is the engine's default.
const List<double> pageTryBradleyT = <double>[0.22, 0.15, 0.10, 0.06];

/// The waits before a failed draft is written again; the last one repeats.
const List<Duration> _draftRetryWaits = <Duration>[
  Duration(seconds: 5),
  Duration(seconds: 15),
  Duration(seconds: 30),
  Duration(seconds: 60),
];

/// How long leaving the page waits for its draft.
const Duration _draftFlushLimit = Duration(seconds: 3);

/// How many tiles are asked of the engine, and kept in flight, at once.
const int _tileBatch = 6;

/// The one page being tried on: photo, crop, zones, paint and the markers to
/// paint with.
///
/// There is a single session in the app ([shared]): the page can be left and
/// opened again while the app lives and the painted page is still there. On
/// leaving, or when the app goes to the background, the original photo and
/// every texture are released and only what rebuilds the page is kept: the
/// engine's [LineArtSnapshot] (the grey ink, the zone map and the paint with
/// its history), see [suspend] and [resume].
///
/// The app's session also keeps one private draft, with writes ordered
/// alongside lifecycle changes and deletion.
final class PageTrySession extends ChangeNotifier {
  PageTrySession({
    ImagePickerService? picker,
    PhotoDecoder? decoder,
    PageTryEngineStarter? startEngine,
    PageTryEngineRestorer? restoreEngine,
    PageTryTileUploader? uploadTile,
    bool detectCorners = true,
    PageTryCornerDetector? cornerDetector,
    this._draftStore,
  }) : picker = picker ?? PlatformImagePickerService(),
       decoder = decoder ?? _defaultDecoder,
       _startEngine = startEngine ?? LineArtEngine.start,
       _restoreEngine = restoreEngine ?? LineArtEngine.restore,
       _findCorners = detectCorners ? cornerDetector ?? _detectCorners : null,
       _uploadTile = uploadTile ?? _upload;

  static PageTrySession? _shared;

  /// The session of the app.
  static PageTrySession get shared =>
      _shared ??= PageTrySession(draftStore: PageTryDraftStore());

  /// Replaces the shared session (tests); the old one is not disposed.
  @visibleForTesting
  static set shared(PageTrySession? value) => _shared = value;

  final ImagePickerService picker;
  final PhotoDecoder decoder;
  final PageTryEngineStarter _startEngine;
  final PageTryEngineRestorer _restoreEngine;
  final PageTryTileUploader _uploadTile;
  final PageTryCornerDetector? _findCorners;
  final PageTryDraftStore? _draftStore;
  Timer? _draftTimer;
  Timer? _draftDeadline;
  Timer? _draftRetry;

  /// Writes failed in a row.
  int _draftFailures = 0;
  bool _draftWriting = false;
  bool _draftWarning = false;
  bool _draftWriteQueued = false;
  bool _draftDirty = false;
  int _draftRevision = 0;
  String? _entryId;
  String? _basePaintedPhoto;
  bool _unsavedPage = false;

  String? get entryId => _entryId;
  String? get basePaintedPhoto => _basePaintedPhoto;
  bool get hasUnsavedPage => _unsavedPage;

  /// The marker identities the page started from, the state that leaving it
  /// costs nothing: the colours that came with a new page (none when it began
  /// blank), or what a Diary page held when it was opened or saved. `null`
  /// when a restored draft cannot say (written before this was kept).
  Map<int, String>? _baseline;

  /// The colour of each painted zone at that same point: a marker can keep its
  /// id while its own colour changes, and a zone painted again with it is a
  /// change that the ids do not show. `null` when not known.
  Map<int, int>? _baselineColors;

  /// Whether the current marker assignments indicate work at risk. Use
  /// [checkWorkToLose] before replacing the page to include queued edits and
  /// changes in colour that keep the same marker ID.
  bool get hasWorkToLose {
    if (!hasPage) return false;
    if (_baseline == null || _baselineColors == null) return true;
    if (_entryId == null && _zoneMarkers.isEmpty) return false;
    return !mapEquals(_baseline, _zoneMarkers);
  }

  /// Reads the markers and colours together after queued edits have finished.
  Future<bool> checkWorkToLose() async {
    if (!hasPage) return false;
    try {
      final PageTryDraft? now = await capturePage();
      return now?.hasWorkToLose ?? true;
    } catch (_) {
      return true;
    }
  }

  bool _blockingPaintEdits = false;

  /// Drains the edits already accepted, then keeps the paint stable until the
  /// replacement finishes or is cancelled.
  Future<void> withPaintEditsBlocked(Future<void> Function() action) async {
    if (_blockingPaintEdits) return;
    _blockingPaintEdits = true;
    try {
      await _applyChain;
      await action();
    } finally {
      _blockingPaintEdits = false;
    }
  }

  bool _storedDraft = false;

  /// Whether the current page was restored from or written to the draft store.
  bool get hasStoredDraft => _storedDraft;

  /// Puts a notice on the page, for tests of how notices are shown.
  @visibleForTesting
  void debugSetNotice(PageTryNotice? value) {
    _notice = value;
    notifyListeners();
  }

  /// Listeners are told when a write ends, well or badly.
  PageTryDraftState get draftState {
    if (_draftStore == null || !hasPage) return PageTryDraftState.none;
    if (_draftWriting) return PageTryDraftState.saving;
    if (_draftDirty) {
      return _draftFailures > 0
          ? PageTryDraftState.failed
          : PageTryDraftState.pending;
    }
    return _storedDraft ? PageTryDraftState.saved : PageTryDraftState.none;
  }

  /// Whether to tell the user that the draft is not being saved, until a
  /// write succeeds. A failure the first retry may fix is not worth it, and
  /// neither is the draft of a page the Diary holds as it is.
  bool get draftWarning =>
      _draftWarning && hasPage && (_unsavedPage || _entryId == null);

  /// Whether the user changed the page after the last copy of it was written.
  bool get hasUnwrittenChanges =>
      _draftStore != null && hasPage && _draftDirty && _unsavedPage;

  /// Writes the draft now. Returns whether the page can be left with nothing
  /// at risk; a write that takes too long counts as failed.
  Future<bool> flushDraft() async {
    Future<bool> flush() async {
      await _chain(() => _writeDraft(leaving: true));
      return !hasUnwrittenChanges || !await checkWorkToLose();
    }

    return flush().timeout(_draftFlushLimit, onTimeout: () => false);
  }

  bool get canOfferDraft =>
      _draftStore != null && _stage == PageTryStage.capture && !_busy;

  // ---------------------------------------------------------------------------
  // State
  // ---------------------------------------------------------------------------

  PageTryStage _stage = PageTryStage.capture;
  PageTryStage get stage => _stage;

  PageTryNotice? _notice;
  bool _disposed = false;

  /// Something to tell the user; cleared by the next action.
  PageTryNotice? get notice => _notice;

  bool _busy = false;

  /// The camera or the gallery is open: on Android that puts the app in the
  /// background, which must not discard what is being picked.
  bool _picking = false;
  int _photoRequest = 0;

  /// A photo is being picked or read, or a step is being prepared.
  bool get busy => _busy;

  int _generation = 0;
  Future<void> _lifecycle = Future<void>.value();
  LineArtEngine? _engine;

  // Crop.
  ui.Image? _photo;
  PageTryCrop _crop = const PageTryCrop();
  bool _cornersDetected = false;
  List<ui.Offset> _initialAppliedCorners = PageTryCrop.fullPhoto;
  bool _detectingCorners = false;
  bool _cropEdited = false;
  List<ui.Offset> _initialCorners = PageTryCrop.fullPhoto;

  /// The photo being cropped, or `null`.
  ui.Image? get photo => _photo;
  PageTryCrop get crop => _crop;
  bool get cornersDetected => _cornersDetected;
  bool get canEditCrop =>
      _stage == PageTryStage.crop && (!_busy || _detectingCorners);

  /// Whether the crop differs from where it started: the corners are not on
  /// the detected page (or the photo's edges), or the photo is turned.
  bool get cropChanged {
    if (_crop.quarterTurns != 0) return true;
    for (var i = 0; i < 4; i++) {
      if ((_crop.corners[i] - _initialCorners[i]).distance > 1e-6) return true;
    }
    return false;
  }

  // Preview.
  ui.Image? _previewImage;
  int _zoneCount = 0;
  bool _drawingCutOff = false;
  int _intensity = 1;
  int _closing = 1;
  bool _previewBusy = false;
  int _previewToken = 0;

  /// The zones of the page, each in a tone of its own.
  ui.Image? get previewImage => _previewImage;
  int get zoneCount => _zoneCount;

  /// Whether the latest preview says the photo cuts off part of the drawing:
  /// its outer frame reaches the edge, so the background inside it merges with
  /// the margin. Only a hint; painting goes on as usual.
  bool get drawingCutOff => _drawingCutOff;

  /// 0 to 3, see [pageTryBradleyT].
  int get intensity => _intensity;

  /// 0 to 3: how many pixels the ink is widened to close gaps.
  int get closing => _closing;
  bool get previewBusy => _previewBusy;

  ui.Image? _revealPhoto;

  /// The photo as it was cut, kept just for the moment the lines draw
  /// themselves (see [releaseRevealPhoto]); `null` the rest of the time,
  /// and so when the preview is not the fruit of a processing just made.
  ui.Image? get revealPhoto => _revealPhoto;

  /// Drops [revealPhoto] once the animation is over, or skipped.
  void releaseRevealPhoto() {
    _revealPhoto?.dispose();
    _revealPhoto = null;
  }

  // Paint.
  int _pageWidth = 0;
  int _pageHeight = 0;
  final Map<TileCoordinates, ui.Image> _tiles = <TileCoordinates, ui.Image>{};
  final Set<TileCoordinates> _pendingTiles = <TileCoordinates>{};
  bool _loadingTiles = false;
  int _tileLoad = 0;
  bool _suspending = false;
  bool _suspended = false;
  int _pendingSuspensions = 0;
  PageTryDraft? _snapshot;
  int _appliedRevision = 0;
  int _paintRevision = 0;
  List<int> _zoneAreas = const <int>[];
  List<PageZone>? _zones;
  bool _loadingZones = false;
  final Map<int, String> _zoneMarkers = <int, String>{};
  final Map<String, MarkerColor> _paintMarkers = <String, MarkerColor>{};
  List<PrefilledZone> _prefilledZones = const [];
  PageTryColorDecision? _prefillDecision;
  final List<PageTryMarkerStep> _undoMarkers = <PageTryMarkerStep>[];
  final List<PageTryMarkerStep> _redoMarkers = <PageTryMarkerStep>[];
  int _hiddenRedo = 0;
  Future<void>? _applyChain;
  PageTryTool _tool = PageTryTool.paint;
  PageTryView _view = PageTryView.normal;
  String? _highlightedMarkerId;
  PageTryView _tilesView = PageTryView.normal;
  Set<int>? _tilesHighlight;

  int get pageWidth => _pageWidth;
  int get pageHeight => _pageHeight;

  /// The tiles on screen, in the current view.
  late final Map<TileCoordinates, ui.Image> tiles = UnmodifiableMapView(_tiles);
  bool get loadingTiles => _loadingTiles;

  /// Whether the page was released (left, or the app in the background) and
  /// waits for [resume].
  bool get suspended => _suspended;

  bool get colorEditsBusy =>
      _suspended || _suspending || _busy || _loadingTiles;

  /// The revision of the paint on screen: it goes up with every edit, undo
  /// and redo that has reached the tiles.
  int get revision => _appliedRevision;
  bool get canUndo => _undoMarkers.isNotEmpty;
  bool get canRedo => _redoMarkers.length > _hiddenRedo;

  /// Whether something is painted on the page.
  bool get hasPaint => _zoneMarkers.isNotEmpty;

  /// Markers by descending painted area, then natural code order and ID.
  List<PageTryUsedMarker> get usedMarkers {
    if (!hasPage) return const <PageTryUsedMarker>[];
    final usage = <String, ({int count, int area})>{};
    var total = 0;
    for (final MapEntry<int, String> entry in _zoneMarkers.entries) {
      final String id = PageTryDraft.markerId(entry.value);
      final int area = _zoneAreas[entry.key];
      final previous = usage[id];
      usage[id] = (
        count: (previous?.count ?? 0) + 1,
        area: (previous?.area ?? 0) + area,
      );
      total += area;
    }
    if (usage.isEmpty) return const <PageTryUsedMarker>[];
    final ids = usage.keys.toList()
      ..sort((String a, String b) {
        final int byArea = usage[b]!.area.compareTo(usage[a]!.area);
        if (byArea != 0) return byArea;
        final int byCode = naturalCodeComparator(
          a.substring(a.indexOf(':') + 1),
          b.substring(b.indexOf(':') + 1),
        );
        return byCode != 0 ? byCode : a.compareTo(b);
      });
    final known = <String, MarkerColor>{};
    for (final MarkerColor marker in [
      ..._paintMarkers.values,
      ...?_collection?.catalogues.values.expand((colors) => colors),
      ...sourceColors,
    ]) {
      if (usage.containsKey(marker.colorId)) {
        known.putIfAbsent(marker.colorId, () => marker);
      }
    }
    return List<PageTryUsedMarker>.unmodifiable([
      for (final String id in ids)
        (
          markerId: id,
          marker: known[id],
          zoneCount: usage[id]!.count,
          areaShare: usage[id]!.area / total,
        ),
    ]);
  }

  /// The marker currently selected for highlight, if any.
  String? get highlightedMarkerId => _highlightedMarkerId;

  int get prefilledZoneCount => _prefilledZones.length;
  bool get hasPrefilledZones => _prefilledZones.isNotEmpty;
  bool get prefillDecisionPending =>
      _prefillDecision == PageTryColorDecision.pending;

  /// Whether there is a page to paint, loaded or waiting to be.
  bool get hasPage => _stage == PageTryStage.paint;
  bool get hasBackground => _engine?.page?.hasBackground ?? false;
  PageTryTool get tool => _tool;
  PageTryView get view => _view;

  ColorVisionType _lastVision = ColorVisionType.deuteranopia;

  /// The colour vision last simulated (deuteranopia at first): the one the
  /// "Simulate colour blindness" switch turns on.
  ColorVisionType get lastVision => _lastVision;

  // Markers.
  PageTryCollection? _collection;
  Future<PageTryCollection>? _collectionLoad;
  PageTrySource _source = PageTrySource.mine;
  PageTryFilter _mineFilter = PageTryFilter.all;
  PageTryFilter _rangeFilter = PageTryFilter.all;
  PageTryPalette? _palette;
  PageTryPalette? _tabPalette;
  MarkerColor? _selected;
  final List<MarkerColor> _recents = <MarkerColor>[];
  bool _sourceChosen = false;

  PageTryCollection? get collection => _collection;
  PageTrySource get source => _source;
  PageTryFilter get mineFilter => _mineFilter;
  PageTryFilter get rangeFilter => _rangeFilter;
  PageTryPalette? get palette => _palette;

  /// The palette that came from the Palette tab, while it is not replaced by
  /// another one: it stays on offer next to the saved palettes.
  PageTryPalette? get tabPalette => _tabPalette;

  /// The marker a tap paints with.
  MarkerColor? get selected => _selected;

  /// The last markers painted with, newest first.
  List<MarkerColor> get recents => List<MarkerColor>.unmodifiable(_recents);

  /// How many recent markers are kept.
  static const int recentLimit = 8;

  // ---------------------------------------------------------------------------
  // Photo, crop and preview
  // ---------------------------------------------------------------------------

  /// Asks for a photo and reads it. A page being painted is dropped for it
  /// (the page asks the user before).
  Future<void> pick(
    PhotoSource from, {
    Future<void> Function()? retryPendingDeletes,
  }) async {
    if (_busy) return;
    final int request = ++_photoRequest;
    final int generation = _generation;
    _busy = true;
    _notice = null;
    _picking = true;
    notifyListeners();
    final PhotoPickResult result;
    try {
      result = await picker.pick(from);
    } finally {
      if (request == _photoRequest) _picking = false;
    }
    if (request != _photoRequest || generation != _generation) return;
    switch (result) {
      case PhotoPicked(:final Uint8List bytes):
        await loadPhoto(bytes, retryPendingDeletes: retryPendingDeletes);
      case PhotoPickCancelled():
        _busy = false;
        notifyListeners();
      case PhotoPickDenied(:final PhotoSource source):
        _busy = false;
        _notice = source == PhotoSource.camera
            ? PageTryNotice.cameraDenied
            : PageTryNotice.galleryDenied;
        notifyListeners();
      case PhotoPickFailed():
        _busy = false;
        _notice = PageTryNotice.pickFailed;
        notifyListeners();
    }
  }

  /// Reads the encoded [bytes] of a photo and goes to the crop.
  Future<void> loadPhoto(
    Uint8List bytes, {
    Future<void> Function()? retryPendingDeletes,
  }) async {
    final int request = ++_photoRequest;
    _picking = false;
    _busy = true;
    _detectingCorners = false;
    _notice = null;
    int generation = _generation;
    bool current() => request == _photoRequest && generation == _generation;
    notifyListeners();
    try {
      final bool replace = await _chain(() async {
        if (!current()) return false;
        final bool ownsDraft = _storedDraft;
        try {
          if (ownsDraft) await _clearDraft();
        } catch (_) {
          if (current()) _notice = PageTryNotice.draftDeleteFailed;
          return false;
        }
        if (!current()) {
          // A pause can keep this page and write its draft again.
          if (ownsDraft && hasPage) _scheduleDraft(markUnsaved: false);
          return false;
        }
        final Future<void> dropped = _dropPage(loadingPhoto: true);
        generation = _generation;
        await dropped;
        await _retryPendingDeletes(retryPendingDeletes);
        return current();
      });
      if (!replace || !current()) return;
      final SampledImage sampled = await decoder(bytes);
      if (!current()) return;
      final ui.Image image = await _upload(
        sampled.rgba,
        sampled.width,
        sampled.height,
      );
      if (!current()) {
        image.dispose();
        return;
      }
      _photo = image;
      _crop = const PageTryCrop();
      _cropEdited = false;
      _initialCorners = PageTryCrop.fullPhoto;
      _stage = PageTryStage.crop;
      final findCorners = _findCorners;
      if (findCorners == null) return;
      _detectingCorners = true;
      notifyListeners();
      try {
        final suggestion = await findCorners(sampled);
        if (current() && !_cropEdited && suggestion != null) {
          _initialCorners = List.unmodifiable([
            for (final p in suggestion.quad)
              ui.Offset(p.x / (sampled.width - 1), p.y / (sampled.height - 1)),
          ]);
          _initialAppliedCorners = List.unmodifiable([
            for (final p in suggestion.appliedQuad)
              ui.Offset(p.x / (sampled.width - 1), p.y / (sampled.height - 1)),
          ]);
          _cornersDetected = suggestion.evidence == PageQuadEvidence.paper;
          _crop = PageTryCrop(corners: _initialCorners);
        }
      } catch (_) {
        // The full photo remains available for manual cropping.
      }
    } catch (_) {
      if (current()) _notice = PageTryNotice.decodeFailed;
    } finally {
      if (current()) {
        _detectingCorners = false;
        _busy = false;
        notifyListeners();
      }
    }
  }

  void beginCropEdit() {
    if (canEditCrop) _cropEdited = true;
  }

  void setCrop(PageTryCrop value) {
    if (!canEditCrop) return;
    beginCropEdit();
    _crop = value;
    notifyListeners();
  }

  /// Puts the crop back as it started: the corners on the detected page (or
  /// the photo's edges) and the photo not turned.
  void resetCrop() {
    if (!cropChanged) return;
    setCrop(PageTryCrop(corners: _initialCorners));
  }

  /// Crop used to render the photo, including any safe automatic inset.
  PageTryCrop get cropForSampling {
    final crop = _crop;
    if (listEquals(_initialCorners, _initialAppliedCorners)) return crop;
    final suggested = PageTryCrop(corners: _initialCorners)
        .turned(crop.quarterTurns)
        .corners;
    // Repeated turns can round-trip normalized coordinates with tiny errors.
    final matches =
        crop.corners.length == suggested.length &&
        crop.corners.indexed.every(
          (entry) => (entry.$2 - suggested[entry.$1]).distanceSquared < 1e-16,
        );
    if (!matches) return crop;
    return PageTryCrop(corners: _initialAppliedCorners)
        .turned(crop.quarterTurns);
  }

  /// Cuts the photo as the crop says and previews its zones.
  Future<void> processCrop() async {
    final ui.Image? photo = _photo;
    if (photo == null || _busy) return;
    _busy = true;
    _notice = null;
    notifyListeners();
    final int generation = _generation;
    try {
      final page = await renderPageTryCrop(photo, cropForSampling);
      LineArtEngine? started = _engine;
      if (started == null) {
        started = await _startEngine();
        if (generation != _generation) {
          await started.dispose();
          return;
        }
        _engine = started;
      }
      final LineArtEngine engine = started;
      // The cut photo, for the reveal; uploaded before the engine takes the
      // pixels. Without it the preview simply appears.
      ui.Image? cut;
      try {
        cut = await _upload(page.rgba, page.width, page.height);
      } catch (_) {
        cut = null;
      }
      final PreviewResult result;
      final ui.Image image;
      try {
        result = await engine.preview(
          page.rgba,
          page.width,
          page.height,
          params: _params(),
        );
        image = await _upload(result.rgba, result.width, result.height);
      } catch (_) {
        cut?.dispose();
        rethrow;
      }
      if (generation != _generation) {
        image.dispose();
        cut?.dispose();
        return;
      }
      _previewImage?.dispose();
      _previewImage = image;
      releaseRevealPhoto();
      _revealPhoto = cut;
      _zoneCount = result.zoneCount;
      _drawingCutOff = result.cutOffDrawing != null;
      _stage = PageTryStage.preview;
    } catch (_) {
      if (generation == _generation) _notice = PageTryNotice.previewFailed;
    }
    if (generation == _generation) {
      _busy = false;
      notifyListeners();
    }
  }

  /// Goes back to the crop, keeping it as it was.
  void backToCrop() {
    if (_stage != PageTryStage.preview) return;
    releaseRevealPhoto();
    _drawingCutOff = false;
    // A slider update still in flight must not write its result back.
    _previewToken++;
    _previewBusy = false;
    _stage = PageTryStage.crop;
    notifyListeners();
  }

  LineArtParams _params() =>
      LineArtParams(bradleyT: pageTryBradleyT[_intensity], k: _closing);

  /// Moves a slider of the preview and refreshes the zones. Only the latest
  /// request counts: a newer one supersedes the older.
  Future<void> setPreview({int? intensity, int? closing}) async {
    final LineArtEngine? engine = _engine;
    if (engine == null || _stage != PageTryStage.preview) return;
    final bool cleanAgain = intensity != null && intensity != _intensity;
    final bool closeAgain = closing != null && closing != _closing;
    if (!cleanAgain && !closeAgain) return;
    _intensity = intensity ?? _intensity;
    _closing = closing ?? _closing;
    final int token = ++_previewToken;
    final int generation = _generation;
    _previewBusy = true;
    _notice = null;
    notifyListeners();
    try {
      final PreviewResult result = cleanAgain
          ? await engine.updatePreview(params: _params())
          : await engine.updatePreview(k: _closing);
      final ui.Image image = await _upload(
        result.rgba,
        result.width,
        result.height,
      );
      if (generation != _generation || token != _previewToken) {
        image.dispose();
        return;
      }
      _previewImage?.dispose();
      _previewImage = image;
      _zoneCount = result.zoneCount;
      _drawingCutOff = result.cutOffDrawing != null;
    } on PreviewSupersededException {
      return;
    } catch (_) {
      if (generation == _generation && token == _previewToken) {
        _notice = PageTryNotice.previewFailed;
      }
    } finally {
      if (generation == _generation && token == _previewToken) {
        _previewBusy = false;
        notifyListeners();
      }
    }
  }

  /// Fixes the gap closing, releases the photo and opens the page for paint.
  Future<void> startPainting() async {
    final LineArtEngine? engine = _engine;
    if (engine == null || _stage != PageTryStage.preview || _busy) return;
    _busy = true;
    _notice = null;
    notifyListeners();
    final int generation = _generation;
    try {
      final PageReady page = await engine.commit();
      if (generation != _generation) return;
      _releasePhoto();
      _previewImage?.dispose();
      _previewImage = null;
      _drawingCutOff = false;
      _previewToken++;
      _previewBusy = false;
      _openPage(page, revision: 0);
      _baseline = <int, String>{};
      _baselineColors = <int, int>{};
      _prefilledZones = page.prefilledZones;
      _prefillDecision = hasPrefilledZones
          ? PageTryColorDecision.pending
          : null;
      _stage = PageTryStage.paint;
      _busy = false;
      _scheduleDraft(markUnsaved: false);
      notifyListeners();
      await _loadTiles(engine, page, generation);
    } catch (_) {
      if (generation == _generation) {
        _busy = false;
        _notice = PageTryNotice.previewFailed;
        notifyListeners();
      }
    }
  }

  void _openPage(PageReady page, {required int revision}) {
    _pageWidth = page.width;
    _pageHeight = page.height;
    _zoneCount = page.zoneCount;
    _zoneAreas = page.zoneAreas;
    _appliedRevision = revision;
    _paintRevision = revision;
  }

  // ---------------------------------------------------------------------------
  // Tiles
  // ---------------------------------------------------------------------------

  Future<void> _loadTiles(
    LineArtEngine engine,
    PageReady page,
    int generation,
  ) {
    final int load = ++_tileLoad;
    _loadingTiles = true;
    final Future<void> loaded = _queuePaint(() async {
      if (generation != _generation || load != _tileLoad) return;
      try {
        await _refreshTiles(engine, page, generation);
      } catch (_) {
        if (generation == _generation && load == _tileLoad) {
          _notice = PageTryNotice.paintFailed;
        }
      } finally {
        if (generation == _generation && load == _tileLoad) {
          _loadingTiles = false;
          notifyListeners();
        }
      }
    });
    notifyListeners();
    return loaded;
  }

  Set<int>? _highlightZones(String? id) => id == null
      ? null
      : <int>{
          for (final MapEntry<int, String> entry in _zoneMarkers.entries)
            if (PageTryDraft.markerId(entry.value) == id) entry.key,
        };

  bool _usesMarker(String? id) =>
      id != null &&
      _zoneMarkers.values.any(
        (String value) => PageTryDraft.markerId(value) == id,
      );

  // Only publish once the whole change is ready. The previous textures plus
  // one staged replacement per coordinate are the only images held.
  Future<void> _refreshTiles(
    LineArtEngine engine,
    PageReady page,
    int generation, {
    List<RgbaTile> normalTiles = const <RgbaTile>[],
  }) async {
    final int load = _tileLoad;
    final PageTryView view = _view;
    final Set<int>? highlight = _highlightZones(_highlightedMarkerId);
    bool current() =>
        generation == _generation && load == _tileLoad && !_suspending;
    if (!current()) return;
    final coordinates = <TileCoordinates>{
      ..._pendingTiles,
      for (final TileCoordinates tile in page.tiles)
        if (_tilesView != view || !_tiles.containsKey(tile)) tile,
    };
    if (_tilesView == view && !setEquals(_tilesHighlight, highlight)) {
      coordinates.addAll(
        await engine.tilesChangedByHighlight(_tilesHighlight, highlight),
      );
      if (!current()) return;
    }
    final all = coordinates.toList();
    final ready = <TileCoordinates, ui.Image>{};
    final available = <TileCoordinates, RgbaTile>{
      if (highlight == null && view.simulation == null)
        for (final RgbaTile tile in normalTiles) tile.coordinates: tile,
    };
    try {
      for (var i = 0; i < all.length; i += _tileBatch) {
        final batch = all.skip(i).take(_tileBatch);
        final List<TileCoordinates> missing = [
          for (final TileCoordinates tile in batch)
            if (!available.containsKey(tile)) tile,
        ];
        final List<RgbaTile> rgba = <RgbaTile>[
          for (final TileCoordinates tile in batch)
            if (available[tile] case final RgbaTile rendered) rendered,
          if (missing.isNotEmpty)
            ...await engine.tiles(
              missing,
              highlightedZones: highlight,
              simulation: view.simulation,
            ),
        ];
        if (!current()) return;
        final List<ui.Image> images = await _uploadTiles(rgba);
        for (var j = 0; j < rgba.length; j++) {
          ready[rgba[j].coordinates] = images[j];
        }
        if (!current()) return;
      }
      _putTiles(ready);
      ready.clear();
      _pendingTiles.clear();
      _tilesView = view;
      _tilesHighlight = highlight;
      _appliedRevision = _paintRevision;
    } finally {
      for (final ui.Image image in ready.values) {
        image.dispose();
      }
    }
  }

  Future<List<ui.Image>> _uploadTiles(List<RgbaTile> tiles) async {
    Future<List<ui.Image>> upload() => Future.wait(<Future<ui.Image>>[
      for (final RgbaTile tile in tiles)
        Future<ui.Image>.sync(
          () => _uploadTile(tile.rgba, tile.width, tile.height),
        ),
    ], cleanUp: (ui.Image image) => image.dispose());
    try {
      return await upload();
    } catch (_) {
      // A failed batch never replaces the tiles. Retry it as a whole.
      return upload();
    }
  }

  void _putTiles(Map<TileCoordinates, ui.Image> images) {
    for (final MapEntry<TileCoordinates, ui.Image> entry in images.entries) {
      _tiles.remove(entry.key)?.dispose();
      _tiles[entry.key] = entry.value;
    }
  }

  void _disposeTiles() {
    final List<ui.Image> images = _tiles.values.toList();
    _tiles.clear();
    _tilesView = PageTryView.normal;
    _tilesHighlight = null;
    for (final ui.Image image in images) {
      image.dispose();
    }
  }

  // ---------------------------------------------------------------------------
  // Paint
  // ---------------------------------------------------------------------------

  void setTool(PageTryTool value) {
    if (_tool == value) return;
    _tool = value;
    notifyListeners();
  }

  /// Matches detected zones to the user's markers and fills them as one edit.
  /// With no usable markers in the current source, the decision stays pending.
  Future<PageTryColorResult> keepColors() async {
    final generation = _generation;
    final engine = _engine;
    if (colorEditsBusy) return PageTryColorResult.busy;
    if (engine == null || !prefillDecisionPending) {
      return PageTryColorResult.stale;
    }
    try {
      while (true) {
        final loading = _collectionLoad;
        if (loading != null) await loading;
        if (!identical(loading, _collectionLoad)) continue;
        if (colorEditsBusy) return PageTryColorResult.busy;
        if (generation != _generation || !prefillDecisionPending) {
          return PageTryColorResult.stale;
        }
        final mine = _collection?.mine;
        final matches = await compute(_matchPrefill, (
          zones: _prefilledZones,
          markers: mine != null && mine.isNotEmpty ? mine : sourceColors,
        ));
        if (!identical(loading, _collectionLoad)) continue;
        if (colorEditsBusy) return PageTryColorResult.busy;
        if (generation != _generation || !prefillDecisionPending) {
          return PageTryColorResult.stale;
        }
        if (matches.isEmpty) return PageTryColorResult.noMarkers;
        return await _edit(
          () => engine.paintZones({
            for (final entry in matches.entries)
              entry.key: pageTryColorInt(entry.value),
          }),
          kind: _Edit.edit,
          automaticallyMatched: matches,
          matchedCollection: loading,
        );
      }
    } catch (_) {
      return PageTryColorResult.failed;
    }
  }

  /// Keeps the page blank and records the choice without creating an edit.
  Future<void> startBlank() async {
    if (_blockingPaintEdits || colorEditsBusy || !prefillDecisionPending) {
      return;
    }
    final generation = _generation;
    await _queuePaint(() async {
      if (generation != _generation ||
          colorEditsBusy ||
          !prefillDecisionPending) {
        return;
      }
      _prefillDecision = PageTryColorDecision.startBlank;
      _scheduleDraft(markUnsaved: false);
      notifyListeners();
    });
  }

  /// The zones of the page in reading order, for a screen reader: `null` until
  /// [loadZones] has them.
  List<PageZone>? get zones => _zones;

  /// Asks the engine for [zones], once for each page.
  Future<void> loadZones() async {
    final engine = _engine;
    if (_zones != null || _loadingZones || !hasPage) return;
    if (engine == null || engine.isClosed) return;
    _loadingZones = true;
    final generation = _generation;
    try {
      final zones = await engine.zoneList();
      if (generation != _generation) return;
      _zones = zones;
      notifyListeners();
    } on LineArtEngineException {
      // The page was released: it is asked again when it is back.
    } finally {
      _loadingZones = false;
    }
  }

  /// What is on [zone]: `null` while it is unpainted. The marker is `null` when
  /// the catalogue lost it or has yet to load.
  ({MarkerColor? marker})? paintOfZone(int zone) {
    final assignment = _zoneMarkers[zone];
    return assignment == null
        ? null
        : (marker: _markerById(PageTryDraft.markerId(assignment)));
  }

  MarkerColor? _markerById(String id) =>
      _paintMarkers[id] ??
      _collection?.catalogues.values
          .expand((colors) => colors)
          .where((marker) => marker.colorId == id)
          .firstOrNull ??
      sourceColors.where((marker) => marker.colorId == id).firstOrNull;

  /// Resolves the painted zone as a tap would. Unpainted points return null.
  /// If the catalogue has yet to load or lost the marker, its ID still works.
  Future<PageTryZoneMarker?> markerAt(int x, int y) async {
    final engine = _engine;
    if (engine == null || engine.isClosed || !_isOnPage(x, y)) return null;
    final generation = _generation;
    try {
      return await _queuePaint(() async {
        if (generation != _generation || engine.isClosed) return null;
        final zone = await engine.resolveZone(point: (x: x, y: y));
        if (generation != _generation) return null;
        final assignment = _zoneMarkers[zone];
        if (zone == null || assignment == null) return null;
        final id = PageTryDraft.markerId(assignment);
        final marker = _markerById(id);
        return (
          generation: generation,
          zone: zone,
          point: (x: x, y: y),
          markerId: id,
          marker: marker,
          automaticallyMatched: PageTryDraft.isAutomaticMarker(assignment),
        );
      });
    } on LineArtEngineException {
      return null;
    }
  }

  /// Paints the zone with an explicit marker, regardless of the active tool.
  Future<PageTryColorResult> replaceMarkerAt(
    PageTryZoneMarker inspected,
    MarkerColor marker,
  ) async {
    final engine = _engine;
    final result = colorEditsBusy
        ? PageTryColorResult.busy
        : engine == null
        ? PageTryColorResult.stale
        : await _edit(
            () => engine.paintZones({inspected.zone: pageTryColorInt(marker)}),
            remember: marker,
            kind: _Edit.edit,
            point: inspected.point,
            inspected: inspected,
          );
    final notice = switch (result) {
      PageTryColorResult.busy => PageTryNotice.markerReplacementUnavailable,
      PageTryColorResult.stale => PageTryNotice.markerReplacementStale,
      _ => null,
    };
    if (notice != null && !_disposed) {
      _notice = notice;
      notifyListeners();
    }
    return result;
  }

  bool _isOnPage(int x, int y) =>
      hasPage && x >= 0 && y >= 0 && x < _pageWidth && y < _pageHeight;

  /// Taps the pixel ([x], [y]) of the page: paints its zone with the marker
  /// chosen, or clears it with the eraser.
  Future<void> tapAt(int x, int y) async {
    final LineArtEngine? engine = _engine;
    final MarkerColor? marker = _selected;
    if (engine == null || !_isOnPage(x, y)) return;
    final bool erase = _tool == PageTryTool.erase;
    if (!erase && marker == null) return;
    await _edit(
      () => erase
          ? engine.erase(x, y)
          : engine.tap(x, y, pageTryColorInt(marker!)),
      remember: erase ? null : marker,
      kind: _Edit.edit,
      point: (x: x, y: y),
    );
  }

  /// Paints the background of the page with the marker chosen.
  Future<void> fillBackground() async {
    final LineArtEngine? engine = _engine;
    final MarkerColor? marker = _selected;
    if (engine == null || marker == null || !hasBackground) {
      return;
    }
    await _edit(
      () => engine.fillBackground(pageTryColorInt(marker)),
      remember: marker,
      kind: _Edit.edit,
    );
  }

  Future<void> undo() async {
    final LineArtEngine? engine = _engine;
    if (engine == null || !canUndo) return;
    await _edit(engine.undo, kind: _Edit.undo);
  }

  Future<void> redo() async {
    final LineArtEngine? engine = _engine;
    if (engine == null || !canRedo) return;
    await _edit(engine.redo, kind: _Edit.redo);
  }

  Future<PageTryColorResult> _edit(
    Future<PaintResult> Function() command, {
    MarkerColor? remember,
    required _Edit kind,
    TileCoordinates? point,
    Map<int, MarkerColor>? automaticallyMatched,
    Future<PageTryCollection>? matchedCollection,
    PageTryZoneMarker? inspected,
  }) async {
    if (_blockingPaintEdits || _suspended || _suspending) {
      return PageTryColorResult.busy;
    }
    final int generation = _generation;
    try {
      return await _queuePaint(() async {
        if (generation != _generation) return PageTryColorResult.stale;
        if (prefillDecisionPending != (automaticallyMatched != null)) {
          return PageTryColorResult.stale;
        }
        if (automaticallyMatched != null &&
            !identical(matchedCollection, _collectionLoad)) {
          return PageTryColorResult.busy;
        }
        if ((inspected != null || automaticallyMatched != null) &&
            colorEditsBusy) {
          return PageTryColorResult.busy;
        }
        if (inspected != null) {
          if (inspected.generation != generation) {
            return PageTryColorResult.stale;
          }
          final zone = await _engine!.resolveZone(point: inspected.point);
          final assignment = _zoneMarkers[zone];
          if (generation != _generation ||
              zone != inspected.zone ||
              assignment == null ||
              PageTryDraft.markerId(assignment) != inspected.markerId ||
              PageTryDraft.isAutomaticMarker(assignment) !=
                  inspected.automaticallyMatched) {
            return PageTryColorResult.stale;
          }
          if (colorEditsBusy) return PageTryColorResult.busy;
        }
        if (kind == _Edit.undo && !canUndo || kind == _Edit.redo && !canRedo) {
          return PageTryColorResult.stale;
        }
        _notice = null;
        final PageTryMarkerStep? step = switch (kind) {
          _Edit.edit => null,
          _Edit.undo => _undoMarkers.last,
          _Edit.redo => _redoMarkers.last,
        };
        final PaintResult? result = step?.zone == null ? await command() : null;
        if (generation != _generation) return PageTryColorResult.stale;
        final previous = step?.marker;
        var zones = switch (previous) {
          final Map<int, String?> group => group.keys.toList(),
          _ => result?.zones ?? [if (step?.zone case final int zone) zone],
        };
        if (kind == _Edit.edit && point == null && remember != null) {
          zones = [
            for (final zone in _engine!.page!.backgroundZones)
              if (_zoneMarkers[zone] != remember.colorId ||
                  result!.zones.contains(zone))
                zone,
          ];
        } else if (zones.isEmpty &&
            remember != null &&
            _zoneMarkers.isNotEmpty) {
          final int? resolved = await _engine!.resolveZone(point: point);
          if (generation != _generation) return PageTryColorResult.stale;
          final String? previousMarker = _zoneMarkers[resolved];
          if (previousMarker != null && previousMarker != remember.colorId) {
            zones = [resolved!];
          }
        }
        if (zones.isEmpty && _pendingTiles.isEmpty) {
          return PageTryColorResult.applied;
        }
        if (zones.isNotEmpty) {
          final bool pixelsChanged = result?.changed ?? false;
          final int? retainedPixelEdits = _applyMarker(
            zones,
            pixelsChanged,
            kind,
            automaticallyMatched == null
                ? remember?.colorId
                : {
                    for (final entry in automaticallyMatched.entries)
                      entry.key: PageTryDraft.automaticMarker(
                        entry.value.colorId,
                      ),
                  },
          );
          if (_highlightedMarkerId != null &&
              !_usesMarker(_highlightedMarkerId)) {
            _highlightedMarkerId = null;
          }
          if (automaticallyMatched != null) {
            _prefillDecision = PageTryColorDecision.keepColors;
            _paintMarkers.addEntries(
              automaticallyMatched.values.map(
                (marker) => MapEntry(marker.colorId, marker),
              ),
            );
          }
          if (remember != null) _paintMarkers[remember.colorId] = remember;
          if (retainedPixelEdits != null) {
            await _engine!.retainUndoHistory(retainedPixelEdits);
            if (generation != _generation) return PageTryColorResult.stale;
          }
          // The colours that come with the page are not the user's work: the
          // page starts from them.
          if (automaticallyMatched != null) {
            _baseline = Map<int, String>.of(_zoneMarkers);
            _baselineColors = <int, int>{
              for (final MapEntry<int, MarkerColor> e
                  in automaticallyMatched.entries)
                e.key: pageTryColorInt(e.value),
            };
          }
          _scheduleDraft(markUnsaved: automaticallyMatched == null);
          if (pixelsChanged) _paintRevision = result!.revision;
        }
        final List<RgbaTile> changed = result?.tiles ?? const <RgbaTile>[];
        _pendingTiles.addAll(changed.map((tile) => tile.coordinates));
        final LineArtEngine engine = _engine!;
        await _refreshTiles(
          engine,
          engine.page!,
          generation,
          normalTiles: changed,
        );
        if (generation != _generation) return PageTryColorResult.stale;
        if (zones.isNotEmpty && remember != null) _remember(remember);
        notifyListeners();
        return PageTryColorResult.applied;
      });
    } catch (_) {
      if (generation == _generation) {
        _notice = PageTryNotice.paintFailed;
        notifyListeners();
      }
      return PageTryColorResult.failed;
    }
  }

  int? _applyMarker(
    List<int> zones,
    bool pixelsChanged,
    _Edit kind,
    Object? assignments,
  ) {
    final PageTryMarkerStep previous = (
      zone: pixelsChanged ? null : zones.first,
      marker: zones.length == 1
          ? _zoneMarkers[zones.single]
          : Map<int, String?>.unmodifiable({
              for (final zone in zones) zone: _zoneMarkers[zone],
            }),
    );
    int? retainedPixelEdits;
    final Object? next;
    switch (kind) {
      case _Edit.edit:
        if (pixelsChanged) {
          _redoMarkers.clear();
          _hiddenRedo = 0;
        } else {
          _redoMarkers.removeWhere((step) => step.zone != null);
          _hiddenRedo = _redoMarkers.length;
        }
        _undoMarkers.add(previous);
        final int overflow = _undoMarkers.length - PaintState.maxHistory;
        if (overflow > 0) {
          _undoMarkers.removeRange(0, overflow);
          retainedPixelEdits = _undoMarkers
              .where((step) => step.zone == null)
              .length;
        }
        next = assignments;
      case _Edit.undo:
        _redoMarkers.add(previous);
        next = _undoMarkers.removeLast().marker;
      case _Edit.redo:
        _undoMarkers.add(previous);
        next = _redoMarkers.removeLast().marker;
    }
    for (final zone in zones) {
      final id = next is Map<int, String?> ? next[zone] : next as String?;
      if (id == null) {
        _zoneMarkers.remove(zone);
      } else {
        _zoneMarkers[zone] = id;
      }
    }
    return retainedPixelEdits;
  }

  // Complete a tile load, an edit or a capture before starting the next one.
  // A full load cannot publish a batch read before an undo or redo.
  Future<T> _queuePaint<T>(Future<T> Function() action) {
    final Future<T> next = (_applyChain ?? Future<void>.value()).then(
      (_) => action(),
    );
    _applyChain = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// Looks at the page in grey or as a dichromat does (see [PageTryView]) and
  /// redraws every tile in it.
  Future<void> setView(PageTryView value) async {
    if (value == _view) return;
    _view = value;
    final ColorVisionType? vision = value.vision;
    if (vision != null) _lastVision = vision;
    final LineArtEngine? engine = _engine;
    final PageReady? page = engine?.page;
    if (engine == null ||
        page == null ||
        !hasPage ||
        _suspended ||
        _suspending) {
      notifyListeners();
      return;
    }
    await _loadTiles(engine, page, _generation);
  }

  /// Highlights the zones painted with [colorId] in the current view.
  ///
  /// Null or an ID unused on the page clears the selection.
  Future<void> setHighlight(String? colorId) async {
    final LineArtEngine? engine = _engine;
    final PageReady? page = engine?.page;
    if (engine == null ||
        page == null ||
        !hasPage ||
        _suspended ||
        _suspending) {
      return;
    }
    final String? next = _usesMarker(colorId) ? colorId : null;
    if (_highlightedMarkerId == next &&
        (_loadingTiles || setEquals(_tilesHighlight, _highlightZones(next)))) {
      return;
    }
    _highlightedMarkerId = next;
    await _loadTiles(engine, page, _generation);
  }

  // ---------------------------------------------------------------------------
  // Leaving and coming back
  // ---------------------------------------------------------------------------

  /// Releases the original photo and every texture, keeping what rebuilds the
  /// page: the engine's snapshot. A photo that is not a painted page yet
  /// (crop, preview) cannot be rebuilt and is dropped.
  Future<void> suspend({bool leaving = false}) {
    if (_picking && !leaving) return Future<void>.value();
    _photoRequest++;
    _picking = false;
    // A draft write may hold the lifecycle queue while it waits for paint.
    // Invalidate exports as soon as suspension is requested.
    _pendingSuspensions++;
    return _chain(() async {
      try {
        await _suspend();
      } finally {
        _pendingSuspensions--;
      }
    });
  }

  Future<void> _suspend() async {
    if (_disposed) return;
    if (_suspended) {
      await _writeDraft();
      return;
    }
    _view = PageTryView.normal;
    _highlightedMarkerId = null;
    _tileLoad++;
    final LineArtEngine? engine = _engine;
    if (_stage == PageTryStage.paint && engine != null && !engine.isClosed) {
      final int generation = _generation;
      _suspending = true;
      notifyListeners();
      try {
        _snapshot = await capturePage();
        if (generation != _generation) return;
        _suspended = true;
      } catch (_) {
        if (generation != _generation) return;
        _snapshot = null;
        _notice = PageTryNotice.paintFailed;
        _stage = PageTryStage.capture;
      } finally {
        _suspending = false;
        _cancelDraftTimers();
      }
      _generation++;
      _busy = false;
      _loadingTiles = false;
      _engine = null;
      // The textures go first: they are what takes the memory on screen.
      _disposeTiles();
      _pendingTiles.clear();
      notifyListeners();
      await _writeDraft();
      await engine.dispose();
    } else if (_stage == PageTryStage.crop || _stage == PageTryStage.preview) {
      await _dropPage();
      _notice = PageTryNotice.photoDiscarded;
    } else if (_stage == PageTryStage.paint) {
      // The engine died: there is nothing left to rebuild.
      await _dropPage();
      _notice = PageTryNotice.paintFailed;
    } else {
      await _dropPage();
    }
    if (!_disposed) notifyListeners();
  }

  /// Rebuilds the page released by [suspend].
  Future<void> resume() => _chain(() async {
    await _resume();
    // A draft that could not be written is tried again at once.
    if (_draftFailures > 0 &&
        _draftDirty &&
        hasPage &&
        !_disposed &&
        !_draftWriteQueued) {
      _queueDraftWrite();
    }
  });

  Future<void> _resume() async {
    if (!_suspended) return;
    final PageTryDraft? snapshot = _snapshot;
    if (snapshot == null) {
      _suspended = false;
      _stage = PageTryStage.capture;
      notifyListeners();
      return;
    }
    await _restoreFrom(snapshot);
  }

  /// Opens a standalone snapshot without taking ownership of the draft file.
  Future<void> restoreFrom(LineArtSnapshot snapshot) => _chain(() async {
    await _dropPage();
    await _restoreFrom(PageTryDraft.fromSnapshot(snapshot));
    _unsavedPage = hasPage;
  });

  /// Restores a draft read from the store.
  Future<void> restoreDraft(
    PageTryDraft draft, {
    bool persist = false,
    bool Function()? canReplace,
  }) => _chain(() async {
    if (canReplace?.call() == false) return;
    await _dropPage();
    await _restoreFrom(draft);
    if (!hasPage) return;
    _entryId = draft.entryId;
    _basePaintedPhoto = draft.basePaintedPhoto;
    _unsavedPage = draft.hasUnsavedChanges;
    // A draft read from the store is still there until something clears it.
    _storedDraft = _draftStore != null;
    if (persist) {
      _scheduleDraft(markUnsaved: false);
      await _writeDraft();
    }
  });

  /// Opens the saved page and applies [draftCleanup] to the draft it replaces.
  Future<void> openDiaryPage(
    String id,
    String paintedPhoto,
    PageTryDraft page, {
    PageTryDraftCleanup draftCleanup = PageTryDraftCleanup.owned,
    Future<void> Function()? retryPendingDeletes,
    bool Function()? canReplace,
  }) => _chain(() async {
    if (!await _dropPageForReplacement(
      draftCleanup: draftCleanup,
      retryPendingDeletes: retryPendingDeletes,
      canReplace: canReplace,
    )) {
      return;
    }
    await _restoreFrom(page);
    if (hasPage) {
      _entryId = id;
      _basePaintedPhoto = paintedPhoto;
      // The saved page is where it starts from.
      _baseline = Map<int, String>.of(_zoneMarkers);
      _baselineColors = page.colors;
    }
  });

  /// Keeps the draft after the user chose it over the restored Diary page.
  Future<void> rebaseDiaryDraft(
    String paintedPhoto, {
    bool Function()? canReplace,
  }) => _chain(() async {
    if (canReplace?.call() == false) return;
    _basePaintedPhoto = paintedPhoto;
    // The draft was chosen over the page now in the Diary: it is a change to
    // that page, whatever it was based on.
    _baseline = null;
    _baselineColors = null;
    _snapshot = _snapshot?.forEntry(
      _entryId!,
      basePaintedPhoto: paintedPhoto,
      dropBaseline: true,
    );
    _scheduleDraft();
    await _writeDraft();
  });

  /// Keeps the paint and history as a new page when its Diary link is gone.
  Future<void> detachDiaryDraft({bool Function()? canReplace}) => _chain(
    () async {
      if (canReplace?.call() == false) return;
      _entryId = null;
      _basePaintedPhoto = null;
      // No longer a page of the Diary: it starts from blank, and what is on it
      // is not saved anywhere.
      _baseline = <int, String>{};
      _baselineColors = <int, int>{};
      _snapshot = _snapshot?.forEntry(
        null,
        baseline: _baseline,
        baselineColors: _baselineColors,
      );
      _scheduleDraft();
      await _writeDraft();
    },
  );

  Future<void> _restoreFrom(PageTryDraft draft) async {
    final LineArtSnapshot snapshot = draft.snapshot;
    final int generation = ++_generation;
    _busy = true;
    if (!_suspended || _notice != PageTryNotice.markerReplacementUnavailable) {
      _notice = null;
    }
    notifyListeners();
    try {
      final LineArtEngine engine = await _restoreEngine(snapshot);
      if (generation != _generation) {
        await engine.dispose();
        return;
      }
      final PageReady page = engine.page!;
      _engine = engine;
      _snapshot = null;
      _suspended = false;
      _stage = PageTryStage.paint;
      _zoneMarkers
        ..clear()
        ..addAll(draft.markerAssignments);
      _prefilledZones = draft.prefilledZones;
      _prefillDecision = draft.prefillDecision;
      _undoMarkers
        ..clear()
        ..addAll(draft.undoMarkers);
      _redoMarkers
        ..clear()
        ..addAll(draft.redoMarkers);
      _hiddenRedo = draft.hiddenRedo;
      _baseline = draft.baseline;
      _baselineColors = draft.baselineColors;
      _openPage(page, revision: snapshot.paintState['revision']! as int);
      _busy = false;
      notifyListeners();
      await _loadTiles(engine, page, generation);
    } catch (_) {
      if (generation == _generation) {
        _busy = false;
        _suspended = false;
        _snapshot = null;
        _stage = PageTryStage.capture;
        _notice = PageTryNotice.paintFailed;
        notifyListeners();
      }
    }
  }

  /// The snapshot of the painted page, for the draft: taken from the engine
  /// when it is running, otherwise the one kept by [suspend].
  Future<LineArtSnapshot?> captureSnapshot() async {
    try {
      return (await capturePage())?.snapshot;
    } catch (_) {
      return null;
    }
  }

  /// Captures the live page identity for an export and its UI handoff.
  bool Function() pageExportGuard() {
    final engine = _engine;
    final generation = _generation;
    return () =>
        !_disposed &&
        _pendingSuspensions == 0 &&
        !_suspended &&
        _stage == PageTryStage.paint &&
        generation == _generation &&
        engine?.page != null &&
        identical(engine, _engine);
  }

  /// Renders the running page and optionally captures its editable draft.
  /// The paint queue keeps marker-only changes ordered with the pixel state.
  Future<({Uint8List png, PageTryDraft? draft})?> exportPage({
    required bool includeSnapshot,
    bool requirePaint = false,
    bool Function()? wanted,
  }) async {
    final engine = _engine;
    final pageIsCurrent = pageExportGuard();
    bool current() => pageIsCurrent() && (wanted?.call() ?? true);
    if (engine == null || engine.isClosed || !pageIsCurrent()) return null;
    return _queuePaint(() async {
      if (engine.isClosed || !current() || (requirePaint && !hasPaint)) {
        return null;
      }
      try {
        final result = await engine.exportPng(includeSnapshot: includeSnapshot);
        if (engine.isClosed || !current()) return null;
        if (result.revision != _paintRevision) {
          throw const LineArtEngineException(
            'The export revision is out of sync.',
          );
        }
        return (
          png: result.png,
          draft: includeSnapshot ? _draftFor(result.snapshot!) : null,
        );
      } on LineArtEngineException {
        if (!current()) return null;
        rethrow;
      }
    });
  }

  /// Captures the engine's paint and the corresponding marker identities.
  Future<PageTryDraft?> capturePage() async {
    final LineArtEngine? engine = _engine;
    if (engine != null && _stage == PageTryStage.paint && !engine.isClosed) {
      final int generation = _generation;
      return _queuePaint(() async {
        if (generation != _generation) return null;
        final LineArtSnapshot snapshot = await engine.snapshot();
        if (generation != _generation) return null;
        return _draftFor(snapshot);
      });
    }
    return _snapshot;
  }

  PageTryDraft _draftFor(LineArtSnapshot snapshot) => PageTryDraft(
    snapshot,
    markers: _zoneMarkers,
    undoMarkers: _undoMarkers,
    redoMarkers: _redoMarkers,
    hiddenRedo: _hiddenRedo,
    entryId: _entryId,
    basePaintedPhoto: _basePaintedPhoto,
    hasUnsavedChanges: _unsavedPage,
    prefillDecision: _prefillDecision,
    prefilledZones: _prefilledZones,
    baseline: _baseline,
    baselineColors: _baselineColors,
  );

  Future<PageTryDraft?> readDraft() =>
      _chain(() async => canOfferDraft ? _draftStore!.read() : null);

  void _scheduleDraft({bool markUnsaved = true}) {
    if (markUnsaved) _unsavedPage = true;
    if (_disposed || _draftStore == null) return;
    _draftDirty = true;
    _draftRevision++;
    if (_draftWriteQueued) return;
    _draftDeadline ??= Timer(const Duration(seconds: 8), _queueDraftWrite);
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 1500), _queueDraftWrite);
  }

  void _cancelDraftTimers() {
    _draftTimer?.cancel();
    _draftTimer = null;
    _draftDeadline?.cancel();
    _draftDeadline = null;
    _draftRetry?.cancel();
    _draftRetry = null;
  }

  void _forgetDraftFailures() {
    _draftFailures = 0;
    _draftWarning = false;
  }

  void _queueDraftWrite() {
    _cancelDraftTimers();
    if (_disposed) return;
    _draftWriteQueued = true;
    unawaited(
      _chain(() {
        _draftWriteQueued = false;
        return _writeDraft();
      }),
    );
  }

  Future<void> _writeDraft({bool leaving = false}) async {
    _cancelDraftTimers();
    final PageTryDraftStore? store = _draftStore;
    if (_disposed || store == null || !_draftDirty) return;
    final int revision = _draftRevision;
    _draftWriting = true;
    try {
      final PageTryDraft? draft = await capturePage();
      if (draft == null) return;
      await store.write(draft);
      _storedDraft = true;
      if (_draftRevision == revision) _draftDirty = false;
      _forgetDraftFailures();
    } catch (_) {
      // The page stays in memory and the last good draft in the store. While
      // the page is open it is tried again; otherwise, when it comes back.
      _draftFailures++;
      if (leaving || _suspended || _draftFailures > 1) _draftWarning = true;
      if (!_suspended && !_disposed) {
        final int wait = _draftFailures.clamp(1, _draftRetryWaits.length) - 1;
        _draftRetry = Timer(_draftRetryWaits[wait], _queueDraftWrite);
      }
    } finally {
      _draftWriting = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<String> updateDiaryPage(
    ArtworkDiaryRepository diary,
    PageTryDraft page,
    Uint8List photo,
    Iterable<String> markerIds,
  ) => _chain(() async {
    final String? id = page.entryId;
    final String? revision = page.basePaintedPhoto;
    if (id == null || id != _entryId || revision == null) {
      throw StateError('The page is not linked to the current Diary revision');
    }
    return diary.repaint(
      id,
      photo,
      page,
      markerIds,
      expectedPaintedPhoto: revision,
    );
  });

  /// Called once the Diary has saved this page, whether new or updated.
  Future<void> markDiarySaved(
    String id,
    String paintedPhoto, {
    Future<void> Function()? retryPendingDeletes,
  }) => _chain(() async {
    if (!hasPage) return;
    _entryId = id;
    _basePaintedPhoto = paintedPhoto;
    _baseline = Map<int, String>.of(_zoneMarkers);
    try {
      _baselineColors = (await capturePage())?.colors;
    } catch (_) {
      _baselineColors = null;
    }
    _snapshot = _snapshot?.forEntry(
      id,
      basePaintedPhoto: paintedPhoto,
      hasUnsavedChanges: false,
      baseline: _baseline,
      baselineColors: _baselineColors,
    );
    _unsavedPage = false;
    try {
      if (_storedDraft) {
        await _clearDraft(retryPendingDeletes: retryPendingDeletes);
      } else {
        await _retryPendingDeletes(retryPendingDeletes);
      }
      _cancelDraftTimers();
      _draftDirty = false;
      _forgetDraftFailures();
    } catch (_) {
      // Link the retained copy to the saved revision as a clean draft.
      _draftDirty = true;
      await _writeDraft();
      rethrow;
    }
  });

  Future<void> _clearDraft({
    Future<void> Function()? retryPendingDeletes,
  }) async {
    final PageTryDraftStore? store = _draftStore;
    await store?.clear();
    _storedDraft = false;
    await _retryPendingDeletes(retryPendingDeletes);
  }

  Future<void> _retryPendingDeletes(Future<void> Function()? retry) async {
    if (_draftStore == null || retry == null) return;
    try {
      await retry();
    } catch (_) {
      // The Diary keeps pending files for a later retry.
    }
  }

  /// Starts again with no page: the photo, the zones and the paint are gone.
  /// The markers chosen and the recent ones stay.
  Future<void> discard({
    PageTryDraftCleanup draftCleanup = PageTryDraftCleanup.owned,
    Future<void> Function()? retryPendingDeletes,
    bool Function()? canReplace,
  }) => _chain(() async {
    if (!await _dropPageForReplacement(
      draftCleanup: draftCleanup,
      retryPendingDeletes: retryPendingDeletes,
      canReplace: canReplace,
    )) {
      return;
    }
    _notice = null;
    notifyListeners();
  });

  Future<bool> _dropPageForReplacement({
    required PageTryDraftCleanup draftCleanup,
    Future<void> Function()? retryPendingDeletes,
    bool Function()? canReplace,
  }) async {
    if (canReplace?.call() == false) return false;
    final bool owned = _storedDraft;
    if (draftCleanup == PageTryDraftCleanup.confirmed ||
        draftCleanup == PageTryDraftCleanup.superseded ||
        (draftCleanup == PageTryDraftCleanup.owned && owned)) {
      final PageTryDraftStore? store = _draftStore;
      // A cold draft may be the only copy when Back cancels the replacement.
      final PageTryDraft? draft = canReplace == null
          ? null
          : await store?.read();
      if (canReplace?.call() == false) return false;
      await _clearDraft(retryPendingDeletes: retryPendingDeletes);
      if (canReplace?.call() == false) {
        if (draft != null) {
          try {
            await store!.write(draft);
            _storedDraft = owned;
          } catch (_) {
            if (hasPage) _scheduleDraft(markUnsaved: false);
            _notice = PageTryNotice.draftDeleteFailed;
            notifyListeners();
          }
        }
        return false;
      }
    }
    await _dropPage();
    return true;
  }

  Future<void> _dropPage({bool loadingPhoto = false}) async {
    _cancelDraftTimers();
    _forgetDraftFailures();
    _draftDirty = false;
    _storedDraft = false;
    _entryId = null;
    _basePaintedPhoto = null;
    _unsavedPage = false;
    _generation++;
    final LineArtEngine? engine = _engine;
    _engine = null;
    _releasePhoto();
    _previewImage?.dispose();
    _previewImage = null;
    _drawingCutOff = false;
    _previewBusy = false;
    _previewToken++;
    _disposeTiles();
    _pendingTiles.clear();
    _snapshot = null;
    _suspended = false;
    _loadingTiles = false;
    _busy = loadingPhoto;
    _stage = PageTryStage.capture;
    _pageWidth = 0;
    _pageHeight = 0;
    _zoneCount = 0;
    _appliedRevision = 0;
    _paintRevision = 0;
    _zoneAreas = const <int>[];
    _zones = null;
    _zoneMarkers.clear();
    _paintMarkers.clear();
    _prefilledZones = const [];
    _prefillDecision = null;
    _undoMarkers.clear();
    _baseline = null;
    _baselineColors = null;
    _redoMarkers.clear();
    _hiddenRedo = 0;
    // A new page never waits for the work of the one it replaces.
    _applyChain = null;
    _tool = PageTryTool.paint;
    _view = PageTryView.normal;
    _highlightedMarkerId = null;
    _crop = const PageTryCrop();
    _intensity = 1;
    _closing = 1;
    notifyListeners();
    await engine?.dispose();
  }

  void _releasePhoto() {
    releaseRevealPhoto();
    _photo?.dispose();
    _photo = null;
    _cornersDetected = false;
    _initialAppliedCorners = PageTryCrop.fullPhoto;
    _detectingCorners = false;
    _initialCorners = PageTryCrop.fullPhoto;
  }

  Future<T> _chain<T>(Future<T> Function() action) {
    final Future<T> next = _lifecycle.then((_) => action());
    _lifecycle = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// Clears the notice once the page has shown it.
  void clearNotice() {
    if (_notice == null) return;
    _notice = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Markers
  // ---------------------------------------------------------------------------

  /// Reads the collection of the user. The first time it also chooses where
  /// the markers come from: the user's own, or the whole brand when they own
  /// none, or the palette they came with.
  Future<void> loadCollection(AppScope scope) async {
    final loading = _collectionLoad = PageTryCollection.load(scope);
    final collection = await loading;
    if (_disposed || !identical(loading, _collectionLoad)) return;
    _collection = collection;
    if (!_sourceChosen) {
      _source = collection.mine.isEmpty
          ? PageTrySource.range
          : PageTrySource.mine;
      if (collection.mine.isEmpty) {
        _rangeFilter = PageTryFilter(brand: collection.defaultRangeBrand);
      }
    }
    _repairSelection();
    notifyListeners();
  }

  /// The markers of the source chosen, before any search.
  List<MarkerColor> get sourceColors => pageTrySourceColors(
    _collection,
    _source,
    _mineFilter,
    _rangeFilter,
    _palette,
  );

  /// Goes back to the markers the user owns, as the Tools entry opens: the
  /// page chooses again between them and the whole brand when there is none.
  void chooseOwnMarkers() {
    _sourceChosen = false;
    _source = PageTrySource.mine;
    _mineFilter = PageTryFilter.all;
    notifyListeners();
  }

  void setSource(PageTrySource value) {
    if (value == _source) return;
    _source = value;
    _sourceChosen = true;
    final PageTryCollection? collection = _collection;
    if (value == PageTrySource.range &&
        _rangeFilter.brand == null &&
        collection != null) {
      _rangeFilter = PageTryFilter(brand: collection.defaultRangeBrand);
    }
    notifyListeners();
  }

  void setMineFilter(PageTryFilter value) {
    _mineFilter = value;
    notifyListeners();
  }

  void setRangeFilter(PageTryFilter value) {
    _rangeFilter = value;
    notifyListeners();
  }

  /// Offers [value] as the palette to paint with and picks its first marker.
  void loadPalette(PageTryPalette value) {
    _palette = value;
    if (value.id == null) _tabPalette = value;
    _source = PageTrySource.palette;
    _sourceChosen = true;
    if (value.colors.isNotEmpty) _selected = value.colors.first;
    notifyListeners();
  }

  void selectColor(MarkerColor color) {
    _selected = color;
    notifyListeners();
  }

  void _remember(MarkerColor color) {
    _recents.removeWhere((MarkerColor c) => c.colorId == color.colorId);
    _recents.insert(0, color);
    if (_recents.length > recentLimit) _recents.removeLast();
  }

  /// Keeps the chosen marker when it is still offered, otherwise takes the
  /// first one of the source.
  void _repairSelection() {
    final List<MarkerColor> colors = sourceColors;
    for (final MarkerColor color in colors) {
      if (color.colorId == _selected?.colorId) {
        _selected = color;
        return;
      }
    }
    _selected = colors.firstOrNull;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelDraftTimers();
    _photoRequest++;
    _generation++;
    _highlightedMarkerId = null;
    unawaited(_engine?.dispose());
    _engine = null;
    _releasePhoto();
    _previewImage?.dispose();
    _disposeTiles();
    super.dispose();
  }
}

enum _Edit { edit, undo, redo }

Map<int, MarkerColor> _matchPrefill(
  ({List<PrefilledZone> zones, List<MarkerColor> markers}) input,
) => matchPrefilledZones(input.zones, input.markers);

Future<ui.Image> _upload(Uint8List rgba, int width, int height) async {
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
    rgba,
  );
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
