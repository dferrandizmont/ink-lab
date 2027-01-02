import 'dart:async' show StreamSubscription, unawaited;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/collection_selection.dart';
import '../../../core/models.dart';
import '../../../data/artwork_photo_store.dart';
import '../../../data/page_try_draft.dart';
import '../../../l10n/l10n.dart';
import '../../icons/ink_icons.dart';
import '../../share/diary_entry_card_layout.dart';
import '../../share/share_actions.dart';
import '../../share/share_sink.dart';
import '../../theme/app_typography.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand_label.dart';
import '../../widgets/ink_adaptive.dart';
import '../../widgets/color_swatch_tile.dart';
import '../../widgets/ink_button.dart';
import '../../widgets/ink_disclosure.dart';
import '../../widgets/ink_overflow_menu.dart';
import '../../widgets/ink_segmented.dart';
import '../../widgets/ink_sheet.dart';
import '../../widgets/page_header.dart';
import '../../widgets/section_card.dart';
import '../match/image_picker_service.dart';
import '../page_try/page_try_page.dart';
import '../settings/dialogs.dart';
import 'artwork_photo_viewer.dart';
import 'diary_pickers.dart';
import 'diary_widgets.dart';

/// The form of one diary entry: a new one or one being edited.
///
/// Title (required), date, what it was painted on, status, the markers used,
/// a linked saved palette, notes and up to four photos. Photos picked here
/// stay in memory until "Save entry": only then are they copied into the
/// app's private folder, so leaving without saving leaves nothing behind.
/// The page pops with `true` when an entry was saved.
class ArtworkEntryPage extends StatefulWidget {
  const ArtworkEntryPage({
    super.key,
    this.entry,
    this.title,
    this.palette,
    this.initialPhoto,
    this.initialMarkerIds = const <String>[],
    this.initialEditablePage,
    this.onSaved,
    this.picker,
    this.shareSink,
  });

  /// Key of the page body, handy for tests.
  static const Key pageKey = Key('diary-entry-page');

  /// The entry being edited, or `null` for a new one.
  final ArtworkEntry? entry;

  /// A title to start a new entry with (an idea's name).
  final String? title;

  /// A saved palette a new entry starts linked to, with its markers.
  final SavedPalette? palette;

  /// An in-memory image and marker ids to prefill a new entry.
  final Uint8List? initialPhoto;
  final List<String> initialMarkerIds;
  final PageTryDraft? initialEditablePage;
  final Future<void> Function(String id, String paintedPhoto)? onSaved;

  /// Photo picker. Production wraps `image_picker`; tests inject a fake.
  final ImagePickerService? picker;

  /// Where "Share" sends the image: the system share sheet unless a test
  /// injects a fake.
  final ShareSink? shareSink;

  /// Opens the form; returns whether an entry was saved.
  static Future<bool> open(
    BuildContext context, {
    ArtworkEntry? entry,
    String? title,
    SavedPalette? palette,
    Uint8List? initialPhoto,
    List<String> initialMarkerIds = const <String>[],
    PageTryDraft? initialEditablePage,
    Future<void> Function(String id, String paintedPhoto)? onSaved,
    ImagePickerService? picker,
    ShareSink? shareSink,
  }) async {
    // Keep the services of this context above the form, also when they sit
    // below the navigator (tests, previews).
    final AppScope? scope = context.getInheritedWidgetOfExactType<AppScope>();
    final bool? saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (BuildContext context) {
          final Widget page = ArtworkEntryPage(
            entry: entry,
            title: title,
            palette: palette,
            initialPhoto: initialPhoto,
            initialMarkerIds: initialMarkerIds,
            initialEditablePage: initialEditablePage,
            onSaved: onSaved,
            picker: picker,
            shareSink: shareSink,
          );
          return scope == null ? page : scope.wrap(page);
        },
      ),
    );
    return saved ?? false;
  }

  @override
  State<ArtworkEntryPage> createState() => _ArtworkEntryPageState();
}

/// A photo of the form: already stored (it has a [name]) or just picked.
class _DraftPhoto {
  const _DraftPhoto({this.name, required this.bytes});

  final String? name;
  final Uint8List bytes;
}

/// What the form is doing with its entry: one thing at a time.
enum _EntryTask { saving, continuing, deleting }

class _ArtworkEntryPageState extends State<ArtworkEntryPage> {
  static const double _thumb = 88;

  late final TextEditingController _title = TextEditingController(
    text: widget.entry?.title ?? widget.title ?? '',
  );
  late final TextEditingController _onWhat = TextEditingController(
    text: widget.entry?.onWhat ?? '',
  );
  late final TextEditingController _notes = TextEditingController(
    text: widget.entry?.notes ?? '',
  );
  late final ImagePickerService _picker =
      widget.picker ?? PlatformImagePickerService(null, 85);

