import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../../app_scope.dart';
import '../../../../core/chart_reading/chart_manifest.dart';
import '../../../../core/chart_reading/chart_reader.dart';
import '../../../../core/chart_reading/mark_snap.dart' show MarkSnap;
import '../../../../core/line_art/page_warp.dart';
import '../../../../core/model/custom_marker.dart';
import '../../../../data/custom_marker_service.dart';
import '../../../../l10n/l10n.dart';
import '../../../icons/ink_icons.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/empty_state.dart';
import '../../../widgets/ink_adaptive.dart';
import '../../../widgets/ink_button.dart';
import '../../../widgets/ink_segmented.dart';
import '../../match/color_sampling.dart';
import '../../match/image_picker_service.dart';
import '../../page_try/crop_rotate_bar.dart';
import '../../page_try/page_try_crop.dart';
import '../../page_try/page_try_crop_view.dart';
import '../custom_widgets.dart';
import 'chart_choose_page.dart';
import 'chart_dialogs.dart';
import 'chart_photo_painter.dart';
import 'chart_read_engine.dart';
import 'chart_reread_page.dart';
import 'chart_review.dart';
import 'chart_review_view.dart';
import 'chart_widgets.dart';

/// Decodes the picked photo for the crop screen. Production uses
/// [decodePhotoForCrop] at 1600 px; tests hand it a fixed image.
typedef ChartPhotoDecoder = Future<DecodedPhoto> Function(Uint8List bytes);

Future<DecodedPhoto> _defaultDecoder(Uint8List bytes) =>
    decodePhotoForCrop(bytes, maxDimension: pageTryMaxSide);

enum _Stage { pick, corners, review }

enum _Filter { all, toCheck }

/// Why the photo did not open.
enum _PickProblem { denied, failed, decode }

/// Steps 2 to 5 of "Print and read a chart" (spec §4.7): a photo of a painted
/// page, its four corners on the black squares, the reading, and the review
/// of its boxes before any colour is saved.
///
/// The photo and its pixels live in memory only while this page is open. A
/// page of another set, a chart this phone did not print, an unreadable
/// strip and a refused photo all stay on the corners screen, in its notice
/// slot, each with the way forward.
class ChartReadPage extends StatefulWidget {
  const ChartReadPage({
    super.key,
    required this.setId,
    this.imagePicker,
    this.engine = const IsolateChartReadEngine(),
    this.decoder = _defaultDecoder,
  });

  final String setId;

  /// Where the photo comes from. Production uses the platform picker; tests
  /// inject a fake.
  final ImagePickerService? imagePicker;

  /// Where the heavy work runs; tests use [DirectChartReadEngine].
  final ChartReadEngine engine;
  final ChartPhotoDecoder decoder;

  /// Key of the page body.
  static const Key pageKey = Key('chart-read-page');

  static Future<void> open(
    BuildContext context,
    String setId, {
    ImagePickerService? imagePicker,
    ChartReadEngine engine = const IsolateChartReadEngine(),
    ChartPhotoDecoder decoder = _defaultDecoder,
  }) => AppScope.push(
    context,
    ChartReadPage(
      setId: setId,
      imagePicker: imagePicker,
      engine: engine,
      decoder: decoder,
    ),
  );

  @override
  State<ChartReadPage> createState() => _ChartReadPageState();
}

class _ChartReadPageState extends State<ChartReadPage> {
  late String _setId = widget.setId;
  late final ImagePickerService _picker =
      widget.imagePicker ?? PlatformImagePickerService();

  _Stage _stage = _Stage.pick;
  _Filter _filter = _Filter.all;
  bool _busy = false;
  _PickProblem? _problem;
  PhotoSource? _deniedSource;

  Uint8List? _bytes;
  DecodedPhoto? _photo;
  PageTryCrop _crop = const PageTryCrop();
  bool _foundMarks = false;
  bool _startTooFar = false;

  /// What the last reading said when it was not a page.
  ChartPageOutcome? _outcome;
  ChartPageChoice? _chosen;
  ChartReview? _review;

  /// Pages saved in this visit, as `manifest:page`.
  final Set<String> _saved = <String>{};

  /// Set when the person confirmed leaving with colours not saved.
  bool _leaveConfirmed = false;

