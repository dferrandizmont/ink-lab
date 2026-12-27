import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../app_scope.dart';
import '../../../core/collection_selection.dart';
import '../../../core/color_utils.dart';
import '../../../core/colourless_blender.dart';
import '../../../core/match_quality.dart';
import '../../../core/models.dart';
import '../../../core/white_balance.dart';
import '../../../data/data.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand_label.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_disclosure.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/page_header.dart';
import '../collection/collection_page.dart';
import 'color_sampling.dart';
import 'image_picker_service.dart';
import 'match_empty_state.dart';
import 'match_example.dart';
import 'match_result_tile.dart';
import 'photo_box.dart';
import 'photo_sampling.dart';

/// Composition root above the page, or `null` in isolated previews/tests.
///
/// Mirrors `AppScope.of` without the debug assertion so the page can degrade
/// gracefully when it is pumped without a scope (for example the shell smoke
/// test that only checks the page key).
AppScope? _scopeOf(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<AppScope>();

/// The colour match page: photo in, closest markers out.
///
/// Picks a photo from the camera or the gallery, shows it, lets the user tap or
/// drag a loupe reticle over it to sample the average colour of a small region,
/// then ranks the closest markers of the user's collection with
/// [MarkerMatchIndex]. Matches are labelled with honest [MatchQuality]
/// bands; when none of the user's markers is close (ΔE76 above
/// [MatchQuality.noCloseMatchThreshold]) the page says so and, unless turned
/// off in Settings, shows the closest marker of the whole range ("You don't
/// own it"). Tapping a result records a [ColorMatchPick] in the recent picks
/// of the matched marker's brand. Photos are decoded on the device.
class MatchPage extends StatefulWidget {
  const MatchPage({
    super.key,
    this.picker,
    this.decoder,
    this.exampleLoader,
    this.onUseAsPaletteBase,
  });

  /// Key of the page body, handy for tests and for state restoration.
  static const Key pageKey = Key('match-page');

  /// Number of matches shown: one best match plus five alternates.
  static const int matchLimit = 6;

  /// Number of saved picks shown on the page; the rest are in the picker.
  static const int recentPicksInView = 6;

  /// How far one accessibility action moves the sample point: a fraction of
  /// the photo (so twenty steps cross it).
  static const double sampleStep = 0.05;

  /// Photo picker. Production wraps `image_picker`; tests inject a fake.
  final ImagePickerService? picker;

  /// Decoder from encoded photo bytes to raw pixels. Tests inject a fake.
  final PhotoDecoder? decoder;

  /// Reader of the bundled example photo. Tests inject their own.
  final MatchExampleLoader? exampleLoader;

  final ValueChanged<MarkerColor>? onUseAsPaletteBase;

  @override
  State<MatchPage> createState() => _MatchPageState();
}

class _MatchPageState extends State<MatchPage> {
  static const double _radiusFraction = defaultSamplingRadiusFraction;

  AppScope? _scope;
  StreamSubscription<AppSettingsState>? _settingsSubscription;
  StreamSubscription<void>? _catalogSubscription;
  StreamSubscription<Set<String>>? _driedSubscription;
  Stream<List<ColorMatchPick>>? _historyChanges;
  Stream<Set<String>>? _wishlistChanges;
  String _collectionSignature = '';

  MarkerBrand _brand = MarkerBrand.ohuhuOahu;
  Set<String> _historyBrandIds = {MarkerBrand.ohuhuOahu.id};
  bool _mixed = false;
  bool _hasPhysicalOwned = false;
  bool _allOwnedDried = false;
  bool _hasRange = false;

  /// The usable owned pigments in the effective scope.
  List<MarkerColor> _available = const <MarkerColor>[];

  List<MarkerColor> _indexedColors = const <MarkerColor>[];
  MarkerMatchIndex _matchIndex = MarkerMatchIndex(const <MarkerColor>[]);
  Set<MarkerColor>? _owned;
  Set<String> _ownedIds = const <String>{};
  Set<String> _dried = const <String>{};
  ColorDistanceMatch? _rangeBest;
  bool _suggestUnowned = true;
  bool _loading = true;
  bool _recording = false;
  bool _clearingHistory = false;
  final Set<String> _writingWishes = <String>{};

  Uint8List? _bytes;
  bool _isExample = false;
  SampledImage? _sampled;
  int _photoGeneration = 0;

  /// One controller per list the page can show (one column, or the photo
  /// and result sides of a tablet in landscape), so removing the photo can
  /// take each back to its top.
  final ScrollController _singleScroll = ScrollController();
  final ScrollController _photoSideScroll = ScrollController();
  final ScrollController _resultSideScroll = ScrollController();
  Offset? _pick;
  int? _sampledColorInt;

  /// The white balance of the photo on screen (per photo, never stored).
  WhiteBalance? _balance;

  /// Whether the next tap on the photo chooses its white.
  bool _choosingWhite = false;
  WhiteBalanceRejection? _whiteRejection;
  List<ColorDistanceMatch> _matches = const <ColorDistanceMatch>[];
  String? _error;
  String? _notice;
  bool _picking = false;

  /// Whether the best of the whole range is open (the disclosure of the
  /// range suggestion).
  bool _rangeOpen = false;

  late final ImagePickerService _picker =
      widget.picker ?? PlatformImagePickerService();
  late final PhotoDecoder _decode = widget.decoder ?? decodePhoto;
  late final MatchExampleLoader _loadExample =
      widget.exampleLoader ?? loadMatchExample;

  /// The example photo of the empty state, once it was read and decoded, and
  /// what sampling it gives with the markers of the page.
  MatchExample? _example;
  SampledImage? _exampleSampled;

  /// The one read and decode of the example, shared by the preview and the
  /// button: whoever comes second waits for the first. Cleared when it fails,
  /// so the next try reads again.
  Future<({Uint8List bytes, SampledImage sampled})>? _examplePhoto;

  /// Counts the calls of [_reload]: only the last one may apply its result.
  int _reloadGeneration = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppScope? scope = _scopeOf(context);
    if (scope == null || identical(scope, _scope)) return;
    _scope = scope;
    // Captured once so the StreamBuilder does not resubscribe every build.
    _historyChanges = scope.matchHistory.changes;
    _wishlistChanges = scope.wishlist.changes;
    _settingsSubscription?.cancel();
    _collectionSignature = _signatureOf(scope.settings.state);
    _settingsSubscription = scope.settings.changes.listen(_onSettingsChanged);
    // The colours of the markers changed: an own colour set or reset, "Use my
    // colours" switched, or a custom marker changed.
    _catalogSubscription?.cancel();
    _catalogSubscription = scope.markers.catalogChanges.listen(
      (_) => _onSettingsChanged(scope.settings.state),
    );
    // A marker was marked as dried out, or usable again.
    _driedSubscription?.cancel();
    _driedSubscription = scope.dried.changes.listen(
      (_) => _onSettingsChanged(scope.settings.state),
    );
    unawaited(_reload());
  }

  @override
  void dispose() {
    _settingsSubscription?.cancel();
    _catalogSubscription?.cancel();
    _driedSubscription?.cancel();
    _singleScroll.dispose();
    _photoSideScroll.dispose();
    _resultSideScroll.dispose();
    super.dispose();
  }

  String _signatureOf(AppSettingsState state) {
    final List<String> sets = state.settings.ownedSetIds.toList()..sort();
    final List<String> owned = state.settings.extraMarkerIds.toList()..sort();
    return '${state.brand.id}|${state.scope.name}|${sets.join(',')}|${owned.join(',')}|'
        '${state.matchSuggestUnowned}|${_scope?.markers.colorRevision}|'
        '${_scope?.dried.revision}';
  }

  void _onSettingsChanged(AppSettingsState state) {
    final String signature = _signatureOf(state);
    if (signature == _collectionSignature) return;
    _collectionSignature = signature;
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final AppScope? scope = _scope;
    if (scope == null) return;
    final AppSettingsState state = scope.settings.state;
    final MarkerBrand brand = state.brand;
    final AppSettings settings = state.settings;
    final int generation = ++_reloadGeneration;
    setState(() => _loading = true);
    List<MarkerColor> catalog;
    try {
      catalog = await scope.markers.loadCollectionCatalog(
        brand: brand,
        settings: settings,
        scope: state.scope,
      );
    } catch (_) {
      catalog = const <MarkerColor>[];
    }
    // A newer reload (another brand, say) started while this one was reading:
    // it owns the page now, and an old brand must not overwrite it.
    if (!mounted || generation != _reloadGeneration) return;
    final Set<String> dried = scope.dried.ids;
    final List<MarkerColor> available = paletteCandidateColors(
      colors: catalog,
      brand: brand,
      scope: state.scope,
      activeSetIds: settings.effectiveSetIds(),
      ownedMarkerCodes: settings.extraMarkerIds,
      driedColorIds: dried,
    );
    final List<MarkerColor> physical = [
      if (available.isEmpty)
        for (final physicalBrand
            in state.scope == BrandScope.mixedBrands
                ? MarkerBrand.values
                : [brand])
          ...ownedColors(
            colors: catalog,
            brand: physicalBrand,
            ownedSetIds: settings.effectiveSetIds(),
            ownedMarkerCodes: settings.extraMarkerIds,
          ),
    ];
    final List<MarkerColor> range = brandRangeColors(
      colors: catalog,
      brand: brand,
    );
    final List<MarkerColor> indexed = <MarkerColor>[
      ...range,
      ...available.where((color) => color.brandId != brand.id),
    ];
    setState(() {
      if (!listEquals(_indexedColors, indexed)) {
        _indexedColors = indexed;
        _matchIndex = MarkerMatchIndex(indexed);
      }
      _brand = brand;
      _available = available;
      _mixed = hasMixedBrands(available);
      _historyBrandIds = <String>{
        brand.id,
        for (final color in available) color.brandId,
      };
      _hasPhysicalOwned = physical.isNotEmpty;
      _allOwnedDried =
          physical.isNotEmpty &&
          physical.every(
            (color) =>
                !isColourlessBlender(color) && dried.contains(color.colorId),
          );
      _hasRange = range.any(
        (color) =>
            !isColourlessBlender(color) && !dried.contains(color.colorId),
      );
      _ownedIds = <String>{for (final color in available) color.colorId};
      _owned = available.isEmpty
          ? null
          : (Set<MarkerColor>.identity()..addAll(
              _indexedColors.where(
                (color) => _ownedIds.contains(color.colorId),
              ),
            ));
      _dried = dried;
      _suggestUnowned = state.matchSuggestUnowned;
      _notice = null;
      _loading = false;
      // A new collection or brand re-ranks the current sample.
      _rank(_sampledColorInt);
      _rankExample();
    });
    unawaited(_prepareExample());
  }

  /// Reads and decodes the example photo once: the preview and the button
  /// share the result, so the photo is never decoded twice.
  Future<({Uint8List bytes, SampledImage sampled})> _readExample() {
    final Future<({Uint8List bytes, SampledImage sampled})>? cached =
        _examplePhoto;
    if (cached != null) return cached;
    final Future<({Uint8List bytes, SampledImage sampled})> future =
        _loadAndDecodeExample();
    _examplePhoto = future;
    unawaited(
      future.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_examplePhoto, future)) _examplePhoto = null;
        },
      ),
    );
    return future;
  }

  Future<({Uint8List bytes, SampledImage sampled})>
  _loadAndDecodeExample() async {
    final Uint8List bytes = await _loadExample();
    return (bytes: bytes, sampled: await _decode(bytes));
  }

  /// Gets the example ready for the preview of the empty state. Without it
  /// the preview stays empty and the button reports the failure when it is
  /// pressed.
  Future<void> _prepareExample() async {
    if (_example != null) return;
    try {
      final ({Uint8List bytes, SampledImage sampled}) photo =
          await _readExample();
      if (!mounted || _example != null) return;
      setState(() {
        _exampleSampled = photo.sampled;
        _example = MatchExample(
          bytes: photo.bytes,
          aspectRatio: photo.sampled.aspectRatio,
          sampleColor: 0,
          match: null,
        );
        _rankExample();
      });
    } catch (_) {
      // The button tries again and says so if it fails.
    }
  }

  /// Samples the example where [matchExamplePoint] is and finds its closest
  /// marker with the same matcher, and the same markers, as a photo of the
  /// user's.
  void _rankExample() {
    final MatchExample? example = _example;
    final SampledImage? sampled = _exampleSampled;
    if (example == null || sampled == null) return;
    final int color = averageColorOfRegion(
      sampled,
      matchExamplePoint,
      radiusFraction: _radiusFraction,
    );
    final List<ColorDistanceMatch> best = _matchIndex
        .rank(color, _owned, _dried, limit: 1)
        .matches;
    _example = MatchExample(
      bytes: example.bytes,
      aspectRatio: example.aspectRatio,
      sampleColor: color,
      match: best.isEmpty ? null : best.first,
    );
  }

  // ---------------------------------------------------------------------------
  // Picking and sampling
  // ---------------------------------------------------------------------------

  Future<void> _pickPhoto(PhotoSource source) async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _error = null;
      _notice = null;
    });
    final PhotoPickResult result = await _picker.pick(source);
    if (!mounted) return;
    switch (result) {
      case PhotoPicked(:final Uint8List bytes):
        await _loadPhoto(bytes);
      case PhotoPickCancelled():
        setState(() {
          _picking = false;
          _notice = context.l10n.matchCancelNotice;
        });
      case PhotoPickDenied(:final PhotoSource source):
        setState(() {
          _picking = false;
          _error = source == PhotoSource.camera
              ? context.l10n.matchCameraDenied
              : context.l10n.matchGalleryDenied;
        });
      case PhotoPickFailed():
        setState(() {
          _picking = false;
          _error = context.l10n.matchPickFailed;
        });
    }
  }

  /// Loads the bundled example as if it came from the gallery, and samples
  /// its point at once, so the result is there without a tap. It needs no
  /// permission: nothing leaves the app bundle.
  Future<void> _tryExample() async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _error = null;
      _notice = null;
    });
    final ({Uint8List bytes, SampledImage sampled}) photo;
    try {
      photo = await _readExample();
    } on PhotoDecodeException {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _error = context.l10n.matchDecodeFailed;
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _error = context.l10n.matchPickFailed;
      });
      return;
    }
    if (!mounted) return;
    _showPhoto(
      photo.bytes,
      photo.sampled,
      sampleAt: matchExamplePoint,
      isExample: true,
    );
  }

  /// Decodes [bytes] and shows them as the photo.
  Future<void> _loadPhoto(Uint8List bytes) async {
    SampledImage sampled;
    try {
      sampled = await _decode(bytes);
    } on PhotoDecodeException {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _error = context.l10n.matchDecodeFailed;
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _error = context.l10n.matchDecodeFailed;
      });
      return;
    }
    if (!mounted) return;
    _showPhoto(bytes, sampled);
  }

  /// Makes [sampled] the photo on screen, whatever it came from; with
  /// [sampleAt] that point is sampled right away.
  void _showPhoto(
    Uint8List bytes,
    SampledImage sampled, {
    Offset? sampleAt,
    bool isExample = false,
  }) {
    setState(() {
      _photoGeneration++;
      _resetPhotoState();
      _bytes = bytes;
      _isExample = isExample;
      _sampled = sampled;
      _picking = false;
    });
    if (sampleAt != null) _sampleAt(sampleAt);
  }

  /// Back to the page as it opens: no photo, the example preview, and the
  /// lists at their top.
  void _removePhoto() {
    // A pick started in the same frame owns the photo slot now.
    if (_picking) return;
    setState(() {
      _photoGeneration++;
      _bytes = null;
      _sampled = null;
      _resetPhotoState();
      _rangeOpen = false;
    });
    for (final ScrollController scroll in <ScrollController>[
      _singleScroll,
      _photoSideScroll,
      _resultSideScroll,
    ]) {
      if (scroll.hasClients) scroll.jumpTo(0);
    }
  }

  void _resetPhotoState() {
    _pick = null;
    _sampledColorInt = null;
    _balance = null;
    _choosingWhite = false;
    _whiteRejection = null;
    _rank(null);
    _error = null;
    _notice = null;
  }

  /// Ranks the user's markers, and the whole range, for [sample].
  void _rank(int? sample) {
    if (sample == null) {
      _matches = const <ColorDistanceMatch>[];
      _rangeBest = null;
      return;
    }
    final result = _matchIndex.rank(
      sample,
      _owned,
      _dried,
      limit: MatchPage.matchLimit,
    );
    _matches = result.matches;
    _rangeBest = result.rangeBest;
  }

  /// The closest marker of the whole range, when it is worth showing: the
  /// user owns nothing close, or it is clearly better than the best owned
  /// one. Null when it is owned or the suggestion is turned off.
  ColorDistanceMatch? get _rangeSuggestion {
    final ColorDistanceMatch? range = _rangeBest;
    if (!_suggestUnowned || range == null) return null;
    // The scan includes other brands only through their owned candidates.
    // If one of those wins the scan, nothing in the active range beats it.
    if (_available.isEmpty ||
        range.color.brandId != _brand.id ||
        _ownedIds.contains(range.color.colorId)) {
      return null;
    }
    if (_matches.isEmpty) return null;
    final double best = _matches.first.deltaE;
    if (_mixed && range.deltaE >= best) return null;
    if (!MatchQuality.isUsable(best)) return range;
    return MatchQuality.of(range.deltaE).index < MatchQuality.of(best).index
        ? range
        : null;
  }

  /// The photo was touched at [fraction] (of the photo): chooses its white
  /// while that is being asked for, samples a colour otherwise.
  void _onPhotoPoint(Offset fraction) {
    if (_choosingWhite) {
      _chooseWhite(fraction);
    } else {
      _sampleAt(fraction);
    }
  }

  /// The colour under [fraction], as seen with the current white balance.
  int _colorAt(SampledImage sampled, Offset fraction) {
    final int raw = averageColorOfRegion(
      sampled,
      fraction,
      radiusFraction: _radiusFraction,
    );
    return _balance?.apply(raw) ?? raw;
  }

  void _sampleAt(Offset fraction) {
    final SampledImage? sampled = _sampled;
    if (sampled == null) return;
    final int colorInt = _colorAt(sampled, fraction);
    setState(() {
      _pick = fraction;
      _sampledColorInt = colorInt;
      _rank(colorInt);
      _notice = null;
    });
  }

  /// Moves the sample point by [dx] and [dy] (fractions of the photo), from
  /// the middle of the photo when nothing was sampled yet. For the screen
  /// reader, which cannot drag.
  void _moveSample(double dx, double dy) {
    final Offset from = _pick ?? const Offset(0.5, 0.5);
    _sampleAt(
      Offset((from.dx + dx).clamp(0.0, 1.0), (from.dy + dy).clamp(0.0, 1.0)),
    );
  }

  /// What a screen reader says about the sample: its colour and the closest
  /// marker with its closeness. `null` before anything was sampled.
  String? _spokenSample() {
    final int? colorInt = _sampledColorInt;
    if (colorInt == null) return null;
    final String hex = '#${colorIntToHex(colorInt)}';
    if (_matches.isEmpty) return context.l10n.matchSampleSpokenNone(hex);
    final ColorDistanceMatch best = _matches.first;
    return context.l10n.matchSampleSpoken(
      hex,
      _fullCodeLabel(best.color),
      best.color.newName,
      context.l10n.matchQualityLabel(best.deltaE),
    );
  }

  /// Makes the point at [fraction] the white of the photo, unless it cannot
  /// be paper: then it says so and the photo stays as it was.
  void _chooseWhite(Offset fraction) {
    final SampledImage? sampled = _sampled;
    if (sampled == null) return;
    final int reference = averageColorOfRegion(
      sampled,
      fraction,
      radiusFraction: _radiusFraction,
    );
    switch (WhiteBalanceFit.fromReference(reference)) {
      case WhiteBalanceApplied(:final WhiteBalance balance):
        setState(() {
          _balance = balance;
          _choosingWhite = false;
          _whiteRejection = null;
          _notice = null;
          _resample();
        });
      case WhiteBalanceRejected(:final WhiteBalanceRejection reason):
        setState(() => _whiteRejection = reason);
    }
  }

  /// Takes the sample again after the white balance changed.
  void _resample() {
    final SampledImage? sampled = _sampled;
    final Offset? pick = _pick;
    if (sampled == null || pick == null) return;
    final int colorInt = _colorAt(sampled, pick);
    _sampledColorInt = colorInt;
    _rank(colorInt);
  }

  void _resetWhite() => setState(() {
    _balance = null;
    _whiteRejection = null;
    _resample();
  });

  /// Starts choosing the white of the photo.
  void _startWhite() => setState(() {
    _choosingWhite = true;
    _whiteRejection = null;
  });

  /// Gives up choosing the white of the photo.
  void _cancelWhite() => setState(() {
    _choosingWhite = false;
    _whiteRejection = null;
  });

  String _fullCodeLabel(MarkerColor color) => markerCodeLabel(
    color,
    mixed: true,
    brandLabel: (brand) => brandLabel(context.l10n, brand),
  );

  void _reportWriteFailure() {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.blendChartSaveFailed)));
  }

  Future<void> _record(ColorDistanceMatch match) async {
    final AppScope? scope = _scope;
    final int? colorInt = _sampledColorInt;
    if (scope == null || colorInt == null || _recording || _loading) return;
    final int photoGeneration = _photoGeneration;
    final int reloadGeneration = _reloadGeneration;
    final Offset? point = _pick;
    final DateTime now = DateTime.now();
    _recording = true;
    try {
      await scope.matchHistory.record(
        ColorMatchPick(
          id: now.microsecondsSinceEpoch.toString(),
          brandId: match.color.brandId,
          sampledHex: colorIntToHex(colorInt),
          matchedCode: match.color.newCode,
          matchedName: match.color.newName,
          matchedHex: match.color.hex,
          deltaE: match.deltaE,
          createdAtEpochMs: now.millisecondsSinceEpoch,
        ),
      );
      if (!mounted ||
          photoGeneration != _photoGeneration ||
          reloadGeneration != _reloadGeneration ||
          colorInt != _sampledColorInt ||
          point != _pick) {
        return;
      }
      setState(
        () => _notice = context.l10n.matchRecorded(_fullCodeLabel(match.color)),
      );
    } catch (_) {
      if (mounted) _reportWriteFailure();
    } finally {
      _recording = false;
    }
  }

  Future<void> _clearHistory(AppScope scope, List<ColorMatchPick> picks) async {
    if (_clearingHistory) return;
    _clearingHistory = true;
    try {
      await _confirmClearHistory(scope, picks);
    } catch (_) {
      if (mounted) _reportWriteFailure();
    } finally {
      _clearingHistory = false;
    }
  }

  Future<void> _confirmClearHistory(
    AppScope scope,
    List<ColorMatchPick> picks,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        // Scrolls when the words are larger than the room (a large text size).
        scrollable: true,
        title: Text(context.l10n.matchClearDialogTitle),
        content: Text(context.l10n.matchClearDialogBody),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.matchCancelButton),
          ),
          FilledButton(
            key: const ValueKey<String>('match-history-clear-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.matchClearButton),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // Delete by ID so writes queued during confirmation are preserved.
    for (final pick in picks) {
      await scope.matchHistory.remove(pick.id);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final AppScope? scope = _scopeOf(context);
    if (scope == null) {
      return Center(
        key: MatchPage.pageKey,
        child: Text(
          context.l10n.matchTitle,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
      );
    }
    if (_loading) {
      return const Center(
        key: MatchPage.pageKey,
        child: CircularProgressIndicator(),
      );
    }

    final ColorDistanceMatch? rangeSuggestion = _rangeSuggestion;
    final bool closeMatch =
        _matches.isNotEmpty && MatchQuality.isUsable(_matches.first.deltaE);
    final AppLocalizations l10n = context.l10n;
    final String activeBrand = brandLabel(l10n, _brand);
    final String mixedBrands = l10n.pageTryMixedBrands;
    final String subtitle;
    if (_available.isNotEmpty) {
      subtitle =
          '${_mixed ? mixedBrands : activeBrand} · ${l10n.matchSubtitle(_available.length)}';
    } else if (!_hasPhysicalOwned && _hasRange) {
      subtitle = '$activeBrand · ${l10n.matchSubtitleEmpty}';
    } else {
      subtitle = activeBrand;
    }
    // The photo, its buttons and what is on its way...
    final List<Widget> photoSide = <Widget>[
      InkPageHeader(
        title: l10n.matchTitle,
        subtitle: subtitle,
        reserveSubtitleFor: <String>[
          '$activeBrand · ${l10n.matchSubtitleEmpty}',
          activeBrand,
          for (final scope in [activeBrand, if (_mixed) mixedBrands])
            for (final count in {1, 2, _available.length})
              '$scope · ${l10n.matchSubtitle(count)}',
        ],
      ),
      if (_available.isEmpty &&
          (!_brand.isCustom || !_hasRange || _hasPhysicalOwned))
        _buildWholeRangeNotice(),
      if (_picking)
        _StatusLine(
          icon: InkIcons.info,
          message: context.l10n.matchLoadingPhoto,
        ),
      if (_error != null)
        _StatusLine(
          icon: InkIcons.alertCircle,
          message: _error!,
          isError: true,
        ),
      if (_notice != null) _buildNotice(),
      if (_sampled == null)
        // Nothing chosen yet: the empty state takes the slot of the photo
        // and its row of buttons.
        _Gutter(
          child: MatchEmptyState(
            onCamera: _picking ? null : () => _pickPhoto(PhotoSource.camera),
            onGallery: _picking ? null : () => _pickPhoto(PhotoSource.gallery),
            onExample: _picking ? null : _tryExample,
            example: _example,
            showBrand: _mixed,
          ),
        )
      else ...<Widget>[
        _buildPhoto(),
        _buildActions(),
        _buildWhiteBalanceNote(),
      ],
    ];
    // ...and what the photo gives: the sample, the markers and the history.
    final List<Widget> resultSide = <Widget>[
      if (_sampledColorInt != null)
        _buildSampled(_sampledColorInt!)
      else if (_sampled != null)
        _Gutter(
          top: InkSpacing.block,
          child: _SecondaryText(context.l10n.matchPickToSample),
        ),
      if (_matches.isNotEmpty) ...<Widget>[
        // Above the threshold the page says so first; the closest owned
        // marker still shows, with its honest "Far off" label.
        if (!closeMatch && _available.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: InkSpacing.block),
            child: _StatusLine(
              key: const ValueKey<String>('match-no-close'),
              icon: InkIcons.info,
              message: context.l10n.matchNoCloseMatch,
            ),
          ),
        _buildBestMatch(),
        if (_matches.length > 1)
          _buildAlternatives(
            _matches.skip(1).toList(),
            context.l10n.matchAlternatesTitle,
          ),
      ],
      if (rangeSuggestion != null) _buildRangeSuggestion(rangeSuggestion),
      _buildHistory(scope),
      const _Gutter(top: InkSpacing.section, child: _PrivacyLine()),
    ];
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // A tablet in landscape: the photo on one side, the results on the
        // other, so moving the point never scrolls the result away.
        if (InkLayout.isSplit(constraints.biggest)) {
          return InkReadableWidth(
            maxWidth: InkLayout.wideWidth,
            child: Row(
              key: MatchPage.pageKey,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: ListView(
                    key: const ValueKey<String>('match-photo-side'),
                    controller: _photoSideScroll,
                    padding: EdgeInsets.only(
                      bottom: InkSpacing.pageBottomOf(context),
                    ),
                    children: photoSide,
                  ),
                ),
                Expanded(
                  child: ListView(
                    key: const ValueKey<String>('match-result-side'),
                    controller: _resultSideScroll,
                    // Level with the title of the header on the other side.
                    padding: EdgeInsets.only(
                      top: InkSpacing.header.top,
                      bottom: InkSpacing.pageBottomOf(context),
                    ),
                    children: resultSide,
                  ),
                ),
              ],
            ),
          );
        }
        return InkReadableWidth(
          child: ListView(
            key: MatchPage.pageKey,
            controller: _singleScroll,
            padding: EdgeInsets.only(bottom: InkSpacing.pageBottomOf(context)),
            children: <Widget>[...photoSide, ...resultSide],
          ),
        );
      },
    );
  }

  /// Explains the available fallback and links to the collection.
  Widget _buildWholeRangeNotice() {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final String brand = brandLabel(l10n, _brand);
    final bool emptyCollection = !_hasPhysicalOwned && _hasRange;
    return _Gutter(
      bottom: InkSpacing.block,
      child: Container(
        key: const ValueKey<String>('match-whole-range'),
        padding: InkSpacing.card,
        decoration: BoxDecoration(
          color: ink.surface,
          borderRadius: InkRadii.cardRadius,
          border: Border.all(color: ink.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              emptyCollection
                  ? l10n.matchWholeRangeBody(brand)
                  : _allOwnedDried
                  ? l10n.allMarkersDried
                  : l10n.errNoAvailableColors,
              style: AppTypography.secondary.copyWith(color: ink.fg),
            ),
            if (!emptyCollection && _hasRange && !_brand.isCustom) ...[
              const SizedBox(height: InkSpacing.s4),
              Text(
                l10n.matchBestOfRange(brand),
                style: AppTypography.secondary.copyWith(color: ink.fg2),
              ),
            ],
            const SizedBox(height: InkSpacing.group),
            InkButton.secondary(
              key: const ValueKey<String>('match-whole-range-setup'),
              label: context.l10n.matchWholeRangeAction,
              expand: true,
              onPressed: () => CollectionPage.open(context),
            ),
          ],
        ),
      ),
    );
  }

  /// The best marker of the whole range, folded: the summary says its code
  /// and distance, and opening it shows the marker itself.
  Widget _buildRangeSuggestion(ColorDistanceMatch match) {
    return _Gutter(
      top: InkSpacing.section,
      child: InkDisclosure(
        key: const ValueKey<String>('match-range'),
        title: context.l10n.matchBestOfRange(brandLabel(context.l10n, _brand)),
        subtitle:
            '${match.color.newCode} · '
            '${context.l10n.commonDeltaE(match.deltaE)}',
        expanded: _rangeOpen,
        onToggle: () => setState(() => _rangeOpen = !_rangeOpen),
        child: Padding(
          padding: const EdgeInsets.only(
            top: InkSpacing.group,
            bottom: InkSpacing.s8,
          ),
          child: _resultTile('match-range', match, notOwned: true),
        ),
      ),
    );
  }

  Widget _buildPhoto() {
    final SampledImage sampled = _sampled!;
    final String? spoken = _spokenSample();
    final AppLocalizations l10n = context.l10n;
    final InkColors ink = InkColors.of(context);
    const Offset middle = Offset(0.5, 0.5);
    const double step = MatchPage.sampleStep;
    // The loupe has no equivalent for a screen reader but these: the photo
    // says what was sampled, double-tap samples the middle, and the actions
    // menu moves the point any way.
    return _Gutter(
      child: Semantics(
        container: true,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Semantics(
              container: true,
              sortKey: const OrdinalSortKey(0),
              label: l10n.matchPhotoSemantics,
              value: spoken,
              hint: l10n.matchPhotoSampleHint,
              onTap: () => _onPhotoPoint(middle),
              customSemanticsActions: _choosingWhite
                  ? null
                  : <CustomSemanticsAction, VoidCallback>{
                      CustomSemanticsAction(
                        label: l10n.matchSampleMiddle,
                      ): () =>
                          _sampleAt(middle),
                      CustomSemanticsAction(label: l10n.matchMoveLeft): () =>
                          _moveSample(-step, 0),
                      CustomSemanticsAction(label: l10n.matchMoveRight): () =>
                          _moveSample(step, 0),
                      CustomSemanticsAction(label: l10n.matchMoveUp): () =>
                          _moveSample(0, -step),
                      CustomSemanticsAction(label: l10n.matchMoveDown): () =>
                          _moveSample(0, step),
                    },
              // This node speaks for the tappable and draggable photo.
              child: ExcludeSemantics(
                child: PhotoBox(
                  aspectRatio: sampled.aspectRatio,
                  child: _buildCanvas(),
                ),
              ),
            ),
            PositionedDirectional(
              top: InkSpacing.s4,
              end: InkSpacing.s4,
              child: Semantics(
                container: true,
                sortKey: const OrdinalSortKey(1),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: ink.surface.withValues(alpha: InkOpacity.overPhoto),
                    borderRadius: InkRadii.controlRadius,
                  ),
                  child: SizedBox.square(
                    dimension: InkGeometry.androidTarget,
                    child: InkIconButton(
                      key: const ValueKey<String>('match-remove-photo'),
                      icon: InkIcons.x,
                      tooltip: l10n.matchRemovePhoto,
                      onPressed: _picking ? null : _removePhoto,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCanvas() {
    final int? sampledColor = _sampledColorInt;
    return PhotoSampleCanvas(
      gestureKey: const ValueKey<String>('match-canvas'),
      bytes: _bytes!,
      manageDisplayDecode: !_isExample,
      image: _sampled!,
      onPoint: _onPhotoPoint,
      tapOnly: _choosingWhite,
      balance: _balance,
      pick: _choosingWhite ? null : _pick,
      sampleColor: sampledColor == null
          ? null
          : Color(0xFF000000 | sampledColor),
    );
  }

  Widget _buildSampled(int colorInt) {
    final InkColors ink = InkColors.of(context);
    final Color sample = Color(0xFF000000 | colorInt);
    return _Gutter(
      top: InkSpacing.block,
      // The hex is the colour: the RGB triple would only repeat it. A live
      // region: a screen reader says the new sample and its best match every
      // time the point moves.
      child: Semantics(
        container: true,
        liveRegion: true,
        label: _spokenSample(),
        excludeSemantics: true,
        // A Wrap, not a Row: at the largest text sizes the label and the
        // swatch with its hex do not fit side by side, so the swatch and the
        // hex drop to a second line whole. Never cut, never overflowing.
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: InkSpacing.s8,
          runSpacing: InkSpacing.s4,
          children: <Widget>[
            Text(
              AppTypography.caps(context.l10n.matchSampledLabel),
              style: AppTypography.capsStyle.copyWith(color: ink.fg2),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: InkGeometry.smallIcon,
                  height: InkGeometry.smallIcon,
                  decoration: BoxDecoration(
                    color: sample,
                    borderRadius: InkRadii.xsRadius,
                    border: Border.all(color: ink.swatchEdge(sample)),
                  ),
                ),
                const SizedBox(width: InkSpacing.s8),
                Text(
                  '#${colorIntToHex(colorInt)}',
                  key: const ValueKey<String>('match-sampled-hex'),
                  style: AppTypography.data.copyWith(color: ink.fg),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBestMatch() {
    final ColorDistanceMatch best = _matches.first;
    return _Gutter(
      top: InkSpacing.block,
      child: _resultTile('match-best', best),
    );
  }

  Widget _resultTile(
    String keyPrefix,
    ColorDistanceMatch match, {
    bool notOwned = false,
  }) {
    final MarkerColor color = match.color;
    final bool owned = _ownedIds.contains(color.colorId);
    final ValueChanged<MarkerColor>? useAsBase = widget.onUseAsPaletteBase;
    return BestMatchTile(
      key: ValueKey<String>('$keyPrefix-${color.colorId}'),
      match: match,
      notOwned: notOwned,
      showBrand: _mixed,
      onRecord: () => _record(match),
      action: owned
          ? useAsBase == null
                ? null
                : _resultAction(
                    icon: InkIcons.columns,
                    tooltip: context.l10n.swatchesAddToPalette,
                    onPressed: () => useAsBase(color),
                  )
          : _wishAction(color.colorId),
    );
  }

  Widget _wishAction(String id) {
    final AppScope scope = _scope!;
    return StreamBuilder<Set<String>>(
      stream: _wishlistChanges,
      initialData: scope.wishlist.ids,
      builder: (context, _) {
        final bool wished = scope.wishlist.contains(id);
        return _resultAction(
          icon: InkIcons.bookmark,
          selected: wished,
          tooltip: wished
              ? context.l10n.wishlistRemove
              : context.l10n.wishlistAdd,
          onPressed: _writingWishes.contains(id)
              ? null
              : () => _writeWish(scope.wishlist, id, wished),
        );
      },
    );
  }

  Widget _resultAction({
    required InkIcons icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool selected = false,
  }) => Semantics(
    container: true,
    excludeSemantics: true,
    label: tooltip,
    button: true,
    enabled: onPressed != null,
    onTap: onPressed,
    child: InkIconButton(
      icon: icon,
      selected: selected,
      tooltip: tooltip,
      onPressed: onPressed,
    ),
  );

  Future<void> _writeWish(
    WishlistRepository wishlist,
    String id,
    bool wished,
  ) async {
    if (!_writingWishes.add(id)) return;
    setState(() {});
    try {
      if (wished) {
        await wishlist.remove(id);
      } else {
        await wishlist.add(id);
      }
    } catch (_) {
      if (mounted) _reportWriteFailure();
    } finally {
      _writingWishes.remove(id);
      if (mounted) setState(() {});
    }
  }

  Widget _buildAlternatives(List<ColorDistanceMatch> alternates, String title) {
    return _Gutter(
      top: InkSpacing.section,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkSectionHeading(title),
          const SizedBox(height: InkSpacing.headingGap),
          _EqualColumns(
            columns: MatchPage.matchLimit - 1,
            minCell: 52,
            gap: InkSpacing.buttonGap,
            children: <Widget>[
              for (final ColorDistanceMatch match in alternates)
                MatchResultTile(
                  key: ValueKey<String>('match-result-${match.color.colorId}'),
                  match: match,
                  showBrand: _mixed,
                  onRecord: () => _record(match),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// The camera, gallery and white balance actions right under the photo.
  ///
  /// Without a photo the empty state has the camera and gallery actions
  /// instead (see [MatchEmptyState]). Once there is a photo the row stays
  /// where it is whatever is sampled or fixed. When space is tight, white
  /// balance moves to the end of its own line; when the labels do not fit
  /// whole side by side, camera and gallery stack, each the full width.
  Widget _buildActions() {
    return _Gutter(
      key: const ValueKey<String>('match-actions'),
      top: InkSpacing.block,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final bool sideBySide = _photoButtonsFitSideBySide(
            context,
            constraints.maxWidth,
          );
          Widget photoButton({
            required String key,
            required String label,
            required InkIcons icon,
            required PhotoSource source,
          }) => InkButton(
            key: ValueKey<String>(key),
            label: label,
            icon: icon,
            variant: InkButtonVariant.smallSecondary,
            expand: true,
            // A last resort when even a full-width button is too narrow: the
            // label wraps at a word, it is never cut.
            maxLines: sideBySide ? 1 : null,
            onPressed: _picking ? null : () => _pickPhoto(source),
          );
          final Widget camera = photoButton(
            key: 'match-camera',
            label: context.l10n.matchCameraButton,
            icon: InkIcons.camera,
            source: PhotoSource.camera,
          );
          final Widget gallery = photoButton(
            key: 'match-gallery',
            label: context.l10n.matchGalleryButton,
            icon: InkIcons.image,
            source: PhotoSource.gallery,
          );
          // Side by side while both labels fit whole; one above the other,
          // each the full width, when they do not (the largest text sizes).
          final Widget buttons = sideBySide
              ? Row(
                  children: <Widget>[
                    Expanded(child: camera),
                    const SizedBox(width: InkSpacing.buttonGap),
                    Expanded(child: gallery),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    camera,
                    const SizedBox(height: InkSpacing.buttonGap),
                    gallery,
                  ],
                );
          final Widget balance = Align(
            alignment: AlignmentDirectional.centerEnd,
            child: WhiteBalanceAction(onPressed: _startWhite),
          );
          if (sideBySide &&
              _actionsFitOnOneLine(context, constraints.maxWidth)) {
            return Row(
              children: <Widget>[
                Expanded(child: buttons),
                const SizedBox(width: InkSpacing.buttonGap),
                balance,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              buttons,
              const SizedBox(height: InkSpacing.s8),
              balance,
            ],
          );
        },
      ),
    );
  }

  /// Whether the camera and gallery labels fit whole in two equal-width
  /// buttons side by side.
  bool _photoButtonsFitSideBySide(BuildContext context, double width) {
    final double camera = _buttonWidth(
      context,
      context.l10n.matchCameraButton,
      withIcon: true,
    );
    final double gallery = _buttonWidth(
      context,
      context.l10n.matchGalleryButton,
      withIcon: true,
    );
    return 2 * math.max(camera, gallery) + InkSpacing.buttonGap <= width;
  }

  /// Whether the two equal-width photo actions and white balance fit in a row.
  bool _actionsFitOnOneLine(BuildContext context, double width) {
    final double camera = _buttonWidth(
      context,
      context.l10n.matchCameraButton,
      withIcon: true,
    );
    final double gallery = _buttonWidth(
      context,
      context.l10n.matchGalleryButton,
      withIcon: true,
    );
    final double balance = _buttonWidth(
      context,
      context.l10n.matchWhiteBalanceButton,
      withIcon: false,
    );
    return 2 * math.max(camera, gallery) + balance + 2 * InkSpacing.buttonGap <=
        width;
  }

  /// The width a button with [label] takes at the current width and text
  /// size: its text plus its padding (and its icon, when it has one).
  double _buttonWidth(
    BuildContext context,
    String label, {
    required bool withIcon,
  }) {
    final TextPainter painter = TextPainter(
      text: TextSpan(
        text: label,
        style: AppTypography.button.copyWith(color: InkColors.of(context).fg),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final double text = painter.width;
    painter.dispose();
    // Small secondary: padding 0 14, icon 16 and gap 8. Text: padding 0 12.
    final double padding = withIcon ? 28 + InkGeometry.smallIcon + 8 : 24;
    return text + padding;
  }

  /// What the white balance of the photo is doing, under the row of actions.
  Widget _buildWhiteBalanceNote() {
    return _Gutter(
      top: InkSpacing.group,
      child: WhiteBalanceStatus(
        balance: _balance,
        choosing: _choosingWhite,
        rejection: _whiteRejection,
        onCancel: _cancelWhite,
        onReset: _resetWhite,
      ),
    );
  }

  Widget _buildNotice() {
    final InkColors ink = InkColors.of(context);
    return _Gutter(
      bottom: InkSpacing.block,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          InkSpacing.cardH,
          InkSpacing.s4,
          InkSpacing.s8,
          InkSpacing.s4,
        ),
        decoration: BoxDecoration(
          color: ink.surface,
          borderRadius: InkRadii.cardRadius,
          border: Border.all(color: ink.line),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                _notice!,
                style: AppTypography.secondary.copyWith(color: ink.fg),
              ),
            ),
            InkButton.text(
              label: context.l10n.matchOkButton,
              onPressed: () => setState(() => _notice = null),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistory(AppScope scope) {
    return StreamBuilder<List<ColorMatchPick>>(
      stream: _historyChanges,
      initialData: scope.matchHistory.entries,
      builder:
          (BuildContext context, AsyncSnapshot<List<ColorMatchPick>> snapshot) {
            final List<ColorMatchPick> picks =
                (snapshot.data ?? scope.matchHistory.entries)
                    .where((p) => _historyBrandIds.contains(p.brandId))
                    .toList(growable: false);
            // Only the last six are in view; the rest are in the picker.
            final List<ColorMatchPick> shown = picks
                .take(MatchPage.recentPicksInView)
                .toList(growable: false);
            return _Gutter(
              top: InkSpacing.section,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: InkSectionHeading(context.l10n.matchRecentTitle),
                      ),
                      if (picks.isNotEmpty)
                        InkButton.text(
                          key: const ValueKey<String>('match-history-clear'),
                          label: context.l10n.matchClearButton,
                          onPressed: () => _clearHistory(scope, picks),
                        ),
                    ],
                  ),
                  const SizedBox(height: InkSpacing.headingGap),
                  if (picks.isEmpty)
                    _SecondaryText(context.l10n.matchRecentEmpty)
                  else ...<Widget>[
                    _EqualColumns(
                      columns: MatchPage.recentPicksInView,
                      minCell: 44,
                      gap: InkSpacing.s8,
                      rowGap: InkSpacing.buttonGap,
                      children: <Widget>[
                        for (final ColorMatchPick pick in shown)
                          _RecentPickTile(
                            key: ValueKey<String>('match-pick-${pick.id}'),
                            pick: pick,
                            showBrand: _mixed,
                            onTap: () =>
                                _showPick(scope, pick, showBrand: _mixed),
                          ),
                      ],
                    ),
                    if (picks.length > shown.length) ...<Widget>[
                      const SizedBox(height: InkSpacing.group),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: InkButton.text(
                          key: const ValueKey<String>('match-history-see-all'),
                          label: context.l10n.matchSeeAll(picks.length),
                          onPressed: () => _showAllPicks(scope, picks),
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            );
          },
    );
  }

  /// Every saved pick, in a sheet, for the days with more than six.
  Future<void> _showAllPicks(AppScope scope, List<ColorMatchPick> picks) {
    final bool showBrand = _mixed;
    final Set<String> brandIds = _historyBrandIds;
    return showInkDraggableSheet<void>(
      context: context,
      closeTooltip: context.l10n.matchCloseTooltip,
      builder: (BuildContext sheetContext, ScrollController scroll) =>
          StreamBuilder<List<ColorMatchPick>>(
            stream: _historyChanges,
            initialData: picks,
            builder: (context, snapshot) => ListView(
              controller: scroll,
              padding: EdgeInsets.zero,
              children: <Widget>[
                for (final pick in snapshot.data ?? picks)
                  if (brandIds.contains(pick.brandId))
                    _RecentPickRow(
                      key: ValueKey<String>('match-history-row-${pick.id}'),
                      pick: pick,
                      showBrand: showBrand,
                      onTap: () => _showPick(scope, pick, showBrand: showBrand),
                    ),
              ],
            ),
          ),
    );
  }

  Future<void> _showPick(
    AppScope scope,
    ColorMatchPick pick, {
    required bool showBrand,
  }) {
    bool removing = false;
    return showInkSheet<void>(
      context: context,
      closeTooltip: context.l10n.matchCloseTooltip,
      builder: (BuildContext sheetContext) => _PickSheet(
        pick: pick,
        showBrand: showBrand,
        onRemove: () async {
          if (removing) return;
          removing = true;
          try {
            await scope.matchHistory.remove(pick.id);
            if (sheetContext.mounted &&
                ModalRoute.of(sheetContext)?.isCurrent == true) {
              Navigator.of(sheetContext).pop();
            }
          } catch (_) {
            if (mounted) _reportWriteFailure();
          } finally {
            removing = false;
          }
        },
      ),
    );
  }
}

String _pickSemantics(BuildContext context, ColorMatchPick pick) =>
    '${context.l10n.matchRecentPickLabel} '
    '${brandLabel(context.l10n, MarkerBrand.fromId(pick.brandId))} '
    '${pick.matchedCode} ${pick.matchedName}';

/// One saved pick as a row, for the sheet with every pick.
class _RecentPickRow extends StatelessWidget {
  const _RecentPickRow({
    super.key,
    required this.pick,
    required this.showBrand,
    required this.onTap,
  });

  final ColorMatchPick pick;
  final bool showBrand;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Semantics(
      button: true,
      label: _pickSemantics(context, pick),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: InkRadii.cellRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkGeometry.target),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: InkSpacing.s8),
            child: Row(
              children: <Widget>[
                SwatchBlock(
                  hex: pick.matchedHex,
                  size: InkGeometry.swatchInline,
                ),
                const SizedBox(width: InkSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pick.matchedCode,
                        style: AppTypography.code.copyWith(color: ink.fg),
                      ),
                      if (showBrand) MatchBrandLine(brandId: pick.brandId),
                    ],
                  ),
                ),
                const SizedBox(width: InkSpacing.s8),
                Expanded(
                  child: Text(
                    pick.matchedName,
                    maxLines: 1,
                    softWrap: false,
                    style: AppTypography.secondary.copyWith(color: ink.fg2),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Horizontal gutter (and optional vertical gaps) around a block of the page.
class _Gutter extends StatelessWidget {
  const _Gutter({
    super.key,
    required this.child,
    this.top = 0,
    this.bottom = 0,
  });

  final Widget child;
  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        InkSpacing.gutter,
        top,
        InkSpacing.gutter,
        bottom,
      ),
      child: child,
    );
  }
}

class _SecondaryText extends StatelessWidget {
  const _SecondaryText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppTypography.secondary.copyWith(color: InkColors.of(context).fg2),
    );
  }
}

/// "Photos stay on this phone." with its lock icon.
class _PrivacyLine extends StatelessWidget {
  const _PrivacyLine();

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Row(
      children: <Widget>[
        InkIcon(InkIcons.lock, size: InkGeometry.smallIcon, color: ink.fg2),
        const SizedBox(width: InkSpacing.s8),
        Expanded(
          child: Text(
            context.l10n.matchPrivacyCaption,
            style: AppTypography.secondary.copyWith(color: ink.fg2),
          ),
        ),
      ],
    );
  }
}

/// Lays [children] out in rows of [columns] equal cells.
class _EqualColumns extends StatelessWidget {
  const _EqualColumns({
    required this.columns,
    required this.minCell,
    required this.gap,
    required this.children,
    this.rowGap = 0,
  });

  /// The most cells in a row.
  final int columns;

  /// Narrowest a cell may get at normal text; scaled with the system text
  /// size, so large text gets fewer, wider cells instead of cut codes.
  final double minCell;
  final double gap;
  final double rowGap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final double scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int fit = ((constraints.maxWidth + gap) / (minCell * scale + gap))
            .floor();
        return _rows(fit.clamp(2, columns));
      },
    );
  }

  Widget _rows(int columns) {
    final List<Widget> rows = <Widget>[];
    for (int start = 0; start < children.length; start += columns) {
      final List<Widget> cells = <Widget>[];
      for (int i = 0; i < columns; i++) {
        if (i > 0) cells.add(SizedBox(width: gap));
        final int index = start + i;
        cells.add(
          Expanded(
            child: index < children.length
                ? children[index]
                : const SizedBox.shrink(),
          ),
        );
      }
      if (rows.isNotEmpty) rows.add(SizedBox(height: rowGap));
      rows.add(
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: cells),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

/// One saved pick in the recent picks grid: the matched marker colour and code.
class _RecentPickTile extends StatelessWidget {
  const _RecentPickTile({
    super.key,
    required this.pick,
    required this.showBrand,
    required this.onTap,
  });

  final ColorMatchPick pick;
  final bool showBrand;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Semantics(
      button: true,
      label: _pickSemantics(context, pick),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: InkRadii.cellRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: InkGeometry.target),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SwatchBlock(hex: pick.matchedHex, height: 40),
              const SizedBox(height: InkSpacing.group),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  pick.matchedCode,
                  maxLines: 1,
                  softWrap: false,
                  style: AppTypography.data.copyWith(color: ink.fg2),
                ),
              ),
              if (showBrand) MatchBrandLine(brandId: pick.brandId),
            ],
          ),
        ),
      ),
    );
  }
}

/// Details of a saved pick, with the action that removes it.
class _PickSheet extends StatelessWidget {
  const _PickSheet({
    required this.pick,
    required this.showBrand,
    required this.onRemove,
  });

  final ColorMatchPick pick;
  final bool showBrand;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final Color sampled = swatchColor(pick.sampledHex);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(right: InkSpacing.sheetCloseClearance),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SwatchBlock(
                hex: pick.matchedHex,
                size: InkGeometry.heroSwatch,
                radius: InkRadii.card,
              ),
              const SizedBox(width: InkSpacing.s16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (showBrand)
                      Text(
                        brandLabel(
                          context.l10n,
                          MarkerBrand.fromId(pick.brandId),
                        ),
                        style: AppTypography.secondary.copyWith(color: ink.fg2),
                      ),
                    Text(
                      pick.matchedCode,
                      style: AppTypography.code.copyWith(color: ink.fg),
                    ),
                    const SizedBox(height: InkSpacing.s4),
                    Text(
                      pick.matchedName,
                      style: AppTypography.sheetTitle.copyWith(color: ink.fg),
                    ),
                    const SizedBox(height: InkSpacing.group),
                    Text(
                      '${displayHex(pick.matchedHex)} · '
                      '${context.l10n.commonDeltaE(pick.deltaE)}',
                      style: AppTypography.data.copyWith(color: ink.fg2),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: InkSpacing.s16),
        Row(
          children: <Widget>[
            Text(
              AppTypography.caps(context.l10n.matchRecentDetailSampled),
              style: AppTypography.capsStyle.copyWith(color: ink.fg2),
            ),
            const SizedBox(width: InkSpacing.s8),
            Container(
              width: InkGeometry.smallIcon,
              height: InkGeometry.smallIcon,
              decoration: BoxDecoration(
                color: sampled,
                borderRadius: InkRadii.xsRadius,
                border: Border.all(color: ink.swatchEdge(sampled)),
              ),
            ),
            const SizedBox(width: InkSpacing.s8),
            Text(
              displayHex(pick.sampledHex),
              style: AppTypography.data.copyWith(color: ink.fg),
            ),
          ],
        ),
        const SizedBox(height: InkSpacing.s16),
        InkButton.secondary(
          key: ValueKey<String>('match-pick-remove-${pick.id}'),
          label: context.l10n.matchRemoveTooltip,
          icon: InkIcons.trash2,
          expand: true,
          onPressed: onRemove,
        ),
      ],
    );
  }
}

/// A one-line status (loading, error, empty collection) in a bordered card.
///
/// Errors use the `error` token for the icon only; the text stays `fg` and
/// nothing is filled with red.
class _StatusLine extends StatelessWidget {
  const _StatusLine({
    super.key,
    required this.icon,
    required this.message,
    this.isError = false,
  });

  final InkIcons icon;
  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return _Gutter(
      bottom: InkSpacing.block,
      child: Container(
        padding: InkSpacing.card,
        decoration: BoxDecoration(
          color: ink.surface,
          borderRadius: InkRadii.cardRadius,
          border: Border.all(color: ink.line),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            InkIcon(
              icon,
              size: InkGeometry.mediumIcon,
              color: isError ? ink.error : ink.fg2,
            ),
            const SizedBox(width: InkSpacing.block),
            Expanded(
              child: Text(
                message,
                style: AppTypography.secondary.copyWith(color: ink.fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