  // What the form started with: leaving asks first only when something
  // differs from it. A new entry starts from its prefill (an idea's name, a
  // palette, a painted page), which is not something the user typed.
  late final String _baseTitle;
  late final String _baseOnWhat;
  late final String _baseNotes;

  late DateTime _date = widget.entry?.date ?? DateTime.now();
  late ArtworkStatus _status =
      widget.entry?.status ??
      (widget.initialEditablePage != null
          ? ArtworkStatus.inProgress
          : ArtworkStatus.finished);
  late List<String> _markerIds = <String>[
    ...?widget.entry?.markerIds,
    if (widget.entry == null) ...widget.initialMarkerIds,
    if (widget.entry == null && widget.palette != null)
      ...paletteMarkerIds(widget.palette!),
  ];
  late String? _paletteId = widget.entry?.paletteId ?? widget.palette?.id;
  late final DateTime _baseDate;
  late final ArtworkStatus _baseStatus;
  late final String? _basePaletteId;
  late List<String> _baseMarkerIds;
  final List<_DraftPhoto> _photos = <_DraftPhoto>[];
  List<_DraftPhoto> _basePhotos = <_DraftPhoto>[];
  bool _shownDirty = false;
  late ArtworkEntry? _entry = widget.entry;
  _DraftPhoto? _initialPaintedPhoto;
  PageTryDraft? _editablePage;

  /// The painting the form still shows while the one that replaced it, in
  /// [_entry], has not been read.
  String? _replacedPainting;
  _EntryTask? _task;
  bool _choosingMarkers = false;

  AppScope? _scope;
  StreamSubscription<void>? _catalogChanges;
  late bool _photosReady = (widget.entry?.photos ?? const <String>[]).isEmpty;
  bool _picking = false;
  bool _photoReadFailed = false;
  bool _sharing = false;
  String? _error;

  /// Whether the form is out of reach, back included, while its entry is
  /// being saved or deleted.
  bool get _blocked =>
      _task == _EntryTask.saving || _task == _EntryTask.deleting;

  /// Whether the "More details" block of the form is open: folded while every
  /// field it holds is empty, open as soon as one of them has a value.
  late bool _detailsOpen;

  bool get _isNew => widget.entry == null;

  late final ShareSink _shareSink = widget.shareSink ?? const SystemShareSink();

  static bool _isToday(DateTime date) {
    final DateTime now = DateTime.now();
    return date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialPhoto case final Uint8List bytes
        when widget.entry == null) {
      final photo = _DraftPhoto(bytes: bytes);
      _photos.add(photo);
      _basePhotos = <_DraftPhoto>[photo];
      if (widget.initialEditablePage != null) _initialPaintedPhoto = photo;
    }
    _markerIds = _markerIds.toSet().toList();
    _baseMarkerIds = List<String>.of(_markerIds);
    _baseTitle = _title.text.trim();
    _baseOnWhat = _onWhat.text.trim();
    _baseNotes = _notes.text.trim();
    _baseDate = _date;
    _baseStatus = _status;
    _basePaletteId = _paletteId;
    _detailsOpen =
        _onWhat.text.trim().isNotEmpty ||
        _notes.text.trim().isNotEmpty ||
        _paletteId != null ||
        !_isToday(_date);
    _title.addListener(_onTitleChanged);
    _onWhat.addListener(_onTextChanged);
    _notes.addListener(_onTextChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppScope scope = AppScope.of(context);
    if (identical(scope, _scope)) return;
    _scope = scope;
    if (!_photosReady) _loadPhotos(scope);
    // New colours (own colours, custom markers): the markers of the entry
    // are drawn again with them.
    unawaited(_catalogChanges?.cancel());
    _catalogChanges = scope.markers.catalogChanges.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    unawaited(_catalogChanges?.cancel());
    _title
      ..removeListener(_onTitleChanged)
      ..dispose();
    _onWhat
      ..removeListener(_onTextChanged)
      ..dispose();
    _notes
      ..removeListener(_onTextChanged)
      ..dispose();
    super.dispose();
  }

  void _onTitleChanged() => setState(() {});

  /// Notes and "On what" do not rebuild the page by themselves: rebuild only
  /// when they flip whether there is something to lose.
  void _onTextChanged() {
    if (_hasChanges != _shownDirty) setState(() {});
  }

