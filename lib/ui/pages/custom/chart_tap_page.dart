import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/model/custom_marker.dart';
import '../../../core/white_balance.dart';
import '../../../data/custom_marker_service.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../match/color_sampling.dart';
import '../match/image_picker_service.dart';
import '../match/photo_sampling.dart';
import '../page_try/crop_rotate_bar.dart';
import '../page_try/page_try_crop.dart';
import 'chart_read/chart_dialogs.dart';
import 'chart_read/chart_widgets.dart';
import 'chart_tap_dock.dart';
import 'chart_tap_session.dart';
import 'custom_widgets.dart';

/// Decodes the picked photo. Production uses [decodePhotoForCrop] at 1600 px
/// (the same photo size as reading a printed chart); tests hand it a fixed
/// image.
typedef ChartTapDecoder = Future<DecodedPhoto> Function(Uint8List bytes);

Future<DecodedPhoto> _defaultDecoder(Uint8List bytes) =>
    decodePhotoForCrop(bytes, maxDimension: pageTryMaxSide);

/// Why the photo did not open.
enum _PickProblem { denied, failed, decode }

/// Method B, "From a photo of a chart" (spec §4.8): a photo of the maker's
/// chart or of hand-painted swatches, the marker to colour next, and a tap on
/// its swatch. The finger drags to look (the loupe and the reticle preview the
/// colour); **lifting it** gives the colour to the marker and moves to the
/// next one without colour. Nothing is saved until Save, which asks before
/// replacing a colour and can be undone.
///
/// The photo and its pixels live in memory only while this page is open.
class ChartTapPage extends StatefulWidget {
  const ChartTapPage({
    super.key,
    required this.setId,
    this.imagePicker,
    this.decoder = _defaultDecoder,
  });

  final String setId;

  /// Where the photo comes from. Production uses the platform picker.
  final ImagePickerService? imagePicker;
  final ChartTapDecoder decoder;

  /// Key of the page body.
  static const Key pageKey = Key('chart-tap-page');

  /// Key of the photo area.
  static const Key photoKey = Key('chart-tap-photo');

  static Future<void> open(
    BuildContext context,
    String setId, {
    ImagePickerService? imagePicker,
    ChartTapDecoder decoder = _defaultDecoder,
  }) => AppScope.push(
    context,
    ChartTapPage(setId: setId, imagePicker: imagePicker, decoder: decoder),
  );

  @override
  State<ChartTapPage> createState() => _ChartTapPageState();
}

class _ChartTapPageState extends State<ChartTapPage> {
  late final ImagePickerService _picker =
      widget.imagePicker ?? PlatformImagePickerService();

  /// Made from the catalogue when the first photo is shown.
  ChartTapSession? _session;

  Uint8List? _bytes;
  SampledImage? _pixels;
  int _quarterTurns = 0;
  bool _busy = false;
  _PickProblem? _problem;
  PhotoSource? _deniedSource;

  Offset? _pick;
  Color? _preview;
  bool _outside = false;

  WhiteBalance? _balance;
  bool _choosingWhite = false;
  WhiteBalanceRejection? _whiteRejection;

  bool _closing = false;
  bool _leaveConfirmed = false;

  ChartTapSession _sessionOf(CustomMarkerSet set, CustomCatalog catalog) {
    return _session ??= () {
      final List<String> order = <String>[
        for (final String code in set.codes)
          if (catalog.markers[code]?.blender == false) code,
      ];
      final List<String> without = <String>[
        for (final String code in order)
          if (!(catalog.markers[code]?.hasColor ?? false)) code,
      ];
      // When no marker needs colour, the visit can revise existing pigments.
      return ChartTapSession(
        order: order,
        todo: without.isEmpty ? order : without,
      );
    }();
  }

  // ---- photo ---------------------------------------------------------------