  /// Bumped every time the corners move or the photo changes, so a snap or a
  /// reading that finishes late is ignored.
  int _generation = 0;

  @override
  void dispose() {
    _photo?.image.dispose();
    _review?.dispose();
    super.dispose();
  }

  // ---- photo ---------------------------------------------------------------

  Future<void> _pickPhoto(PhotoSource source) async {
    if (_busy) return;
    hideCustomUndoNotice();
    setState(() {
      _busy = true;
      _problem = null;
    });
    final PhotoPickResult result = await _picker.pick(source);
    if (!mounted) return;
    switch (result) {
      case PhotoPicked(:final Uint8List bytes):
        await _open(bytes);
      case PhotoPickCancelled():
        setState(() => _busy = false);
      case PhotoPickDenied(:final PhotoSource source):
        setState(() {
          _busy = false;
          _problem = _PickProblem.denied;
          _deniedSource = source;
        });
      case PhotoPickFailed():
        setState(() {
          _busy = false;
          _problem = _PickProblem.failed;
        });
    }
  }

  Future<void> _open(Uint8List bytes) async {
    final DecodedPhoto decoded;
    try {
      decoded = await widget.decoder(bytes);
    } on PhotoDecodeException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = _PickProblem.decode;
      });
      return;
    }
    if (!mounted) {
      decoded.image.dispose();
      return;
    }
    ChartStart start;
    try {
      start = await widget.engine.findStart(_pixelsOf(decoded.pixels));
    } catch (_) {
      // Handles inside the photo, to be placed by hand.
      final double w = decoded.pixels.width - 1, h = decoded.pixels.height - 1;
      start = (
        quad: <math.Point<double>>[
          math.Point<double>(0.1 * w, 0.1 * h),
          math.Point<double>(0.9 * w, 0.1 * h),
          math.Point<double>(0.9 * w, 0.9 * h),
          math.Point<double>(0.1 * w, 0.9 * h),
        ],
        snapped: false,
        tooFarAway: false,
      );
    }
    if (!mounted) {
      decoded.image.dispose();
      return;
    }
    _generation++;
    setState(() {
      _photo?.image.dispose();
      _photo = decoded;
      _bytes = bytes;
      _crop = PageTryCrop(corners: _cornersOf(start.quad, 0, decoded.pixels));
      _foundMarks = start.snapped;
      _startTooFar = start.tooFarAway;
      _outcome = null;
      _chosen = null;
      _stage = _Stage.corners;
      _busy = false;
    });
  }

  PagePixels _pixelsOf(SampledImage image) =>
      (rgba: image.rgba, width: image.width, height: image.height);

  /// Source pixels as handles of the crop screen: normalised to the photo
  /// turned by [turns].
  List<Offset> _cornersOf(PageQuad quad, int turns, SampledImage pixels) => [
    for (final math.Point<double> p in quad)
      () {
        final math.Point<double> t = sourceToTurned(
          p,
          turns,
          pixels.width,
          pixels.height,
        );
        return Offset(t.x, t.y);
      }(),
  ];

  PageQuad _sourceQuad() {
    final SampledImage pixels = _photo!.pixels;
    return cropToSourceQuad(
      <math.Point<double>>[
        for (final Offset o in _crop.corners) math.Point<double>(o.dx, o.dy),
      ],
      _crop.quarterTurns,
      pixels.width,
      pixels.height,
    );
  }

  bool get _quadOk => _photo != null && isConvexPageQuad(_sourceQuad());

  void _setCrop(PageTryCrop crop) {
    _generation++;
    setState(() {
      _crop = crop;
      _outcome = null;
      _startTooFar = false;
    });
  }

  /// The finger lets go of a corner: if the marks are near, the handles go
  /// onto them (spec §7.4).
  Future<void> _snapAfterDrag() async {
    final DecodedPhoto? photo = _photo;
    if (photo == null || !_quadOk) return;
    final int generation = _generation;
    final PageTryCrop crop = _crop;
    MarkSnap snap;
    try {
      snap = await widget.engine.snap(_pixelsOf(photo.pixels), _sourceQuad());
    } catch (_) {
      return;
    }
    if (!mounted || generation != _generation || photo != _photo) return;
    final PageQuad? quad = snap.quad;
    if (quad == null) return;
    setState(() {
      _crop = PageTryCrop(
        quarterTurns: crop.quarterTurns,
        corners: _cornersOf(quad, crop.quarterTurns, photo.pixels),
      );
      _foundMarks = true;
    });
  }

  void _anotherPhoto() {
    // The Undo of the page just saved belongs to that page: it must not sit
    // over the photo step, where its Undo would act on another screen.
    hideCustomUndoNotice();
    _generation++;
    setState(() {
      _photo?.image.dispose();
      _photo = null;
      _bytes = null;
      _outcome = null;
      _chosen = null;
      _foundMarks = false;
      _startTooFar = false;
      _review?.dispose();
      _review = null;
      _filter = _Filter.all;
      _stage = _Stage.pick;
    });
  }

  // ---- reading -------------------------------------------------------------

  Future<void> _read({ChartPageChoice? chosen}) async {
    final DecodedPhoto? photo = _photo;
    if (photo == null || _busy || !_quadOk) return;
    final AppScope scope = AppScope.of(context);
    final int generation = _generation;
    setState(() {
      _busy = true;
      _outcome = null;
    });
    ChartPageOutcome outcome;
    try {
      outcome = await widget.engine.read(
        ChartReadRequest(
          photo: _pixelsOf(photo.pixels),
          corners: _sourceQuad(),
          setId: _setId,
          catalog: scope.customRepository.snapshot,
          manifests: scope.chartPrints?.manifests ?? const <ChartManifest>[],
          chosenPage: chosen,
        ),
      );
    } on ArgumentError {
      outcome = const ChartPageUnreadable();
    }
    if (!mounted || generation != _generation || photo != _photo) return;
    setState(() {
      _busy = false;
      if (outcome case final ChartPageRead page) {
        _review?.dispose();
        _review = ChartReview(page, _pixelsOf(photo.pixels));
        _chosen = chosen;
        _filter = _Filter.all;
        _stage = _Stage.review;
      } else {
        _outcome = outcome;
      }
    });
  }

  Future<void> _choosePage() async {
    final AppScope scope = AppScope.of(context);
    final List<ChartManifest> mine = <ChartManifest>[
      for (final ChartManifest m
          in scope.chartPrints?.manifests ?? const <ChartManifest>[])
        if (m.setId == _setId) m,
    ];
    final ChartPageChoice? choice = await chooseChartPage(
      context,
      manifests: mine,
    );
    if (choice == null || !mounted) return;
    await _read(chosen: choice);
  }

  Future<void> _readInOtherSet(ChartPageOfOtherSet other) async {
    final CustomCatalog catalog = AppScope.of(context)
        .customRepository
        .snapshot;
    if (catalog.setById(other.manifest.setId) == null) return;
    setState(() => _setId = other.manifest.setId);
    await _read(chosen: _chosen);
  }

  // ---- review --------------------------------------------------------------

  Future<void> _openBox(int index) async {
    final ChartReview review = _review!;
    final DecodedPhoto photo = _photo!;
    final bool? changed = await ChartRereadPage.open(
      context,
      review: review,
      index: index,
      bytes: _bytes!,
      image: photo.pixels,
      quarterTurns: _crop.quarterTurns,
    );
    if (changed ?? false) setState(() {});
  }

  Future<void> _save() async {
    final ChartReview? review = _review;
    if (review == null || _busy) return;
    final AppScope scope = AppScope.of(context);
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    bool keepMine = false;
    final int replacing = review.replacingCount;
    if (replacing > 0) {
      final bool? replace = await askChartReplace(context, replacing);
      if (replace == null || !mounted) return;
      keepMine = !replace;
    }
    final Map<String, CustomColorAssignment> colours = review.assignments(
      keepMine: keepMine,
    );
    if (colours.isEmpty) return;
    setState(() => _busy = true);
    try {
      final CustomColorsResult result = await scope.customService.setColors(
        colours,
      );
      review.markSaved();
      final String pageId =
          '${review.page.manifest.id}:${review.page.pageIndex}';
      _saved.add(pageId);
      final CustomUndo? undo = result.undo;
      if (undo != null) {
        showCustomUndoNotice(
          messenger,
          scope.customService,
          message: <String>[
            l10n.chartReadSaved(result.saved),
            if (result.skipped > 0) l10n.chartReadSkipped(result.skipped),
          ].join('\n'),
          undoLabel: l10n.paletteUndoButton,
          undo: undo,
          // Undone: this reading offers Save again, and its page is left.
          onUndone: () {
            _saved.remove(pageId);
            review.markUnsaved();
          },
        );
      } else if (result.skipped > 0) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(l10n.chartReadSkipped(result.skipped))),
          );
      }
    } on CustomMarkerOperationException {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.customOperationFailed)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Whether other pages of the print just read have not been saved yet.
  bool get _pagesLeft {
    final ChartReview? review = _review;
    if (review == null) return false;
    final ChartManifest m = review.page.manifest;
    for (int p = 0; p < m.pageCount; p++) {
      if (!_saved.contains('${m.id}:$p')) return true;
    }
    return false;
  }

  // ---- build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final ChartReview? review = _review;
    final bool leaving =
        _stage == _Stage.review && (review?.hasUnsaved ?? false);
    final String title = _stage == _Stage.review && review != null
        ? l10n.chartReadFound(
            review.page.pageIndex + 1,
            review.page.manifest.pageCount,
          )
        : l10n.chartReadPage;
    return PopScope<Object?>(
      canPop: !leaving || _leaveConfirmed,
      onPopInvokedWithResult: (bool didPop, Object? _) async {
        if (didPop) return;
        final NavigatorState navigator = Navigator.of(context);
        if (!await confirmChartDiscard(context) || !mounted) return;
        setState(() => _leaveConfirmed = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (navigator.mounted) navigator.pop();
        });
      },
      child: Scaffold(
        appBar: AppBar(title: CustomBarTitle(title)),
        bottomNavigationBar: _stage == _Stage.review && review != null
            ? _reviewBar(context, l10n, review)
            : null,
        body: SafeArea(
          top: false,
          child: switch (_stage) {
            _Stage.pick => _pick(context),
            _Stage.corners => _corners(context),
            _Stage.review => _reviewStage(context),
          },
        ),
      ),
    );
  }

  // pick ---------------------------------------------------------------------

  Widget _pick(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final String? problem = switch (_problem) {
      _PickProblem.denied =>
        _deniedSource == PhotoSource.camera
            ? l10n.matchCameraDenied
            : l10n.matchGalleryDenied,
      _PickProblem.failed => l10n.matchPickFailed,
      _PickProblem.decode => l10n.matchDecodeFailed,
      null => null,
    };
    return InkReadableWidth(
      child: SingleChildScrollView(
        key: ChartReadPage.pageKey,
        padding: const EdgeInsets.symmetric(horizontal: InkSpacing.gutter),
        child: Column(
          children: <Widget>[
            EmptyState(
              key: const ValueKey<String>('chart-read-pick'),
              icon: InkIcons.camera,
              title: l10n.chartReadPage,
              message: l10n.chartReadStepPhoto,
              actions: <Widget>[
                InkButton(
                  key: const ValueKey<String>('chart-read-camera'),
                  label: l10n.matchCameraButton,
                  icon: InkIcons.camera,
                  expand: true,
                  maxLines: null,
                  loading: _busy,
                  onPressed: () => unawaited(_pickPhoto(PhotoSource.camera)),
                ),
                InkButton.secondary(
                  key: const ValueKey<String>('chart-read-gallery'),
                  label: l10n.matchGalleryButton,
                  icon: InkIcons.image,
                  expand: true,
                  maxLines: null,
                  onPressed: _busy
                      ? null
                      : () => unawaited(_pickPhoto(PhotoSource.gallery)),
                ),
              ],
            ),
            // Always there, so a refused photo does not move the buttons.
            SizedBox(
              height: chartNoticeHeight(
                context,
                lines: chartNoticeLines(
                  context,
                  <String>[
                    l10n.matchPrivacyCaption,
                    l10n.matchCameraDenied,
                    l10n.matchGalleryDenied,
                    l10n.matchPickFailed,
                    l10n.matchDecodeFailed,
                  ],
                  math.min(MediaQuery.sizeOf(context).width, 720) -
                      2 * InkSpacing.gutter,
                ),
              ),
              child: Text(
                problem ?? l10n.matchPrivacyCaption,
                key: const ValueKey<String>('chart-read-pick-note'),
                textAlign: TextAlign.center,
                style: AppTypography.secondary.copyWith(
                  color: problem == null ? ink.fg2 : ink.error,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // corners ------------------------------------------------------------------

  /// The notice of the corners screen: what the reading said, or the hint.
  ({String text, String? actionLabel, VoidCallback? action, bool error})
  _cornersNotice(AppLocalizations l10n) {
    if (_busy) {
      return (
        text: l10n.chartReadReading,
        actionLabel: null,
        action: null,
        error: false,
      );
    }
    final ChartPageOutcome? outcome = _outcome;
    switch (outcome) {
      case ChartPageOfOtherSet(:final ChartManifest manifest):
        final CustomMarkerSet? other = AppScope.of(context)
            .customRepository
            .snapshot
            .setById(manifest.setId);
        return (
          text: l10n.chartReadOtherSet(other?.name ?? ''),
          actionLabel: other == null ? null : l10n.chartReadOtherSetGo,
          action: other == null
              ? null
              : () => unawaited(_readInOtherSet(outcome)),
          error: false,
        );
      case ChartPageUnknownPrint():
        return (
          text: l10n.chartReadUnknown,
          actionLabel: null,
          action: null,
          error: true,
        );
      case ChartPageUnreadable():
        return (
          // Without the black squares the corners are likely off them: say
          // how to place them by hand (QA 1.8.0 F2).
          text: _foundMarks
              ? l10n.chartReadUnreadable
              : l10n.chartReadMarksNotFound,
          actionLabel: null,
          action: null,
          error: true,
        );
      case ChartPhotoRefused(:final ChartPhotoProblem problem):
        return (
          text: switch (problem) {
            ChartPhotoProblem.tooDark => l10n.chartReadTooDark,
            ChartPhotoProblem.blurry => l10n.chartReadBlurry,
            ChartPhotoProblem.tooFarAway => l10n.chartReadTooFar,
          },
          actionLabel: null,
          action: null,
          error: true,
        );
      case ChartPageRead() || null:
        break;
    }
    if (!_quadOk) {
      return (
        text: l10n.chartReadCheckCorners,
        actionLabel: null,
        action: null,
        error: true,
      );
    }
    if (_startTooFar && !_foundMarks) {
      return (
        text: l10n.chartReadTooFar,
        actionLabel: null,
        action: null,
        error: false,
      );
    }
    return (
      text: _foundMarks
          ? l10n.chartReadCornersFound
          : l10n.chartReadCornersHint,
      actionLabel: null,
      action: null,
      error: false,
    );
  }

  Widget _corners(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final DecodedPhoto photo = _photo!;
    final ({String text, String? actionLabel, VoidCallback? action, bool error})
    notice = _cornersNotice(l10n);
    final Widget stage = PageTryCropView(
      photo: photo.image,
      crop: _crop,
      onChanged: _setCrop,
      onDragEnded: () => unawaited(_snapAfterDrag()),
      semanticLabel: l10n.chartReadCornersHint,
    );
    final Widget controls = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // As many lines as the longest thing this screen can say takes in
        // this width (two at least), whether there is something to say or
        // not; the way forward is in the row of buttons below.
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) => SizedBox(
            height: chartNoticeHeight(
              context,
              lines: chartNoticeLines(context, <String>[
                l10n.chartReadUnknown,
                l10n.chartReadUnreadable,
                l10n.chartReadMarksNotFound,
                l10n.chartReadTooDark,
                l10n.chartReadBlurry,
                l10n.chartReadTooFar,
                l10n.chartReadCornersFound,
                l10n.chartReadCornersHint,
                l10n.chartReadCheckCorners,
                l10n.chartReadOtherSet('M' * 28),
              ], box.maxWidth),
            ),
            child: Text(
              notice.text,
              key: const ValueKey<String>('chart-read-notice'),
              style: AppTypography.secondary.copyWith(
                color: notice.error ? ink.error : ink.fg,
              ),
            ),
          ),
        ),
        const SizedBox(height: InkSpacing.s8),
        CropRotateBar(
          leftKey: const ValueKey<String>('chart-read-turn-left'),
          rightKey: const ValueKey<String>('chart-read-turn-right'),
          onTurnLeft: _busy ? null : () => _setCrop(_crop.turned(-1)),
          onTurnRight: _busy ? null : () => _setCrop(_crop.turned(1)),
          // One text button whose place never changes: "Read it there" for a
          // page of another set, "Choose page" otherwise.
          trailing: <Widget>[
            if (notice.actionLabel != null && notice.action != null)
              InkButton.text(
                key: const ValueKey<String>('chart-read-notice-action'),
                label: notice.actionLabel!,
                onPressed: _busy ? null : notice.action,
              )
            else
              InkButton.text(
                key: const ValueKey<String>('chart-read-choose'),
                label: l10n.chartReadChoosePage,
                onPressed: _busy ? null : () => unawaited(_choosePage()),
              ),
          ],
        ),
      ],
    );
    final Widget actions = CustomButtonPair(
      firstLabels: allLanguages((AppLocalizations t) => t.chartReadRead),
      secondLabels: allLanguages((AppLocalizations t) => t.pageTryOtherPhoto),
      first: InkButton(
        key: const ValueKey<String>('chart-read-go'),
        label: l10n.chartReadRead,
        expand: true,
        loading: _busy,
        onPressed: _quadOk ? () => unawaited(_read()) : null,
      ),
      second: InkButton.secondary(
        key: const ValueKey<String>('chart-read-other-photo'),
        label: l10n.pageTryOtherPhoto,
        expand: true,
        maxLines: null,
        onPressed: _busy ? null : _anotherPhoto,
      ),
    );
    return _frame(context, main: stage, controls: controls, actions: actions);
  }

  /// A photo with its controls under it, or beside it in a wide page
  /// (tablet landscape: the photo left, the controls in the 340 side panel).
  Widget _frame(
    BuildContext context, {
    required Widget main,
    required Widget controls,
    required Widget actions,
  }) {
    final Widget pinned = Padding(
      padding: EdgeInsets.fromLTRB(
        InkSpacing.gutter,
        InkSpacing.s8,
        InkSpacing.gutter,
        math.max(InkSpacing.s16, InkSpacing.pageBottomOf(context)),
      ),
      child: actions,
    );
    if (InkLayout.isSplit(MediaQuery.sizeOf(context))) {
      return Row(
        key: ChartReadPage.pageKey,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(child: main),
          SizedBox(
            width: InkGeometry.sidePanel,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(InkSpacing.gutter),
                    child: controls,
                  ),
                ),
                pinned,
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      key: ChartReadPage.pageKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(child: main),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            InkSpacing.s8,
            InkSpacing.gutter,
            0,
          ),
          child: controls,
        ),
        pinned,
      ],
    );
  }

  // review -------------------------------------------------------------------

  Widget _reviewStage(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final ChartReview review = _review!;
    final DecodedPhoto photo = _photo!;
    return ListenableBuilder(
      listenable: review,
      builder: (BuildContext context, Widget? _) {
        final List<ChartReviewRow> shown = <ChartReviewRow>[
          for (final ChartReviewRow row in review.rows)
            if (_filter == _Filter.all || row.needsCheck) row,
        ];
        final double statusWidth = chartStatusSlotWidth(context);
        final String widestAll = _widest(
          (AppLocalizations t) => t.chartReadAll(8888),
        );
        final String widestCheck = _widest(
          (AppLocalizations t) => t.chartReadToCheck(8888),
        );
        final Widget picture = Padding(
          padding: const EdgeInsets.all(InkSpacing.gutter),
          child: ClipRRect(
            borderRadius: InkRadii.cardRadius,
            child: ColoredBox(
              // Behind the photo, as on the crop screen: the paper is never white.
              color: InkColors.reticleOuter,
              child: CustomPaint(
                key: const ValueKey<String>('chart-review-photo'),
                painter: ChartPhotoPainter(
                  photo: photo.image,
                  quarterTurns: _crop.quarterTurns,
                  outlines: chartBoxOutlines(review, _crop.quarterTurns),
                  line: Colors.white,
                  accent: ink.action,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
        final Widget notes = SizedBox(
          height: chartNoticeHeight(context),
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: Text(
              <String>[
                if (review.page.chosenByHand) l10n.chartReadChosenByHand,
                if (review.page.veryBright) l10n.chartReadBright,
              ].join('\n'),
              key: const ValueKey<String>('chart-review-notes'),
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
          ),
        );
        final Widget filter = InkSegmented<_Filter>(
          key: const ValueKey<String>('chart-review-filter'),
          expand: true,
          selected: _filter,
          onChanged: (_Filter value) => setState(() => _filter = value),
          segments: <InkSegment<_Filter>>[
            InkSegment<_Filter>(
              value: _Filter.all,
              label: l10n.chartReadAll(review.rows.length),
              reserve: widestAll,
            ),
            InkSegment<_Filter>(
              value: _Filter.toCheck,
              label: l10n.chartReadToCheck(review.toCheckCount),
              reserve: widestCheck,
            ),
          ],
        );
        final Widget list = ListView.separated(
          key: const ValueKey<String>('chart-review-list'),
          padding: EdgeInsets.zero,
          itemCount: shown.length,
          separatorBuilder: (BuildContext _, int _) => const Divider(),
          itemBuilder: (BuildContext context, int i) => ChartReviewTile(
            key: ValueKey<String>('chart-review-row-${shown[i].index}'),
            row: shown[i],
            statusWidth: statusWidth,
            onTap: () => unawaited(_openBox(shown[i].index)),
            onTick: (bool on) => review.setTicked(shown[i].index, on),
          ),
        );
        final Widget head = Padding(
          padding: const EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            0,
            InkSpacing.gutter,
            InkSpacing.s8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[notes, filter],
          ),
        );
        if (InkLayout.isSplit(MediaQuery.sizeOf(context))) {
          return Row(
            key: ChartReadPage.pageKey,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(child: picture),
              SizedBox(
                width: InkGeometry.sidePanel,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const SizedBox(height: InkSpacing.gutter),
                    head,
                    Expanded(child: list),
                  ],
                ),
              ),
            ],
          );
        }
        final double height = MediaQuery.sizeOf(context).height;
        return Column(
          key: ChartReadPage.pageKey,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              height: math.min(240, math.max(120, height * 0.27)),
              child: picture,
            ),
            head,
            Expanded(child: list),
          ],
        );
      },
    );
  }

  Widget _reviewBar(
    BuildContext context,
    AppLocalizations l10n,
    ChartReview review,
  ) {
    final Widget actions = Padding(
      padding: const EdgeInsets.fromLTRB(
        InkSpacing.gutter,
        InkSpacing.s8,
        InkSpacing.gutter,
        InkSpacing.pageBottom,
      ),
      child: ListenableBuilder(
        listenable: review,
        builder: (BuildContext context, Widget? child) =>
            _reviewActions(l10n, review),
      ),
    );
    return SafeArea(
      top: false,
      child: InkLayout.isSplit(MediaQuery.sizeOf(context))
          ? Align(
              alignment: Alignment.centerRight,
              heightFactor: 1,
              child: SizedBox(width: InkGeometry.sidePanel, child: actions),
            )
          : actions,
    );
  }

  Widget _reviewActions(AppLocalizations l10n, ChartReview review) {
    if (review.saved) {
      return Row(
        children: <Widget>[
          Expanded(
            child: _pagesLeft
                ? InkButton(
                    key: const ValueKey<String>('chart-review-next'),
                    label: l10n.chartReadNextPage,
                    expand: true,
                    maxLines: null,
                    onPressed: _anotherPhoto,
                  )
                : InkButton(
                    key: const ValueKey<String>('chart-review-close'),
                    label: l10n.commonClose,
                    expand: true,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
          ),
        ],
      );
    }
    return Row(
      children: <Widget>[
        Expanded(
          child: InkButton(
            key: const ValueKey<String>('chart-review-save'),
            label: l10n.chartReadSave(review.tickedCount),
            expand: true,
            maxLines: null,
            loading: _busy,
            onPressed: review.tickedCount == 0
                ? null
                : () => unawaited(_save()),
          ),
        ),
      ],
    );
  }

  /// The longest text [label] gives in any language of the app.
  static String _widest(String Function(AppLocalizations) label) {
    String widest = '';
    for (final Locale locale in AppLocalizations.supportedLocales) {
      final String text = label(lookupAppLocalizations(locale));
      widest = text.length > widest.length ? text : widest;
    }
    return widest;
  }
}