  /// Whether the form holds something the user would lose by leaving: any
  /// field or photo that differs from how the form opened (or from what is
  /// saved, when editing).
  bool get _hasChanges {
    if (_title.text.trim() != _baseTitle ||
        _onWhat.text.trim() != _baseOnWhat ||
        _notes.text.trim() != _baseNotes ||
        _status != _baseStatus ||
        _paletteId != _basePaletteId ||
        !_sameDay(_date, _baseDate) ||
        !_sameList(_markerIds, _baseMarkerIds)) {
      return true;
    }
    return !_sameList(_photos, _basePhotos);
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static bool _sameList<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Asks whether to throw the entry away; leaves when the user says yes.
  Future<void> _confirmDiscard() async {
    final NavigatorState navigator = Navigator.of(context);
    final AppLocalizations l10n = context.l10n;
    final bool discard = await confirmAction(
      context,
      title: l10n.diaryDiscardTitle,
      body: l10n.diaryDiscardBody,
      confirmLabel: l10n.diaryDiscardConfirm,
      cancelLabel: l10n.diaryKeepEditing,
    );
    if (!discard || !mounted || _blocked) return;
    // `pop` does not ask the PopScope again.
    navigator.pop(false);
  }

  /// Reads the stored photos the form does not hold yet: all of them when it
  /// opens, or only the new painting after "Keep painting". A file that is
  /// gone shows no photo and is dropped when the entry is saved. When one
  /// cannot be read, saving waits for a retry, so that nothing is dropped.
  Future<void> _loadPhotos(AppScope scope) async {
    final ArtworkEntry? entry = _entry;
    final String? replaced = _replacedPainting;
    final List<String> names = replaced == null
        ? entry?.photos ?? const <String>[]
        : <String>[?entry?.paintedPhoto];
    final List<_DraftPhoto> loaded = <_DraftPhoto>[];
    try {
      for (final String name in names) {
        final bytes = await scope.artworkDiary.photoBytes(name, strict: true);
        if (bytes != null) loaded.add(_DraftPhoto(name: name, bytes: bytes));
      }
    } on Exception {
      if (mounted) setState(() => _photoReadFailed = true);
      return;
    }
    if (!mounted) return;
    void put(List<_DraftPhoto> photos) {
      if (replaced == null) {
        photos
          ..clear()
          ..addAll(loaded);
        return;
      }
      final int index = photos.indexWhere((photo) => photo.name == replaced);
      if (index >= 0) photos.replaceRange(index, index + 1, loaded);
    }

    setState(() {
      put(_photos);
      put(_basePhotos);
      _replacedPainting = null;
      _photosReady = true;
    });
    if (entry != null &&
        loaded.any((photo) => photo.name == entry.paintedPhoto)) {
      final page = await scope.artworkDiary.editablePage(entry.id);
      if (mounted && identical(scope, _scope)) {
        setState(() => _editablePage = page);
      }
    }
  }

  Future<void> _continuePainting() async {
    final ArtworkEntry? previous = _entry;
    if (previous == null || _editablePage == null || _task != null) {
      return;
    }
    final AppScope scope = AppScope.of(context);
    final diary = scope.artworkDiary;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    setState(() => _task = _EntryTask.continuing);
    try {
      await PageTryPage.openDiary(context, previous.id);
      // "Painting saved" was said on the page that is gone; here it would
      // float over the Save button of the form and take its tap. Only that
      // one: an error said while opening the page stays.
      dismissPageTryPaintingSaved(messenger);
      if (!mounted) return;
      final ArtworkEntry? latest = diary.byId(previous.id);
      if (latest == null || latest.paintedPhoto == previous.paintedPhoto) {
        return;
      }
      // The painting is already saved in the diary: the page that came back
      // is the new starting point, not an unsaved change.
      final List<String> added = <String>[
        for (final String id in latest.markerIds)
          if (!previous.markerIds.contains(id)) id,
      ];
      setState(() {
        _entry = latest;
        _replacedPainting = previous.paintedPhoto;
        _photosReady = false;
        _baseMarkerIds = <String>{..._baseMarkerIds, ...added}.toList();
        _markerIds = <String>{..._markerIds, ...added}.toList();
      });
      await _loadPhotos(scope);
    } finally {
      if (mounted) setState(() => _task = null);
    }
  }

  // ---------------------------------------------------------------------------
  // Fields
  // ---------------------------------------------------------------------------

  Future<void> _pickDate() async {
    if (_blocked) return;
    final DateTime today = DateTime.now();
    final DateTime last = _date.isAfter(today) ? _date : today;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(last.year, last.month, last.day),
    );
    if (picked == null || !mounted) return;
    setState(() => _date = picked);
  }