  Future<void> _pickPhoto(PhotoSource source) async {
    if (_busy) return;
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
    // Only the pixels are used here (the canvas paints the bytes).
    decoded.image.dispose();
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _pixels = decoded.pixels;
      _quarterTurns = 0;
      _pick = null;
      _preview = null;
      _outside = false;
      _balance = null;
      _choosingWhite = false;
      _whiteRejection = null;
      _busy = false;
    });
  }

  /// Back to choosing a photo. The colours given so far stay: a maker's chart
  /// often takes more than one photo.
  void _anotherPhoto() {
    setState(() {
      _bytes = null;
      _pixels = null;
      _pick = null;
      _preview = null;
      _outside = false;
      _choosingWhite = false;
    });
  }

  // ---- tapping -------------------------------------------------------------

  bool _isColoured(String code, CustomCatalog catalog) =>
      catalog.markers[code]?.hasColor ?? false;

  /// The finger moved or tapped: shows what a read here would give. While the
  /// white of the photo is being chosen, the tap chooses it.
  void _onPoint(Offset fraction) {
    final SampledImage? pixels = _pixels;
    if (pixels == null) return;
    if (_choosingWhite) {
      switch (WhiteBalanceFit.fromReference(
        averageColorOfRegion(pixels, fraction),
      )) {
        case WhiteBalanceApplied(:final WhiteBalance balance):
          setState(() {
            _balance = balance;
            _choosingWhite = false;
            _whiteRejection = null;
          });
        case WhiteBalanceRejected(:final WhiteBalanceRejection reason):
          setState(() => _whiteRejection = reason);
      }
      return;
    }
    final String? hex = sampleChartTap(pixels, fraction, balance: _balance);
    setState(() {
      _pick = fraction;
      _preview = hex == null ? null : swatchColor(hex);
      if (hex != null) _outside = false;
    });
  }

  /// The finger lifted: one assignment per gesture, read at the position the
  /// finger lifted from. A place whose square is not wholly inside the photo
  /// gives nothing.
  void _onCommit(Offset fraction, CustomCatalog catalog) {
    final SampledImage? pixels = _pixels;
    final ChartTapSession? session = _session;
    if (pixels == null || session == null || _choosingWhite) return;
    if (session.current == null) return;
    final String? hex = sampleChartTap(pixels, fraction, balance: _balance);
    setState(() {
      _pick = fraction;
      if (hex == null) {
        _preview = null;
        _outside = true;
        return;
      }
      _preview = swatchColor(hex);
      _outside = false;
      session.assign(hex, (String c) => _isColoured(c, catalog));
    });
  }

  Future<void> _choose(CustomCatalog catalog) async {
    final ChartTapSession? session = _session;
    if (session == null) return;
    final String? code = await chooseChartTapCode(
      context,
      markers: <CustomMarker>[
        for (final String c in session.order)
          if (catalog.markers[c] case final CustomMarker m when !m.blender) m,
      ],
      pending: session.pending,
      current: session.current,
    );
    if (code == null || !mounted) return;
    if (AppScope.of(context).customRepository.snapshot.markers[code]?.blender !=
        false) {
      return;
    }
    setState(() {
      session.choose(code);
      _outside = false;
    });
  }

  void _balanceAction() {
    setState(() {
      if (_choosingWhite) {
        _choosingWhite = false;
      } else if (_balance != null) {
        _balance = null;
        _whiteRejection = null;
      } else {
        _choosingWhite = true;
        _whiteRejection = null;
      }
    });
  }

  // ---- saving --------------------------------------------------------------

  Future<void> _save(CustomCatalog catalog) async {
    final ChartTapSession? session = _session;
    if (session == null || session.pending.isEmpty || _busy) return;
    final AppScope scope = AppScope.of(context);
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Map<String, String> given = Map<String, String>.of(session.pending);
    int replacing = 0;
    for (final MapEntry<String, String> e in given.entries) {
      final String? old = catalog.markers[e.key]?.hex;
      if (old != null && old != e.value) replacing++;
    }
    bool keepMine = false;
    if (replacing > 0) {
      final bool? replace = await askChartReplace(context, replacing);
      if (replace == null || !mounted) return;
      keepMine = !replace;
    }
    final Map<String, CustomColorAssignment> colours =
        <String, CustomColorAssignment>{};
    final Map<String, String> codeOfUid = <String, String>{};
    final CustomCatalog current = scope.customRepository.snapshot;
    for (final MapEntry<String, String> e in given.entries) {
      final CustomMarker? marker = current.markers[e.key];
      if (marker == null ||
          marker.blender ||
          marker.uid != catalog.markers[e.key]?.uid) {
        continue;
      }
      final String? old = marker.hex;
      if (keepMine && old != null && old != e.value) continue;
      colours[marker.uid] = CustomColorAssignment(
        e.value,
        CustomColorSource.photo,
      );
      codeOfUid[marker.uid] = marker.code;
    }
    if (colours.isEmpty) return;
    setState(() => _busy = true);
    try {
      final CustomColorsResult result = await scope.customService.setColors(
        colours,
      );
      session.saveDone(
        codeOfUid.values,
        (String c) => _isColoured(c, scope.customRepository.snapshot),
      );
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
    // Nothing is left without a colour: the visit is over, back to the set
    // (its notice, with Undo, goes on there).
    if (mounted && session.current == null && session.pending.isEmpty) {
      final NavigatorState navigator = Navigator.of(context);
      // After the rebuild that lets the page go (nothing is unsaved now).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && navigator.mounted) unawaited(navigator.maybePop());
      });
    }
  }

  // ---- build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return CustomCatalogBuilder(
      builder: (BuildContext context, CustomCatalog catalog) {
        final CustomMarkerSet? set = catalog.setById(widget.setId);
        if (set == null) {
          // The set is gone (deleted here or elsewhere): leave the page.
          if (!_closing) {
            _closing = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) Navigator.of(context).maybePop();
            });
          }
          return const Scaffold(body: SizedBox.shrink());
        }
        return _page(context, set, catalog);
      },
    );
  }

  Widget _page(
    BuildContext context,
    CustomMarkerSet set,
    CustomCatalog catalog,
  ) {
    final AppLocalizations l10n = context.l10n;
    final ChartTapSession session = _sessionOf(set, catalog);
    final bool unsaved = session.pending.isNotEmpty;
    return PopScope<Object?>(
      canPop: !unsaved || _leaveConfirmed,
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
        appBar: AppBar(title: CustomBarTitle(l10n.chartTapTitle)),
        body: SafeArea(
          top: false,
          child: _pixels == null
              ? _pickStage(context, session, catalog)
              : _tapStage(context, catalog, session),
        ),
      ),
    );
  }

  // pick ---------------------------------------------------------------------

  Widget _pickStage(
    BuildContext context,
    ChartTapSession session,
    CustomCatalog catalog,
  ) {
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
    final double width =
        math.min(MediaQuery.sizeOf(context).width, InkLayout.readableWidth) -
        2 * InkSpacing.gutter;
    return InkReadableWidth(
      child: SingleChildScrollView(
        key: ChartTapPage.pageKey,
        padding: const EdgeInsets.symmetric(horizontal: InkSpacing.gutter),
        child: Column(
          children: <Widget>[
            EmptyState(
              key: const ValueKey<String>('chart-tap-pick'),
              icon: InkIcons.crosshair,
              title: l10n.chartTapTitle,
              message: l10n.chartTapPickBody,
              actions: <Widget>[
                InkButton(
                  key: const ValueKey<String>('chart-tap-camera'),
                  label: l10n.matchCameraButton,
                  icon: InkIcons.camera,
                  expand: true,
                  maxLines: null,
                  loading: _busy,
                  onPressed: () => unawaited(_pickPhoto(PhotoSource.camera)),
                ),
                InkButton.secondary(
                  key: const ValueKey<String>('chart-tap-gallery'),
                  label: l10n.matchGalleryButton,
                  icon: InkIcons.image,
                  expand: true,
                  maxLines: null,
                  onPressed: _busy
                      ? null
                      : () => unawaited(_pickPhoto(PhotoSource.gallery)),
                ),
                // Its place is always there: colours given on an earlier
                // photo wait here without moving the buttons.
                if (session.pending.isEmpty)
                  const SizedBox(height: InkGeometry.target)
                else
                  InkButton.text(
                    key: const ValueKey<String>('chart-tap-save-here'),
                    label: l10n.chartReadSave(session.pending.length),
                    expand: true,
                    maxLines: null,
                    loading: _busy,
                    onPressed: () => unawaited(_save(catalog)),
                  ),
              ],
            ),
            Text(
              l10n.chartTapPrintedNote,
              key: const ValueKey<String>('chart-tap-printed-note'),
              textAlign: TextAlign.center,
              style: AppTypography.secondary.copyWith(color: ink.fg2),
            ),
            const SizedBox(height: InkSpacing.block),
            // Always there, so a refused photo does not move the buttons.
            SizedBox(
              height: chartNoticeHeight(
                context,
                lines: chartNoticeLines(context, <String>[
                  l10n.matchPrivacyCaption,
                  l10n.matchCameraDenied,
                  l10n.matchGalleryDenied,
                  l10n.matchPickFailed,
                  l10n.matchDecodeFailed,
                ], width),
              ),
              child: Text(
                problem ?? l10n.matchPrivacyCaption,
                key: const ValueKey<String>('chart-tap-pick-note'),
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

  // tap ----------------------------------------------------------------------

  /// What the notice slot says: the reason for the last refusal, or the hint.
  ({String text, bool error}) _notice(
    AppLocalizations l10n,
    ChartTapSession session,
  ) {
    final WhiteBalanceRejection? rejection = _whiteRejection;
    if (rejection != null) {
      return (
        text: rejection == WhiteBalanceRejection.tooDark
            ? l10n.matchWhiteBalanceTooDark
            : l10n.matchWhiteBalanceTooColourful,
        error: true,
      );
    }
    if (_choosingWhite) return (text: l10n.matchWhiteBalanceHint, error: false);
    if (_outside) return (text: l10n.chartTapOutside, error: true);
    final String? code = session.current;
    if (code == null) return (text: l10n.chartTapDone, error: false);
    // After a save the visit goes on with what is left: say what is done.
    final String hint = l10n.chartTapHint(code);
    if (session.saved.isNotEmpty && session.pending.isEmpty) {
      return (
        text: '${l10n.chartReadSaved(session.saved.length)}\n$hint',
        error: false,
      );
    }
    return (text: hint, error: false);
  }

  Widget _tapStage(
    BuildContext context,
    CustomCatalog catalog,
    ChartTapSession session,
  ) {
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    final SampledImage pixels = _pixels!;
    final ({String text, bool error}) notice = _notice(l10n, session);
    final bool balanced = _balance != null && !_balance!.isIdentity;
    final Widget photo = Padding(
      padding: const EdgeInsets.all(InkSpacing.gutter),
      child: ClipRRect(
        borderRadius: InkRadii.cardRadius,
        child: ColoredBox(
          // Behind the photo, as on the crop screen: the paper is never white.
          color: InkColors.reticleOuter,
          child: PhotoSampleCanvas(
            key: ChartTapPage.photoKey,
            bytes: _bytes!,
            image: pixels,
            quarterTurns: _quarterTurns,
            samplingRadiusFraction: chartTapRadiusFraction,
            balance: _balance,
            tapOnly: _choosingWhite,
            pick: _pick,
            sampleColor: _preview,
            onPoint: _onPoint,
            onCommit: (Offset f) => _onCommit(f, catalog),
          ),
        ),
      ),
    );
    final Widget controls = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // As many lines as the longest thing this screen can say takes in
        // this width (two at least), whether it says something or not.
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) => SizedBox(
            height: chartNoticeHeight(
              context,
              lines: chartNoticeLines(context, <String>[
                l10n.chartTapHint('M' * 12),
                '${l10n.chartReadSaved(888)}\n${l10n.chartTapHint('M' * 12)}',
                l10n.chartTapOutside,
                l10n.chartTapDone,
                l10n.matchWhiteBalanceHint,
                l10n.matchWhiteBalanceTooDark,
                l10n.matchWhiteBalanceTooColourful,
              ], box.maxWidth),
            ),
            child: Text(
              notice.text,
              key: const ValueKey<String>('chart-tap-notice'),
              style: AppTypography.secondary.copyWith(
                color: notice.error ? ink.error : ink.fg,
              ),
            ),
          ),
        ),
        const SizedBox(height: InkSpacing.s8),
        CropRotateBar(
          leftKey: const ValueKey<String>('chart-tap-turn-left'),
          rightKey: const ValueKey<String>('chart-tap-turn-right'),
          onTurnLeft: () =>
              setState(() => _quarterTurns = (_quarterTurns + 3) % 4),
          onTurnRight: () =>
              setState(() => _quarterTurns = (_quarterTurns + 1) % 4),
          // One text button whose place never changes: fix the white, cancel
          // choosing it, or take the fix off.
          trailing: <Widget>[
            Tooltip(
              message: balanced ? l10n.matchWhiteBalanceReset : '',
              child: InkButton.text(
                key: const ValueKey<String>('chart-tap-white'),
                label: _choosingWhite
                    ? l10n.matchCancelButton
                    : balanced
                    ? l10n.matchWhiteBalanceOn
                    : l10n.matchWhiteBalanceButton,
                icon: balanced && !_choosingWhite
                    ? InkIcons.check
                    : InkIcons.crosshair,
                maxLines: null,
                onPressed: _balanceAction,
              ),
            ),
          ],
        ),
        const SizedBox(height: InkSpacing.s8),
        ChartTapDock(
          session: session,
          catalog: catalog,
          onSkip: () => setState(
            () => session.skip((String c) => _isColoured(c, catalog)),
          ),
          onChoose: session.order.isEmpty
              ? null
              : () => unawaited(_choose(catalog)),
          onUndo: () => setState(() {
            session.undo();
            _outside = false;
          }),
        ),
      ],
    );
    final int count = session.pending.length;
    final Widget actions = CustomButtonPair(
      firstLabels: allLanguages((AppLocalizations t) => t.chartReadSave(88)),
      secondLabels: allLanguages((AppLocalizations t) => t.pageTryOtherPhoto),
      first: InkButton(
        key: const ValueKey<String>('chart-tap-save'),
        label: l10n.chartReadSave(count),
        expand: true,
        maxLines: null,
        loading: _busy,
        onPressed: count == 0 ? null : () => unawaited(_save(catalog)),
      ),
      second: InkButton.secondary(
        key: const ValueKey<String>('chart-tap-other-photo'),
        label: l10n.pageTryOtherPhoto,
        expand: true,
        maxLines: null,
        onPressed: _busy ? null : _anotherPhoto,
      ),
    );
    return _frame(context, main: photo, controls: controls, actions: actions);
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
        key: ChartTapPage.pageKey,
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
      key: ChartTapPage.pageKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(child: main),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            InkSpacing.gutter,
            0,
            InkSpacing.gutter,
            0,
          ),
          child: controls,
        ),
        pinned,
      ],
    );
  }
}