  Future<void> _chooseMarkers() async {
    if (_blocked || _choosingMarkers) return;
    _choosingMarkers = true;
    final AppScope scope = AppScope.of(context);
    try {
      var state = scope.settings.state;
      List<MarkerColor> catalog;
      while (true) {
        final revision = scope.markers.colorRevision;
        catalog = await scope.markers.loadCollectionCatalog(
          brand: state.brand,
          settings: state.settings,
          scope: state.scope,
        );
        if (!mounted ||
            _blocked ||
            !identical(scope, _scope) ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        final latest = scope.settings.state;
        if (state.brand == latest.brand &&
            state.scope == latest.scope &&
            identical(state.settings, latest.settings) &&
            revision == scope.markers.colorRevision) {
          break;
        }
        state = latest;
      }

      final settings = state.settings;
      final sets = settings.effectiveSetIds();
      final extras = settings.ownedMarkerCodes;
      final usableBrands = state.scope == BrandScope.mixedBrands
          ? usableOwnedBrands(
              colors: catalog,
              activeSetIds: sets,
              ownedMarkerCodes: extras,
              driedColorIds: scope.dried.ids,
            )
          : const <MarkerBrand>[];
      final bool mixed = usableBrands.length > 1;
      final brands = mixed ? usableBrands : [state.brand];
      final markers = [
        for (final brand in brands)
          ...ownedColors(
            colors: catalog,
            brand: brand,
            ownedSetIds: sets,
            ownedMarkerCodes: extras,
          ),
      ];
      await showInkSheet<void>(
        context: context,
        builder: (BuildContext context) => DiaryMarkerPickerSheet(
          markers: markers.isEmpty
              ? brandRangeColors(colors: catalog, brand: state.brand)
              : markers,
          showBrand: mixed,
          selected: _markerIds.toSet(),
          onChanged: (Set<String> picked) => setState(() {
            _markerIds = <String>[
              for (final String id in _markerIds)
                if (picked.contains(id)) id,
              for (final String id in picked)
                if (!_markerIds.contains(id)) id,
            ];
          }),
        ),
      );
    } finally {
      _choosingMarkers = false;
    }
  }

  Future<void> _choosePalette() async {
    if (_blocked) return;
    final AppScope scope = AppScope.of(context);
    final MarkerBrand current = scope.settings.brand;
    // The palettes of the current brand first, then those of every other
    // brand that has any: a brand without a saved palette adds nothing, so
    // the 15 brands never leave an empty section.
    final List<SavedPalette> palettes = <SavedPalette>[
      ...scope.savedPalettes.palettesOf(current),
      for (final MarkerBrand brand in MarkerBrand.values)
        if (brand != current) ...scope.savedPalettes.palettesOf(brand),
    ];
    final DiaryPaletteChoice? choice = await showInkSheet<DiaryPaletteChoice>(
      context: context,
      builder: (BuildContext context) =>
          DiaryPalettePickerSheet(palettes: palettes, selectedId: _paletteId),
    );
    if (choice == null || !mounted) return;
    setState(() => _paletteId = choice.paletteId);
  }

  // ---------------------------------------------------------------------------
  // Photos
  // ---------------------------------------------------------------------------

  Future<void> _pickPhoto(PhotoSource source) async {
    // Stored photos still loading: the list is about to be replaced, and a
    // photo added now would be lost or go unnoticed when leaving.
    if (!_photosReady ||
        _task != null ||
        _picking ||
        _photos.length >= ArtworkEntry.maxPhotos) {
      return;
    }
    setState(() {
      _picking = true;
      _error = null;
    });
    final PhotoPickResult result = await _picker.pick(source);
    if (!mounted) return;
    switch (result) {
      case PhotoPicked(:final Uint8List bytes):
        setState(() {
          _picking = false;
          if (_photos.length < ArtworkEntry.maxPhotos) {
            _photos.add(_DraftPhoto(bytes: bytes));
          }
        });
      case PhotoPickCancelled():
        setState(() => _picking = false);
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

  void _openViewer(int index) {
    if (_blocked) return;
    ArtworkPhotoViewer.open(
      context,
      photos: <Uint8List>[for (final _DraftPhoto p in _photos) p.bytes],
      initialIndex: index,
    );
  }

  // ---------------------------------------------------------------------------
  // Save and delete
  // ---------------------------------------------------------------------------

  bool get _canSave =>
      _title.text.trim().isNotEmpty &&
      _photosReady &&
      _task == null &&
      !_picking &&
      !_sharing;

  Future<void> _save() async {
    if (!_canSave) return;
    final AppScope scope = AppScope.of(context);
    final ModalRoute<dynamic> route = ModalRoute.of(context)!;
    setState(() => _task = _EntryTask.saving);
    FocusScope.of(context).unfocus();
    final ArtworkEntry? previous = _entry;
    final DateTime now = DateTime.now();
    final String id = previous?.id ?? now.microsecondsSinceEpoch.toString();
    final photos = List<_DraftPhoto>.of(_photos);
    final names = <String>[];
    final added = <String>[];
    String? paintedPhoto = previous?.paintedPhoto;
    PageTryDraft? editablePage;
    try {
      for (final _DraftPhoto photo in photos) {
        final String name =
            photo.name ?? await scope.artworkDiary.addPhoto(photo.bytes);
        names.add(name);
        if (photo.name == null) added.add(name);
        if (identical(photo, _initialPaintedPhoto)) {
          paintedPhoto = name;
          editablePage = widget.initialEditablePage;
        }
      }
      await scope.artworkDiary.save(
        ArtworkEntry(
          id: id,
          title: _title.text.trim(),
          date: _date,
          onWhat: _onWhat.text.trim(),
          status: _status,
          markerIds: _markerIds,
          paletteId: _paletteId,
          notes: _notes.text.trim(),
          photos: names,
          paintedPhoto: paintedPhoto,
          createdAtEpochMs:
              previous?.createdAtEpochMs ?? now.millisecondsSinceEpoch,
        ),
        editablePage: editablePage,
        basedOn: previous,
      );
    } catch (_) {
      await ArtworkPhotoReferences.of(scope.artworkDiary.photoStore)
          .deleteUnused(added);
      if (mounted) {
        setState(() => _task = null);
        showMessage(context, context.l10n.diarySaveFailed);
      }
      return;
    }
    try {
      if (editablePage != null) await widget.onSaved?.call(id, paintedPhoto!);
    } catch (_) {
      if (mounted) showMessage(context, context.l10n.pageTryDraftDeleteFailed);
    }
    if (!mounted) return;
    route.navigator?.removeRoute(route, true);
    // Only new work triggers the review policy.
    if (previous == null) unawaited(scope.reviewPrompt?.onSuccess());
  }

  Future<void> _delete() async {
    final ArtworkEntry? entry = widget.entry;
    if (entry == null || _task != null || !_photosReady) return;
    final AppScope scope = AppScope.of(context);
    final ModalRoute<dynamic> route = ModalRoute.of(context)!;
    final bool confirmed = await confirmAction(
      context,
      title: context.l10n.diaryDeleteTitle,
      body: context.l10n.diaryDeleteBody,
      confirmLabel: context.l10n.diaryDeleteConfirm,
    );
    if (!confirmed || !mounted || _task != null) return;
    setState(() => _task = _EntryTask.deleting);
    FocusScope.of(context).unfocus();
    try {
      await scope.artworkDiary.delete(entry.id);
    } catch (_) {
      // With the entry gone only the clean-up of its files failed: the
      // deletion is done.
      if (scope.artworkDiary.byId(entry.id) != null) {
        if (mounted) {
          setState(() => _task = null);
          showMessage(context, context.l10n.customOperationFailed);
        }
        return;
      }
    }
    if (mounted) route.navigator?.removeRoute(route, false);
  }

  // ---------------------------------------------------------------------------
  // Share
  // ---------------------------------------------------------------------------

  bool get _canShare =>
      _title.text.trim().isNotEmpty &&
      _photosReady &&
      _task == null &&
      !_sharing;

  /// Renders the entry as it is on screen (title, date, status, first photo,
  /// markers and palette) and opens the share sheet. Only on this tap: the
  /// photo is read from memory, drawn into the image and never sent anywhere
  /// else.
  Future<void> _share() async {
    if (!_canShare) return;
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    final AppScope scope = AppScope.of(context);
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final String date = MaterialLocalizations.of(context)
        .formatMediumDate(_date);
    final String status = _status == ArtworkStatus.inProgress
        ? l10n.diaryStatusInProgress
        : l10n.diaryStatusFinished;
    final String? linked = _paletteId;
    final SavedPalette? palette = linked == null
        ? null
        : findSavedPalette(scope, linked);
    final List<String> paletteIds = palette == null
        ? const <String>[]
        : paletteMarkerIds(palette);
    final String title = _title.text.trim();
    final String onWhat = _onWhat.text.trim();
    final List<String> markerIds = List<String>.of(_markerIds);
    final Uint8List? photo = _photos.isEmpty ? null : _photos.first.bytes;
    setState(() => _sharing = true);
    try {
      final Map<String, MarkerColor> colors = await loadMarkerColors(scope, [
        ...markerIds,
        ...paletteIds,
      ]);
      final List<MarkerColor> known = <MarkerColor>[
        for (final String id in markerIds) ?colors[id],
      ];
      final List<MarkerColor> shown = known
          .take(DiaryEntryCardLayout.maxMarkers)
          .toList();
      final int more = known.length - shown.length;
      await shareDiaryEntryCard(
        _shareSink,
        DiaryEntryCardData(
          title: title,
          meta: '$date · $status',
          onWhat: onWhat,
          photo: photo,
          markers: <DiaryEntryCardMarker>[
            for (final MarkerColor color in shown)
              DiaryEntryCardMarker(
                code: color.newCode,
                name: color.newName,
                hex: color.hex,
              ),
          ],
          moreMarkers: more,
          moreText: more > 0 ? l10n.diaryShareMore(more) : '',
          markersLabel: l10n.diaryMarkersTitle,
          paletteLabel: l10n.diaryPaletteTitle,
          paletteName: palette?.name ?? '',
          paletteHexes: <String>[
            for (final String id in paletteIds) ?colors[id]?.hex,
          ],
        ),
      );
    } catch (_) {
      if (!mounted || route?.isActive == false) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const ValueKey<String>('diary-share-failed'),
            content: Text(l10n.shareFailed),
          ),
        );
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  /// The room over the Title field for its floating label. Focused or filled,
  /// the label sits half over the top border, so when the text is large it
  /// rises above the 8 dp the page leaves there and the scroll view cuts it.
  double _titleLabelRoom(BuildContext context) {
    final TextStyle label = AppTypography.secondary;
    final double height =
        MediaQuery.textScalerOf(context).scale(label.fontSize!) *
        (label.height ?? 1.2);
    // The label floats at 75 % of its size, centred on the border.
    return math.max(InkSpacing.group, height * 0.75 / 2);
  }

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    final AppLocalizations l10n = context.l10n;
    final AppScope scope = AppScope.of(context);
    final String? linked = _paletteId;
    final SavedPalette? palette = linked == null
        ? null
        : findSavedPalette(scope, linked);
    final bool paletteGone = linked != null && palette == null;
    final bool full = _photos.length >= ArtworkEntry.maxPhotos;

    final Widget page = Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? l10n.diaryNewTitle : l10n.diaryEditTitle),
        actions: <Widget>[
          InkOverflowMenu(
            key: const ValueKey<String>('diary-overflow'),
            items: <InkMenuItem>[
              InkMenuItem(
                key: const ValueKey<String>('diary-share'),
                label: l10n.diaryShareButton,
                icon: InkIcons.share,
                // Nothing to share until the entry has a title (and while it
                // is saving or sharing): the item stays, dimmed, so the menu
                // does not change size.
                enabled: _canShare,
                onSelected: _share,
              ),
              if (!_isNew)
                InkMenuItem(
                  key: const ValueKey<String>('diary-delete'),
                  label: l10n.diaryDelete,
                  icon: InkIcons.trash2,
                  destructive: true,
                  enabled: _task == null && _photosReady,
                  onSelected: _delete,
                ),
            ],
          ),
          const SizedBox(width: InkSpacing.s4),
        ],
      ),
      body: InkReadableWidth(
        child: SafeArea(
          child: SingleChildScrollView(
            key: ArtworkEntryPage.pageKey,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(
              InkSpacing.gutter,
              _titleLabelRoom(context),
              InkSpacing.gutter,
              InkSpacing.pageBottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  key: const ValueKey<String>('diary-title'),
                  controller: _title,
                  autofocus: _isNew,
                  textInputAction: TextInputAction.next,
                  textCapitalization: TextCapitalization.sentences,
                  inputFormatters: <TextInputFormatter>[
                    LengthLimitingTextInputFormatter(120),
                  ],
                  style: AppTypography.body.copyWith(color: ink.fg),
                  decoration: InputDecoration(labelText: l10n.diaryTitleLabel),
                ),
                const SizedBox(height: InkSpacing.section),
                // Title, then the photos and the markers used: the essentials of
                // an entry. Everything else is one tap away in "More details".
                InkSectionHeading(l10n.diaryPhotosTitle),
                const SizedBox(height: InkSpacing.group),
                Text(
                  l10n.diaryPhotosHelp(ArtworkEntry.maxPhotos),
                  style: AppTypography.secondary.copyWith(color: ink.fg2),
                ),
                if (_photoReadFailed) ...[
                  const SizedBox(height: InkSpacing.group),
                  Text(
                    l10n.matchPickFailed,
                    style: AppTypography.secondary.copyWith(color: ink.error),
                  ),
                  InkButton.text(
                    label: l10n.commonTryAgain,
                    onPressed: () {
                      setState(() => _photoReadFailed = false);
                      _loadPhotos(scope);
                    },
                  ),
                ],
                if (_photos.isNotEmpty) ...<Widget>[
                  const SizedBox(height: InkSpacing.block),
                  Wrap(
                    spacing: InkSpacing.s8,
                    runSpacing: InkSpacing.s8,
                    children: <Widget>[
                      for (int i = 0; i < _photos.length; i++) _buildThumb(i),
                    ],
                  ),
                ],
                if (_error != null) ...<Widget>[
                  const SizedBox(height: InkSpacing.group),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      InkIcon(
                        InkIcons.alertCircle,
                        size: InkGeometry.smallIcon,
                        color: ink.error,
                      ),
                      const SizedBox(width: InkSpacing.s8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: AppTypography.secondary.copyWith(
                            color: ink.fg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: InkSpacing.block),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: InkButton(
                        key: const ValueKey<String>('diary-photo-camera'),
                        label: l10n.matchCameraButton,
                        icon: InkIcons.camera,
                        variant: InkButtonVariant.smallSecondary,
                        expand: true,
                        onPressed: !_photosReady || _picking || full
                            ? null
                            : () => _pickPhoto(PhotoSource.camera),
                      ),
                    ),
                    const SizedBox(width: InkSpacing.buttonGap),
                    Expanded(
                      child: InkButton(
                        key: const ValueKey<String>('diary-photo-gallery'),
                        label: l10n.matchGalleryButton,
                        icon: InkIcons.image,
                        variant: InkButtonVariant.smallSecondary,
                        expand: true,
                        onPressed: !_photosReady || _picking || full
                            ? null
                            : () => _pickPhoto(PhotoSource.gallery),
                      ),
                    ),
                  ],
                ),
                if (_editablePage != null &&
                    _photos.any(
                      (photo) =>
                          photo.name ==
                          (_replacedPainting ?? _entry?.paintedPhoto),
                    )) ...[
                  const SizedBox(height: InkSpacing.buttonGap),
                  InkButton.secondary(
                    key: const ValueKey<String>('diary-continue-painting'),
                    label: l10n.diaryContinuePainting,
                    expand: true,
                    onPressed: _task != null || !_photosReady
                        ? null
                        : _continuePainting,
                  ),
                ],
                const SizedBox(height: InkSpacing.section),
                InkSectionHeading(l10n.diaryMarkersTitle),
                const SizedBox(height: InkSpacing.group),
                if (_markerIds.isNotEmpty) ...<Widget>[
                  _buildMarkerChips(),
                  const SizedBox(height: InkSpacing.group),
                ],
                Align(
                  alignment: Alignment.centerLeft,
                  child: InkButton.secondary(
                    key: const ValueKey<String>('diary-markers-choose'),
                    label: l10n.diaryMarkersChoose,
                    icon: InkIcons.plus,
                    onPressed: _chooseMarkers,
                  ),
                ),
                const SizedBox(height: InkSpacing.section),
                _caps(l10n.diaryStatusLabel),
                const SizedBox(height: InkSpacing.group),
                InkSegmented<ArtworkStatus>(
                  key: const ValueKey<String>('diary-status'),
                  expand: true,
                  semanticLabel: l10n.diaryStatusLabel,
                  segments: <InkSegment<ArtworkStatus>>[
                    InkSegment<ArtworkStatus>(
                      value: ArtworkStatus.finished,
                      label: l10n.diaryStatusFinished,
                    ),
                    InkSegment<ArtworkStatus>(
                      value: ArtworkStatus.inProgress,
                      label: l10n.diaryStatusInProgress,
                    ),
                  ],
                  selected: _status,
                  onChanged: (ArtworkStatus value) =>
                      setState(() => _status = value),
                ),
                const SizedBox(height: InkSpacing.section),
                InkDisclosure(
                  key: const ValueKey<String>('diary-details'),
                  title: l10n.diaryMoreDetails,
                  expanded: _detailsOpen,
                  padding: EdgeInsets.zero,
                  onToggle: () => setState(() => _detailsOpen = !_detailsOpen),
                  child: Padding(
                    padding: const EdgeInsets.only(top: InkSpacing.block),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        TextField(
                          key: const ValueKey<String>('diary-on-what'),
                          controller: _onWhat,
                          textInputAction: TextInputAction.next,
                          textCapitalization: TextCapitalization.sentences,
                          inputFormatters: <TextInputFormatter>[
                            LengthLimitingTextInputFormatter(120),
                          ],
                          style: AppTypography.body.copyWith(color: ink.fg),
                          decoration: InputDecoration(
                            labelText: l10n.diaryOnWhatLabel,
                            hintText: l10n.diaryOnWhatHint,
                          ),
                        ),
                        const SizedBox(height: InkSpacing.buttonGap),
                        InkListCard(
                          children: <Widget>[
                            InkListRow(
                              key: const ValueKey<String>('diary-date'),
                              label: l10n.diaryDateLabel,
                              value: MaterialLocalizations.of(context)
                                  .formatMediumDate(_date),
                              chevron: true,
                              onTap: _pickDate,
                            ),
                          ],
                        ),
                        const SizedBox(height: InkSpacing.buttonGap),
                        InkListCard(
                          children: <Widget>[
                            InkListRow(
                              key: const ValueKey<String>('diary-palette'),
                              label: l10n.diaryPaletteTitle,
                              value: palette?.name ?? l10n.diaryPaletteNone,
                              subtitle: paletteGone
                                  ? l10n.diaryPaletteMissing
                                  : null,
                              chevron: true,
                              onTap: _choosePalette,
                            ),
                          ],
                        ),
                        if (palette != null) ...<Widget>[
                          const SizedBox(height: InkSpacing.group),
                          DiaryPaletteStrip(palette: palette, colorHeight: 24),
                        ],
                        const SizedBox(height: InkSpacing.buttonGap),
                        TextField(
                          key: const ValueKey<String>('diary-notes'),
                          controller: _notes,
                          minLines: 3,
                          maxLines: 8,
                          keyboardType: TextInputType.multiline,
                          textCapitalization: TextCapitalization.sentences,
                          inputFormatters: <TextInputFormatter>[
                            LengthLimitingTextInputFormatter(2000),
                          ],
                          style: AppTypography.body.copyWith(color: ink.fg),
                          decoration: InputDecoration(
                            labelText: l10n.diaryNotesLabel,
                            hintText: l10n.diaryNotesHint,
                            alignLabelWithHint: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: InkSpacing.section),
                // Save entry is the only primary action of the form; share and
                // delete live in the header's "More actions".
                InkButton(
                  key: const ValueKey<String>('diary-save'),
                  label: l10n.diarySave,
                  expand: true,
                  loading: _task == _EntryTask.saving,
                  onPressed: _canSave ? _save : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    _shownDirty = _hasChanges;
    return PopScope<bool>(
      // Back and the arrow of the bar end here: an entry with something
      // unsaved asks before it goes; saving or deleting never lets go. With
      // unsaved changes the swipe back of iOS is simply blocked (it never
      // reaches this callback), so nothing is lost.
      canPop: !_blocked && !_shownDirty,
      onPopInvokedWithResult: (bool didPop, bool? result) {
        if (didPop || _blocked) return;
        unawaited(_confirmDiscard());
      },
      child: ExcludeFocus(
        excluding: _blocked,
        child: AbsorbPointer(absorbing: _blocked, child: page),
      ),
    );
  }

  Widget _caps(String text) => Text(
    AppTypography.caps(text),
    style: AppTypography.capsStyle.copyWith(color: InkColors.of(context).fg2),
  );

  Widget _buildMarkerChips() {
    final activeBrand = AppScope.of(context).settings.brand;
    final brands = {
      for (final id in _markerIds) MarkerBrand.fromId(id.split(':').first),
    };
    return MarkerLookup(
      ids: _markerIds,
      builder: (BuildContext context, Map<String, MarkerColor> colors) {
        Widget chip(String id) {
          final marker = colors[id];
          final int colon = id.indexOf(':');
          final String code = marker?.newCode ?? id.substring(colon + 1);
          final brand = MarkerBrand.fromId(
            marker?.brandId ?? id.split(':').first,
          );
          final bool showBrand = brands.length > 1 || brand != activeBrand;
          final l10n = context.l10n;
          return _MarkerChip(
            key: ValueKey<String>('diary-marker-chip-$id'),
            code: showBrand ? '${brandShortLabel(l10n, brand)} $code' : code,
            spokenCode: showBrand ? '${brandLabel(l10n, brand)} $code' : code,
            hex: marker?.hex,
            onRemove: () => setState(() => _markerIds.remove(id)),
          );
        }

        return Wrap(
          spacing: InkSpacing.chipGap,
          runSpacing: InkSpacing.s4,
          children: _markerIds.map(chip).toList(),
        );
      },
    );
  }

  Widget _buildThumb(int index) {
    final InkColors ink = InkColors.of(context);
    return SizedBox.square(
      dimension: _thumb,
      child: Stack(
        children: <Widget>[
          DiaryPhotoImage(
            key: ValueKey<String>('diary-photo-$index'),
            bytes: _photos[index].bytes,
            size: _thumb,
            semanticLabel: context.l10n.diaryPhotoSemantic(
              index + 1,
              _photos.length,
            ),
            onTap: () => _openViewer(index),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: ink.surface.withValues(alpha: InkOpacity.overPhoto),
                borderRadius: InkRadii.controlRadius,
              ),
              child: InkIconButton(
                key: ValueKey<String>('diary-photo-remove-$index'),
                icon: InkIcons.x,
                tooltip: context.l10n.diaryPhotoRemove,
                onPressed: _photosReady
                    ? () => setState(() => _photos.removeAt(index))
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A removable marker of the form: its colour and code, and an x. 36 high
/// inside a 44 hit area, like [InkChip].
class _MarkerChip extends StatelessWidget {
  const _MarkerChip({
    super.key,
    required this.code,
    required this.spokenCode,
    required this.hex,
    required this.onRemove,
  });

  final String code;
  final String spokenCode;

  /// The colour, or `null` when the catalogue does not know the marker.
  final String? hex;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final InkColors ink = InkColors.of(context);
    return Semantics(
      button: true,
      label: context.l10n.diaryMarkerRemove(spokenCode),
      onTap: onRemove,
      excludeSemantics: true,
      child: InkWell(
        onTap: onRemove,
        customBorder: const RoundedRectangleBorder(
          borderRadius: InkRadii.controlRadius,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: InkGeometry.target,
            minHeight: InkGeometry.target,
          ),
          child: Center(
            widthFactor: 1,
            child: Container(
              constraints: const BoxConstraints(
                minHeight: InkGeometry.chipHeight,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: InkSpacing.s10,
                vertical: InkSpacing.s4,
              ),
              decoration: ShapeDecoration(
                color: ink.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: InkRadii.controlRadius,
                  side: BorderSide(color: ink.line),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (hex != null) ...<Widget>[
                    SwatchBlock(
                      hex: hex!,
                      size: InkGeometry.swatchXs,
                      radius: InkRadii.xs,
                    ),
                    const SizedBox(width: InkSpacing.s6),
                  ],
                  Flexible(
                    child: Text(
                      code,
                      style: AppTypography.data.copyWith(color: ink.fg),
                    ),
                  ),
                  const SizedBox(width: InkSpacing.s6),
                  InkIcon(
                    InkIcons.x,
                    size: InkGeometry.smallIcon,
                    color: ink.fg2,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
