import 'dart:async';
import 'dart:convert';

import '../core/custom_marker_codes.dart';
import '../core/model/custom_marker.dart';
import '../core/models.dart';
import 'ai_settings.dart';
import 'ai_settings_repository.dart';
import 'app_settings_repository.dart';
import 'app_settings_state.dart';
import 'artwork_diary_repository.dart';
import 'artwork_photo_store.dart';
import 'blend_recipe_repository.dart';
import 'brand_scoping.dart';
import 'color_id_set_repository.dart';
import 'color_match_history_repository.dart';
import 'custom_marker_repository.dart';
import 'custom_marker_service.dart';
import 'data_exceptions.dart';
import 'idea_favorites_repository.dart';
import 'marker_extras_repository.dart';
import 'own_color_repository.dart';
import 'recovery_protection.dart';
import 'restore_state.dart';
import 'saved_palette_repository.dart';
import 'user_data_recovery.dart' show UserData;
import 'wishlist_ownership_sync.dart';

/// Export and import of user data as a versioned, plain (unencrypted) JSON
/// document.
///
/// The document holds settings + favourites, saved palettes, colour-match
/// history, the colours the user stored for their own markers, the wishlist,
/// the dried-out markers, the markers that are running out with their refill
/// notes and the names of their swatch photos, the artwork diary entries, the
/// blending recipes, the favourite ideas with the ideas opened last, and the
/// non-secret AI settings. It never contains an
/// API key or any other secret: those live
/// behind `SecretStore` and are out of scope here. The diary entries carry
/// their text, date, marker ids, palette id and the *names* of their photo
/// files (and so do the swatch photos and the blending recipes), never the
/// photos themselves: the document goes to the clipboard.
/// Encryption/password variants are also out of scope.
///
/// The envelope is:
///
/// ```json
/// {
///   "version": 1,
///   "appSettings": { ...AppSettingsState... },
///   "savedPalettes": { "<brandId>": [ ...SavedPalette... ] },
///   "colorMatchHistory": [ ...ColorMatchPick... ],
///   "ownColors": { "<brandId>:<CODE>": "rrggbb" },
///   "wishlist": [ "<brandId>:<CODE>", ... ],
///   "driedMarkers": [ "<brandId>:<CODE>", ... ],
///   "runningOutMarkers": [ "<brandId>:<CODE>", ... ],
///   "refillNotes": { "<brandId>:<CODE>": "text" },
///   "swatchPhotos": { "<brandId>:<CODE>": "sw-<name>.jpg" },
///   "artworkDiary": [ ...ArtworkEntry... ],
///   "blendRecipes": [ ...BlendRecipe... ],
///   "aiSettings": { ...AiSettings... },
///   "ideaFavorites": [ "<ideaId>", ... ],
///   "recentIdeas": [ "<ideaId>", ... ],
///   "customMarkers": { "version": 1, "sets": [ ... ], "markers": [ ... ] }
/// }
/// ```
///
/// Custom markers (docs/ideas/custom-markers.md §5.7), while this build
/// offers them ([MarkerBrand.offersCustom]): `customMarkers` is always
/// written, and the document is version 2 as soon as anything refers to a
/// custom marker, so an older build refuses it instead of reading `custom:`
/// ids as Ohuhu ones. While they are not offered the document is exactly the
/// version 1 document of 1.7.
///
/// The inner objects use the Kotlin wire field names (`SavedPalette.toJson`,
/// `ColorMatchPick.toJson`, and so on), which is what makes a backup written by
/// the Kotlin `BackupCodec` plain variant importable here.
final class BackupService {
  BackupService({
    required this.appSettings,
    required this.savedPalettes,
    required this.history,
    required this.aiSettings,
    required this.ownColors,
    required this.wishlist,
    required this.dried,
    required this.artworkDiary,
    required this.ideaFavorites,
    this.recipes,
    this.markerExtras,
    CustomMarkerRepository? customMarkers,
    this.customService,
    this.wishlistSync,
    this.restoreState,
    this.recoveryProtection,
  }) : customMarkers = customMarkers ?? customService?.repository;

  /// The newest version this build writes and reads: 2 once anything refers
  /// to a custom marker (spec §5.7.2). A document with nothing custom is still
  /// written as version 1.
  static const int currentVersion = 2;

  /// The version of the documents before custom markers.
  static const int legacyVersion = 1;

  /// The newest version this build reads now: [currentVersion] while custom
  /// markers are offered, else [legacyVersion], so a build without them
  /// refuses a version 2 document as the builds before it do.
  static int get readableVersion =>
      MarkerBrand.offersCustom ? currentVersion : legacyVersion;

  /// The root key of the custom markers section.
  static const String customMarkersField = 'customMarkers';

  static const String versionField = 'version';

  /// The most characters a backup document may have.
  ///
  /// The documents the app writes are far below it (the diary texts and the
  /// photo file names are the only free text). A bigger one is refused
  /// instead of read, so a hostile document cannot make the app walk an
  /// unbounded amount of data.
  static const int maxDocumentLength = 4 * 1024 * 1024;

  /// The longest an idea id may be.
  ///
  /// The ids of the ideas catalogue are short words; anything longer is not
  /// an id this build could have written.
  static const int maxIdeaIdLength = 64;

  /// The shape of an idea id: the lower-case words of the catalogue, joined
  /// with underscores.
  static final RegExp _ideaIdPattern = RegExp(r'^[a-z0-9_]+$');

  final AppSettingsRepository appSettings;
  final SavedPaletteRepository savedPalettes;
  final ColorMatchHistoryRepository history;
  final AiSettingsRepository aiSettings;
  final OwnColorRepository ownColors;
  final WishlistRepository wishlist;
  final DriedMarkerRepository dried;
  final ArtworkDiaryRepository artworkDiary;

  /// The favourite ideas and the ideas opened last.
  final IdeaFavoritesRepository ideaFavorites;

  /// The user's blending recipes. Without it the backup carries none and an
  /// imported document's recipes are ignored.
  final BlendRecipeRepository? recipes;

  /// The ink level, the refill notes and the swatch photos of the markers.
  /// Without it the three sections are neither written nor read.
  final MarkerExtrasRepository? markerExtras;

  /// The custom sets and markers. Without it a backup carries an empty
  /// section and the section of an imported document is not written.
  final CustomMarkerRepository? customMarkers;

  /// The queue of custom marker operations: a restore runs alone in it
  /// ([CustomMarkerService.exclusive]).
  final CustomMarkerService? customService;

  /// Paused while a restore runs ([WishlistOwnershipSync.runSuppressed]), so
  /// the restored ownership never removes restored wishes.
  final WishlistOwnershipSync? wishlistSync;
  final RestoreState? restoreState;

  /// What is on hold until the data is certain: a finished restore may end it.
  final RecoveryProtection? recoveryProtection;

  /// Serialises the current state. Deterministic for a given state, so
  /// `export -> import -> export` is byte-identical.
  ///
  /// [pagesHoldCustom]: the editable diary pages that travel with the
  /// document (a ZIP backup) refer to a custom marker, which makes it a
  /// version 2 document too.
  String exportJson({bool pretty = false, bool pagesHoldCustom = false}) {
    final MarkerExtrasRepository? extras = markerExtras;
    final bool custom = MarkerBrand.offersCustom;
    final Map<String, String> own = custom
        ? <String, String>{
            // A custom marker carries its own colour: an own colour for one
            // is never written (a document that holds one is refused).
            for (final MapEntry<String, String> entry
                in ownColors.colors.entries)
              if (!_isCustomRef(entry.key)) entry.key: entry.value,
          }
        : ownColors.colors;
    final payload = <String, dynamic>{
      versionField: legacyVersion,
      'appSettings': appSettings.state.toJson(),
      'savedPalettes': {
        for (final entry in savedPalettes.exportByBrand().entries)
          entry.key: [for (final palette in entry.value) palette.toJson()],
      },
      'colorMatchHistory': [for (final pick in history.entries) pick.toJson()],
      'ownColors': own,
      'wishlist': wishlist.ids.toList(),
      'driedMarkers': dried.ids.toList(),
      if (extras != null) ...<String, dynamic>{
        'runningOutMarkers': extras.runningOutIds.toList()..sort(),
        'refillNotes': extras.notes,
        'swatchPhotos': extras.photoNames,
      },
      'artworkDiary': [
        for (final entry in artworkDiary.entries) entry.toJson(),
      ],
      if (recipes != null)
        'blendRecipes': [for (final r in recipes!.recipes) r.toJson()],
      'aiSettings': aiSettings.value.toJson(),
      'ideaFavorites': ideaFavorites.favorites.toList()..sort(),
      'recentIdeas': ideaFavorites.recent,
    };
    if (custom) {
      final CustomCatalog catalog =
          customMarkers?.snapshot ?? CustomCatalog.empty;
      payload[customMarkersField] = catalog.toJson();
      if (!catalog.isEmpty || pagesHoldCustom || _refersToCustom()) {
        payload[versionField] = currentVersion;
        // A version 2 reader is strict: what older builds left behind (a
        // palette in another brand's list, an id of an unknown brand) is
        // written the way the stores read it (spec §5.7.3).
        payload['savedPalettes'] = {
          for (final entry in _writablePalettes(
            savedPalettes.exportByBrand(),
          ).entries)
            entry.key: [for (final palette in entry.value) palette.toJson()],
        };
      }
    }
    final String document = pretty
        ? const JsonEncoder.withIndent('  ').convert(payload)
        : jsonEncode(payload);
    // The writer never hands out a backup its own reader refuses.
    if (custom) checkWritten(document);
    return document;
  }

  /// Checks [document], one [exportJson] wrote, with the reader, and the
  /// editable pages that travel with it ([pageMarkerIds]). Throws a
  /// [BackupExportException] when the reader would refuse it.
  void checkWritten(
    String document, {
    Iterable<String> pageMarkerIds = const <String>[],
  }) {
    try {
      _readDocument(document, pageMarkerIds: pageMarkerIds);
    } on BackupFormatException catch (error) {
      throw BackupExportException(
        'the backup would not restore: ${error.message}',
      );
    }
  }

  /// [id] (`brandId:CODE`, an automatic `~` included) as a version 2 reader
  /// accepts it: a known brand as it is; anything else the way the stores
  /// read it (a `custom` with stray `~` or spaces as custom, an unknown brand
  /// as Ohuhu). An id that cannot be read at all comes back unchanged.
  static String writableMarkerId(String id) {
    final bool automatic = id.startsWith('~');
    final String bare = automatic ? id.substring(1) : id;
    final int separator = bare.indexOf(':');
    if (separator < 0) return id;
    final String brand = bare.substring(0, separator);
    final String code = bare.substring(separator + 1);
    if (brand == customBrandId
        ? isCanonicalCustomCode(code)
        : MarkerBrand.byId.containsKey(brand)) {
      return id;
    }
    final String clean = brand.replaceFirst(RegExp(r'^~+'), '').trim();
    final String? fixed = clean == customBrandId
        ? switch (canonicalCustomCode(code)) {
            final String canonical => '$customBrandId:$canonical',
            null => null,
          }
        : scopedColorId('$clean:$code');
    if (fixed == null) return id;
    return automatic ? '~$fixed' : fixed;
  }

  /// The stored palettes as a version 2 document holds them: each under its
  /// own brand, ids of unknown brands read as the app reads them, newest
  /// first. Throws a [BackupExportException] when moving one would lose a
  /// palette (an id or content clash, or more than a brand keeps).
  static Map<String, List<SavedPalette>> _writablePalettes(
    Map<String, List<SavedPalette>> stored,
  ) {
    final Map<String, List<SavedPalette>> kept = <String, List<SavedPalette>>{};
    final Map<String, List<SavedPalette>> moved =
        <String, List<SavedPalette>>{};
    for (final MapEntry<String, List<SavedPalette>> bucket in stored.entries) {
      for (final SavedPalette palette in bucket.value) {
        final SavedPalette writable = _writablePalette(palette);
        (writable.brandId == bucket.key ? kept : moved)
            .putIfAbsent(writable.brandId, () => <SavedPalette>[])
            .add(writable);
      }
    }
    String signature(SavedPalette p) => <Object>[
      p.name,
      p.baseCode,
      p.mode.toJson(),
      p.paletteSize,
      p.colorCodes.join(','),
    ].join('|');
    for (final MapEntry<String, List<SavedPalette>> entry in moved.entries) {
      final List<SavedPalette> target = kept.putIfAbsent(
        entry.key,
        () => <SavedPalette>[],
      );
      for (final SavedPalette palette in entry.value) {
        final List<SavedPalette> clashes = <SavedPalette>[
          for (final SavedPalette other in target)
            if ((palette.id.isNotEmpty && other.id == palette.id) ||
                signature(other) == signature(palette))
              other,
        ];
        if (clashes.isEmpty) {
          target.add(palette);
        } else if (!clashes.every((SavedPalette other) => other == palette)) {
          throw BackupExportException(
            'two saved palettes of "${entry.key}" are the same palette',
          );
        }
      }
      // Newest first, as each list is kept; a stable sort keeps the stored
      // order of palettes saved at the same instant.
      final List<SavedPalette> ordered = <SavedPalette>[
        for (final int i
            in (List<int>.generate(target.length, (int i) => i)
              ..sort((int a, int b) {
                final int byDate = target[b].createdAtEpochMs.compareTo(
                  target[a].createdAtEpochMs,
                );
                return byDate != 0 ? byDate : a.compareTo(b);
              })))
          target[i],
      ];
      if (ordered.length > SavedPaletteRepository.maxPerBrand) {
        throw BackupExportException(
          'more than ${SavedPaletteRepository.maxPerBrand} saved palettes of '
          '"${entry.key}"',
        );
      }
      kept[entry.key] = ordered;
    }
    return <String, List<SavedPalette>>{
      for (final MarkerBrand brand in MarkerBrand.values)
        if (kept[brand.id]?.isNotEmpty ?? false) brand.id: kept[brand.id]!,
    };
  }

  /// [palette] with a known brand and ids a version 2 reader accepts; the
  /// same object when nothing changes.
  static SavedPalette _writablePalette(SavedPalette palette) {
    final String brandId = MarkerBrand.byId.containsKey(palette.brandId)
        ? palette.brandId
        : MarkerBrand.fromId(palette.brandId).id;
    String code(String raw) => raw.contains(':') ? writableMarkerId(raw) : raw;
    final String baseCode = code(palette.baseCode);
    final List<String> colorCodes = palette.colorCodes.map(code).toList();
    if (brandId == palette.brandId &&
        baseCode == palette.baseCode &&
        _sameCodes(colorCodes, palette.colorCodes)) {
      return palette;
    }
    return SavedPalette(
      id: palette.id,
      brandId: brandId,
      name: palette.name,
      baseCode: baseCode,
      baseName: palette.baseName,
      mode: palette.mode,
      paletteSize: palette.paletteSize,
      createdAtEpochMs: palette.createdAtEpochMs,
      colorCodes: colorCodes,
      isCustom: palette.isCustom,
      scenarioName: palette.scenarioName,
    );
  }

  /// Whether the data the document carries refers to a custom marker
  /// anywhere (spec §5.7.2): the active brand, a saved palette, a Match pick
  /// or an id in any store. The same rules the import uses to find one.
  bool _refersToCustom() {
    final AppSettingsState settings = appSettings.state;
    if (settings.brand.id == customBrandId) return true;
    bool any(Iterable<String> ids) => ids.any(_isCustomRef);
    if (any(settings.settings.extraMarkerIds) || any(settings.favorites)) {
      return true;
    }
    for (final MapEntry<String, List<SavedPalette>> bucket
        in savedPalettes.exportByBrand().entries) {
      if (_isCustomBrand(bucket.key)) return true;
      for (final SavedPalette palette in bucket.value) {
        if (_paletteRefersToCustom(palette)) return true;
      }
    }
    if (history.entries.any((p) => _isCustomBrand(p.brandId))) return true;
    if (any(wishlist.ids) || any(dried.ids)) return true;
    final MarkerExtrasRepository? extras = markerExtras;
    if (extras != null &&
        (any(extras.runningOutIds) ||
            any(extras.notes.keys) ||
            any(extras.photoNames.keys))) {
      return true;
    }
    for (final ArtworkEntry entry in artworkDiary.entries) {
      if (any(entry.markerIds)) return true;
    }
    for (final BlendRecipe recipe in recipes?.recipes ?? const []) {
      if (any(recipe.markerIds)) return true;
    }
    return false;
  }

  /// Runs [action] as a restore: alone in the queue of custom marker
  /// operations and with the wishlist sync paused (spec §5.7.5). A restore
  /// already running inside one runs [action] directly.
  Future<T> runRestore<T>(Future<T> Function() action) async {
    if (Zone.current[_restoreZone] is _RestoreAttempt) return action();
    final WishlistOwnershipSync? sync = wishlistSync;
    final attempt = _RestoreAttempt(restoreState);
    final CustomMarkerService? service = customService;
    Future<T> guarded() async {
      final T result = await runZoned(
        () => attempt.run(
          () => sync == null ? action() : sync.runSuppressed(action),
        ),
        zoneValues: <Object?, Object?>{_restoreZone: attempt},
      );
      // Committed: an operation from before it must not be rolled back on
      // the restored markers.
      if (attempt.restored?.sections.contains(UserData.customMarkers) ??
          false) {
        await service?.dropJournal();
      }
      return result;
    }

    final T result = service == null
        ? await guarded()
        : await service.exclusive(guarded, recoverJournal: false);
    final RestoredData? restored = attempt.restored;
    if (restored == null) return result;
    if (restored.sections.contains(UserData.customMarkers)) {
      try {
        await customMarkers?.dismissDamagedNotice();
      } catch (_) {
        // The notice may be shown again.
      }
    }
    // Out of the queue: lifting the protection uses it.
    await recoveryProtection?.restored(restored);
    return result;
  }

  static final Object _restoreZone = Object();

  Future<void> beginRestoreWrites() async {
    await (Zone.current[_restoreZone] as _RestoreAttempt?)?.begin();
  }

  bool get restoreRollbackIncomplete =>
      (Zone.current[_restoreZone] as _RestoreAttempt?)?.rollbackComplete ==
      false;

  void restoreRollbackFailed() {
    (Zone.current[_restoreZone] as _RestoreAttempt?)?.rollbackComplete = false;
  }

  /// Restores the state from [source], replacing every section the document
  /// carries. Missing sections are left untouched; unknown fields are ignored.
  ///
  /// The whole document is read and checked before anything is written, so a
  /// document that is refused leaves the data the user has exactly as it was:
  /// the diary, its photos and the palettes included.
  ///
  /// Throws a [BackupFormatException] for anything that is not a readable
  /// backup document.
  /// For a ZIP import, [acceptedPages] lists the editable pages staged with
  /// their photos. A missing page clears just the editable association.
  /// [pageMarkerIds] are the marker ids those pages hold
  /// ([PageTryDraft.markerIdsIn]): they are checked with the document.
  ///
  /// Runs as a restore ([runRestore]). Returns what the document held and
  /// how many references to deleted custom markers were left out.
  ///
  /// [photoRenames]: photos of the archive staged under another name (one
  /// that would have overwritten a photo the restore keeps); the document's
  /// references follow them.
  ///
  /// A restore that fails part of the way puts back every store it had
  /// written, the custom catalogue included, before it throws.
  Future<BackupSummary> importJson(
    String source, {
    Set<String>? acceptedPages,
    Iterable<String> pageMarkerIds = const <String>[],
    Map<String, String> photoRenames = const <String, String>{},
  }) async => importChecked(
    CheckedBackup._(_readDocument(source, pageMarkerIds: pageMarkerIds)),
    acceptedPages: acceptedPages,
    photoRenames: photoRenames,
  );

  /// [importJson] for a document [readArchiveFileNames] already read and
  /// checked.
  Future<BackupSummary> importChecked(
    CheckedBackup checked, {
    Set<String>? acceptedPages,
    Map<String, String> photoRenames = const <String, String>{},
  }) {
    final _BackupDocument document = _renamePhotos(
      checked._document,
      photoRenames,
    );
    return runRestore(() => _writeDocument(document, acceptedPages));
  }

  /// The swatch photos of custom markers a restore keeps: a document made
  /// before custom markers merges them (spec §5.7.4), so an incoming photo
  /// must not take one of their names.
  Set<String> get keptPhotoNames {
    final MarkerExtrasRepository? extras = markerExtras;
    if (extras == null || !MarkerBrand.offersCustom) return const <String>{};
    return <String>{
      for (final MapEntry<String, String> entry in extras.photoNames.entries)
        if (_isCustomRef(entry.key)) entry.value,
    };
  }

  /// Reads and checks [source] as a backup document, without writing
  /// anything.
  ///
  /// This is the very check the import runs, so a document refused here
  /// would be refused there too: a caller that wants to know whether a
  /// document is readable before it replaces anything can ask.
  ///
  /// Throws a [BackupFormatException] for anything that is not a readable
  /// backup document ([BackupInconsistentException] for one that contradicts
  /// itself). Returns what a restore of it does, for the confirmation.
  ///
  /// The count of references left out includes those of the stores the
  /// document does not carry, as they are on the device now.
  BackupSummary validateJson(
    String source, {
    Iterable<String> pageMarkerIds = const <String>[],
  }) => summaryOf(
    CheckedBackup._(_readDocument(source, pageMarkerIds: pageMarkerIds)),
  );

  /// What restoring [checked] does to the data as it is now.
  BackupSummary summaryOf(CheckedBackup checked) {
    final _BackupDocument document = checked._document;
    return document.summary.leaving(_reconcileOmitted(document).dropped);
  }

  /// The photo names the diary entries of [source] refer to, read and
  /// checked, without writing anything.
  ///
  /// The whole document is read and checked, exactly as [validateJson] does,
  /// so a document that is refused throws a [BackupFormatException] here too.
  /// `null` means the document carries no diary section: the diary the user
  /// has stays as it is.
  ///
  /// The photo of every blending recipe counts too: both live in the same
  /// private folder and travel in the same archive.
  ///
  /// Only names that are safe photo names are returned, so a name that comes
  /// from a hostile document can never point outside the photo folder.
  Set<String>? readDiaryPhotoNames(String source) {
    final _BackupDocument document = _readDocument(source);
    final List<ArtworkEntry>? diary = document.artworkDiary;
    final List<BlendRecipe>? blends = recipes == null
        ? null
        : document.blendRecipes;
    if (diary == null && blends == null) return null;
    return <String>{
      if (diary != null)
        for (final ArtworkEntry entry in diary)
          for (final String name in entry.photos)
            if (isSafePhotoName(name)) name,
      if (blends != null)
        for (final BlendRecipe recipe in blends)
          if (recipe.photo != null && isSafePhotoName(recipe.photo!))
            recipe.photo!,
    };
  }

  /// The names of every photo the document refers to: the diary's, the
  /// blending recipes' and the markers' swatch photos, read and checked,
  /// without writing anything.
  ///
  /// `null` means the document carries none of those sections: the photos the
  /// user has stay as they are. Only safe names are returned, so a name that
  /// comes from a hostile document can never point outside the photo folder.
  Set<String>? readPhotoNames(String source) =>
      readArchiveFileNames(source).photos;

  /// The attachment names used by the ZIP restore, and what the document
  /// is. The document is checked with the marker ids of its editable pages
  /// ([pageMarkerIds]).
  ///
  /// `paintedPhotos`: the painted photo of every diary entry, by entry id;
  /// `null` when the document carries no diary.
  ({
    Set<String>? photos,
    Set<String> pages,
    Map<String, String?>? paintedPhotos,
    BackupSummary summary,
    CheckedBackup document,
  })
  readArchiveFileNames(
    String source, {
    Iterable<String> pageMarkerIds = const <String>[],
  }) {
    final _BackupDocument document = _readDocument(
      source,
      pageMarkerIds: pageMarkerIds,
    );
    final List<ArtworkEntry>? diary = document.artworkDiary;
    final List<BlendRecipe>? blends = recipes == null
        ? null
        : document.blendRecipes;
    final Map<String, String>? swatches = markerExtras == null
        ? null
        : document.swatchPhotos;
    final Set<String>? photos =
        diary == null && blends == null && swatches == null
        ? null
        : <String>{
            if (diary != null)
              for (final ArtworkEntry entry in diary)
                for (final String name in entry.photos)
                  if (isSafePhotoName(name)) name,
            if (blends != null)
              for (final BlendRecipe recipe in blends)
                if (recipe.photo != null && isSafePhotoName(recipe.photo!))
                  recipe.photo!,
            if (swatches != null) ...swatches.values,
          };
    return (
      photos: photos,
      pages: {
        for (final entry in diary ?? const <ArtworkEntry>[])
          if (entry.paintedPhoto case final String name
              when isSafePhotoName(name))
            name,
      },
      paintedPhotos: diary == null
          ? null
          : <String, String?>{
              for (final ArtworkEntry entry in diary)
                entry.id: entry.paintedPhoto,
            },
      summary: document.summary,
      document: CheckedBackup._(document),
    );
  }

  /// Reads every section of the document and checks it. Nothing is written
  /// here: a document that does not pass leaves the user data alone.
  _BackupDocument _readDocument(
    String source, {
    Iterable<String> pageMarkerIds = const <String>[],
  }) {
    if (source.length > maxDocumentLength) {
      throw BackupFormatException(
        'the document is too long (${source.length} characters, the limit is '
        '$maxDocumentLength)',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw BackupFormatException('not valid JSON: ${error.message}');
    }
    final payload = _asMap(decoded, null, 'the backup root');

    // A document without a version is a version 1 document: the meaning of
    // a missing version never moves with [currentVersion].
    final rawVersion = payload[versionField] ?? legacyVersion;
    if (rawVersion is! int) {
      throw const BackupFormatException(
        'version must be an integer',
        field: versionField,
      );
    }
    final int readable = readableVersion;
    if (rawVersion < 1 || rawVersion > readable) {
      throw BackupFormatException(
        'unsupported backup version $rawVersion '
        '(this build supports 1..$readable)',
        field: versionField,
      );
    }

    // Backups written before own colours existed have no such section: the
    // colours the user has stay as they are. Same for the wishlist, the
    // dried-out markers (added in 0.7), the artwork diary and the ideas
    // (added in 0.8).
    final settings = payload['appSettings'];
    final palettes = payload['savedPalettes'];
    final picks = payload['colorMatchHistory'];
    final own = payload['ownColors'];
    final wished = payload['wishlist'];
    final dry = payload['driedMarkers'];
    final runningOut = payload['runningOutMarkers'];
    final notes = payload['refillNotes'];
    final swatches = payload['swatchPhotos'];
    final diary = payload['artworkDiary'];
    final blends = payload['blendRecipes'];
    final ai = payload['aiSettings'];
    final favorites = payload['ideaFavorites'];
    final recent = payload['recentIdeas'];

    final Map<String, String>? rawSwatches = swatches == null
        ? null
        : _readTextMap('swatchPhotos', swatches);
    final _BackupDocument document = _BackupDocument(
      appSettings: settings == null
          ? null
          : _parse('appSettings', settings, AppSettingsState.fromJson),
      savedPalettes: palettes == null ? null : _readPalettes(palettes),
      history: picks == null
          ? null
          : _parseList('colorMatchHistory', picks, ColorMatchPick.fromJson),
      ownColors: own == null ? null : _readOwnColors(own),
      wishlist: wished == null ? null : _parseIds('wishlist', wished),
      driedMarkers: dry == null ? null : _parseIds('driedMarkers', dry),
      runningOutMarkers: runningOut == null
          ? null
          : _parseIds('runningOutMarkers', runningOut),
      refillNotes: notes == null ? null : _readTextMap('refillNotes', notes),
      swatchPhotos: rawSwatches == null
          ? null
          : normalizeSwatchPhotos(rawSwatches),
      artworkDiary: diary == null ? null : _readDiary(diary),
      blendRecipes: blends == null
          ? null
          : _parseList('blendRecipes', blends, BlendRecipe.fromJson),
      // Never let an imported file switch the AI on: it is an explicit opt-in.
      aiSettings: ai == null
          ? null
          : _parse(
              'aiSettings',
              ai,
              AiSettings.fromJson,
            ).copyWith(enabled: false),
      ideaFavorites: favorites == null
          ? null
          : _parseIdeaIds(
              'ideaFavorites',
              favorites,
              IdeaFavoritesRepository.maxFavorites,
            ),
      recentIdeas: recent == null
          ? null
          : _parseIdeaIds(
              'recentIdeas',
              recent,
              IdeaFavoritesRepository.maxRecent,
            ),
      summary: BackupSummary(version: rawVersion),
    );
    // While custom markers are not offered the section is an unknown key,
    // ignored as by the builds before them.
    if (!MarkerBrand.offersCustom) return document;
    return _checkCustom(
      document,
      payload: payload,
      version: rawVersion,
      rawSwatches: rawSwatches,
      pageMarkerIds: pageMarkerIds,
    );
  }

  /// The custom marker rules of spec §5.7.3, on a document whose sections
  /// are already read: the raw ids are checked before any normalisation, the
  /// section is read, and the live references to markers the section lacks
  /// are left out (and counted).
  _BackupDocument _checkCustom(
    _BackupDocument document, {
    required Map<String, dynamic> payload,
    required int version,
    required Map<String, String>? rawSwatches,
    required Iterable<String> pageMarkerIds,
  }) {
    final bool strict = version >= currentVersion;
    final _CustomReferences refs = _CustomReferences(strict: strict);

    final Object? settings = payload['appSettings'];
    if (settings is Map) {
      final Object? brand = settings['brand'];
      if (brand is String && _isCustomBrand(brand)) refs.found = true;
      for (final String field in const <String>[
        'extraMarkerIds',
        'favorites',
        'ownedMarkerCodes',
      ]) {
        final Object? ids = settings[field];
        if (ids is List) {
          for (final Object? id in ids) {
            if (id is String) refs.id(id, 'appSettings');
          }
        }
      }
    }
    for (final MapEntry<String, List<SavedPalette>> bucket
        in (document.savedPalettes ?? const <String, List<SavedPalette>>{})
            .entries) {
      if (_isCustomBrand(bucket.key)) refs.found = true;
      for (final SavedPalette palette in bucket.value) {
        refs.palette(bucket.key, palette);
      }
    }
    for (final ColorMatchPick pick
        in document.history ?? const <ColorMatchPick>[]) {
      refs.pick(pick);
    }
    for (final String id in document.ownColors?.keys ?? const <String>[]) {
      if (_isCustomRef(id)) {
        throw const BackupFormatException(
          'a custom marker has no own colour: it carries its colour itself',
          field: 'ownColors',
        );
      }
      refs.id(id, 'ownColors');
    }
    void ids(String field, Iterable<String>? values) {
      for (final String id in values ?? const <String>[]) {
        refs.id(id, field);
      }
    }

    ids('wishlist', document.wishlist);
    ids('driedMarkers', document.driedMarkers);
    ids('runningOutMarkers', document.runningOutMarkers);
    ids('refillNotes', document.refillNotes?.keys);
    ids('swatchPhotos', rawSwatches?.keys);
    // The diary and the recipes as the document has them: before entries
    // with the same id collapse and before a recipe's markers are cut.
    for (final String field in const <String>['artworkDiary', 'blendRecipes']) {
      final Object? list = payload[field];
      if (list is! List) continue;
      for (final Object? item in list) {
        final Object? markers = item is Map ? item['markers'] : null;
        if (markers is! List) continue;
        for (final Object? id in markers) {
          if (id is String) refs.id(id, field);
        }
      }
    }
    // Already without their one automatic `~` (PageTryDraft.markerIdsIn).
    ids('pages', pageMarkerIds);

    final Object? section = payload[customMarkersField];
    if (version < currentVersion) {
      // Absent, not `null`: a section that is there has to be one.
      if (!payload.containsKey(customMarkersField)) {
        // Made before custom markers existed: the device keeps its own
        // (spec §5.7.4). One that names a custom marker is not.
        if (refs.found) throw _inconsistent();
        return document.copyWith(
          legacy: true,
          summary: BackupSummary(version: version, legacy: true),
        );
      }
      final CustomCatalog catalog = _readCustomSection(section);
      // Version 1 with the section: a backup of this build without custom
      // data, which clears the device's. Anything custom in it is a
      // contradiction.
      if (!catalog.isEmpty || refs.found) throw _inconsistent();
      return document.copyWith(
        customMarkers: catalog,
        summary: BackupSummary(version: version),
      );
    }
    if (section is! Map) {
      throw const BackupFormatException(
        'a version 2 backup carries its custom markers',
        field: customMarkersField,
      );
    }
    final CustomCatalog catalog = _readCustomSection(section);
    return _dropUnknownCustom(document, catalog, version);
  }

  /// [document] without the live references to custom markers [catalog]
  /// does not hold (ownership: to markers without a colour either), counted
  /// in its summary. The history keeps them (spec §5.7.3).
  _BackupDocument _dropUnknownCustom(
    _BackupDocument document,
    CustomCatalog catalog,
    int version,
  ) {
    int dropped = 0;
    bool known(String id) {
      final String? scoped = scopedColorId(id);
      if (scoped == null || !scoped.startsWith('$customBrandId:')) return true;
      return catalog.markers.containsKey(
        scoped.substring(customBrandId.length + 1),
      );
    }

    bool coloured(String id) {
      final String? scoped = scopedColorId(id);
      if (scoped == null || !scoped.startsWith('$customBrandId:')) return true;
      return catalog
              .markers[scoped.substring(customBrandId.length + 1)]
              ?.hasColor ??
          false;
    }

    Set<String> keep(Iterable<String> ids, bool Function(String) test) {
      final Set<String> kept = <String>{};
      final Set<String> left = <String>{};
      for (final String id in ids) {
        if (test(id)) {
          kept.add(id);
        } else {
          left.add(scopedColorId(id) ?? id);
        }
      }
      dropped += left.length;
      return kept;
    }

    Map<String, String> keepKeys(Map<String, String> map) {
      final Set<String> keys = keep(map.keys, known);
      return <String, String>{
        for (final MapEntry<String, String> entry in map.entries)
          if (keys.contains(entry.key)) entry.key: entry.value,
      };
    }

    final AppSettingsState? settings = document.appSettings;
    final AppSettingsState? keptSettings = settings?.copyWith(
      settings: settings.settings.copyWith(
        extraMarkerIds: keep(settings.settings.extraMarkerIds, coloured),
      ),
      favorites: keep(settings.favorites, known),
    );
    List<String>? keepList(List<String>? ids) =>
        ids == null ? null : <String>[...keep(ids, known)];
    return document.copyWith(
      appSettings: keptSettings,
      wishlist: keepList(document.wishlist),
      driedMarkers: keepList(document.driedMarkers),
      runningOutMarkers: keepList(document.runningOutMarkers),
      refillNotes: document.refillNotes == null
          ? null
          : keepKeys(document.refillNotes!),
      swatchPhotos: document.swatchPhotos == null
          ? null
          : keepKeys(document.swatchPhotos!),
      customMarkers: catalog,
      summary: BackupSummary(
        version: version,
        customSets: catalog.sets.length,
        customMarkers: catalog.markers.length,
        droppedReferences: dropped,
      ),
    );
  }

  /// The custom markers section, checked (spec §5.7.3).
  CustomCatalog _readCustomSection(Object? section) {
    final Map<String, dynamic> map = _asMap(
      section,
      customMarkersField,
      'an object',
    );
    try {
      return CustomCatalog.fromJson(map);
    } on CustomCatalogException catch (error) {
      throw BackupFormatException(
        '${error.message} (${error.field})',
        field: customMarkersField,
      );
    } catch (error) {
      throw BackupFormatException(
        'could not read $customMarkersField: $error',
        field: customMarkersField,
      );
    }
  }

  static BackupInconsistentException _inconsistent() =>
      const BackupInconsistentException(
        'a version 1 backup cannot refer to custom markers',
        field: customMarkersField,
      );

  /// [document] merged with the custom data the device has (spec §5.7.4): a
  /// document made before custom markers keeps them.
  _BackupDocument _mergeLegacy(_BackupDocument document) {
    List<String> mine(Iterable<String> ids) => <String>[
      for (final String id in ids)
        if (_isCustomRef(id)) id,
    ];
    Map<String, String> mineOf(Map<String, String> map) => <String, String>{
      for (final MapEntry<String, String> entry in map.entries)
        if (_isCustomRef(entry.key)) entry.key: entry.value,
    };

    final AppSettingsState now = appSettings.state;
    final AppSettingsState? settings = document.appSettings;
    final Map<String, List<SavedPalette>>? palettes = document.savedPalettes;
    final List<SavedPalette> customPalettes = savedPalettes.palettesOf(
      MarkerBrand.custom,
    );
    final List<ColorMatchPick>? picks = document.history;
    final MarkerExtrasRepository? extras = markerExtras;
    return document.copyWith(
      appSettings: settings?.copyWith(
        settings: settings.settings.copyWith(
          extraMarkerIds: <String>{
            ...settings.settings.extraMarkerIds,
            ...mine(now.settings.extraMarkerIds),
          },
        ),
        favorites: <String>{...settings.favorites, ...mine(now.favorites)},
      ),
      savedPalettes: palettes == null || customPalettes.isEmpty
          ? palettes
          : <String, List<SavedPalette>>{
              ...palettes,
              customBrandId: customPalettes,
            },
      history: picks == null
          ? null
          : _mergeMatchHistory(picks, history.entries),
      wishlist: document.wishlist == null
          ? null
          : <String>[...document.wishlist!, ...mine(wishlist.ids)],
      driedMarkers: document.driedMarkers == null
          ? null
          : <String>[...document.driedMarkers!, ...mine(dried.ids)],
      runningOutMarkers: document.runningOutMarkers == null || extras == null
          ? document.runningOutMarkers
          : <String>[
              ...document.runningOutMarkers!,
              ...mine(extras.storedRunningOutIds),
            ],
      refillNotes: document.refillNotes == null || extras == null
          ? document.refillNotes
          : <String, String>{...document.refillNotes!, ...mineOf(extras.notes)},
      swatchPhotos: document.swatchPhotos == null || extras == null
          ? document.swatchPhotos
          : <String, String>{
              ...document.swatchPhotos!,
              ...mineOf(extras.photoNames),
            },
    );
  }

  /// Writes the sections the document carries.
  ///
  /// The custom markers first, then the settings, then the rest (spec
  /// §5.7.5). A document made before custom markers is merged with the
  /// device's custom data here, inside the restore, so nothing changes it in
  /// between; one that replaces the custom catalogue also takes the
  /// references to markers it lacks out of the stores it does not carry.
  ///
  /// Every store is put back as it was when a later one fails: the value
  /// before each write is kept until the last one is in. Photos are only
  /// cleaned up by the last step, the diary's.
  Future<BackupSummary> _writeDocument(
    _BackupDocument read,
    Set<String>? acceptedPages,
  ) async {
    final ({_BackupDocument document, int dropped}) reconciled =
        _reconcileOmitted(read.legacy ? _mergeLegacy(read) : read);
    final _BackupDocument document = reconciled.document;
    final List<Future<void> Function()> undo = <Future<void> Function()>[];
    Future<void> step(
      Future<void> Function() rollback,
      Future<void> Function() write,
    ) {
      undo.add(rollback);
      return write();
    }

    await beginRestoreWrites();
    try {
      await _writeSections(document, acceptedPages, step);
    } catch (_) {
      for (final Future<void> Function() rollback in undo.reversed) {
        try {
          await rollback();
        } catch (_) {
          restoreRollbackFailed();
        }
      }
      rethrow;
    }
    final Set<UserData> replaced = _replacedBy(read);
    (Zone.current[_restoreZone] as _RestoreAttempt?)?.restored = RestoredData(
      replaced,
      withFiles: acceptedPages != null,
      customSettled:
          replaced.contains(UserData.customMarkers) ||
          (customMarkers?.snapshot.isEmpty ?? true),
    );
    return read.summary.leaving(reconciled.dropped);
  }

  /// The sections [document] replaces as a whole.
  Set<UserData> _replacedBy(_BackupDocument document) => <UserData>{
    if (document.customMarkers != null && customMarkers != null)
      UserData.customMarkers,
    if (document.appSettings != null) UserData.settings,
    if (document.savedPalettes != null) UserData.palettes,
    if (document.history != null) UserData.matchHistory,
    if (document.ownColors != null) UserData.ownColors,
    if (document.wishlist != null) UserData.wishlist,
    if (document.driedMarkers != null) UserData.dried,
    if (markerExtras != null) ...<UserData>{
      if (document.runningOutMarkers != null && document.refillNotes != null)
        UserData.markerExtras,
      if (document.swatchPhotos != null) UserData.swatchPhotos,
    },
    if (document.blendRecipes != null && recipes != null) UserData.recipes,
    if (document.aiSettings != null) UserData.aiSettings,
    if (document.ideaFavorites != null && document.recentIdeas != null)
      UserData.ideas,
    if (document.artworkDiary != null) UserData.diary,
  };

  Future<void> _writeSections(
    _BackupDocument document,
    Set<String>? acceptedPages,
    Future<void> Function(
      Future<void> Function() rollback,
      Future<void> Function() write,
    )
    step,
  ) async {
    final CustomCatalog? custom = document.customMarkers;
    final CustomMarkerRepository? customRepository = customMarkers;
    if (custom != null && customRepository != null) {
      final CustomCatalog before = customRepository.snapshot;
      final CustomMarkerService? service = customService;
      if (service != null) {
        bool superseded = false;
        await step(() async {
          // Half rolled back, the markers may still be the ones of the backup.
          if (superseded && !restoreRollbackIncomplete) {
            await service.keepJournal();
          }
        }, () async => superseded = await service.supersedeJournal());
      }
      await step(
        () => customRepository.restore(before.toJson()),
        () => customRepository.restore(custom.toJson()),
      );
    }

    final AppSettingsState? settings = document.appSettings;
    if (settings != null) {
      final AppSettingsState before = appSettings.state;
      await step(
        () => appSettings.restore(before),
        () => appSettings.restore(settings),
      );
    }

    final Map<String, List<SavedPalette>>? palettes = document.savedPalettes;
    if (palettes != null) {
      final Map<String, List<SavedPalette>> before = savedPalettes
          .exportByBrand();
      await step(
        () => savedPalettes.restore(before),
        () => savedPalettes.restore(palettes),
      );
    }

    final List<ColorMatchPick>? picks = document.history;
    if (picks != null) {
      final List<ColorMatchPick> before = history.entries;
      await step(() => history.restore(before), () => history.restore(picks));
    }

    final Map<String, String>? own = document.ownColors;
    if (own != null) {
      final Map<String, String> before = ownColors.colors;
      await step(() => ownColors.restore(before), () => ownColors.restore(own));
    }

    final List<String>? wished = document.wishlist;
    if (wished != null) {
      final Set<String> before = wishlist.ids;
      await step(
        () => wishlist.restore(before),
        () => wishlist.restore(wished),
      );
    }

    final List<String>? dry = document.driedMarkers;
    if (dry != null) {
      final Set<String> before = dried.ids;
      await step(() => dried.restore(before), () => dried.restore(dry));
    }

    final MarkerExtrasRepository? extras = markerExtras;
    final Set<String> previousSharedPhotos = <String>{};
    if (extras != null &&
        (document.runningOutMarkers != null ||
            document.refillNotes != null ||
            document.swatchPhotos != null)) {
      // A marker is in one ink level at a time: the dried-out list (the one
      // the document carries, or else the one the user has) wins over
      // "running out".
      final Set<String> dryNow = <String>{
        ...?dry,
        if (dry == null) ...dried.ids,
      };
      if (document.swatchPhotos != null) {
        previousSharedPhotos.addAll(extras.photoNames.values);
      }
      final Set<String> runningBefore = extras.storedRunningOutIds;
      final Map<String, String> notesBefore = extras.notes;
      final Map<String, String> photosBefore = extras.photoNames;
      await step(
        () => extras.restore(
          runningOut: runningBefore,
          notes: notesBefore,
          photos: photosBefore,
          deleteRemovedPhotos: false,
        ),
        () => extras.restore(
          runningOut: document.runningOutMarkers == null
              ? null
              : <String>[
                  for (final String id in document.runningOutMarkers!)
                    if (!dryNow.contains(id)) id,
                ],
          notes: document.refillNotes,
          photos: document.swatchPhotos,
          deleteRemovedPhotos: false,
        ),
      );
    }

    final List<BlendRecipe>? blends = document.blendRecipes;
    final BlendRecipeRepository? recipeRepository = recipes;
    if (blends != null && recipeRepository != null) {
      final List<BlendRecipe> before = recipeRepository.recipes;
      previousSharedPhotos.addAll(
        before.map((recipe) => recipe.photo).nonNulls,
      );
      await step(
        () => recipeRepository.restore(before, deleteRemovedPhotos: false),
        () => recipeRepository.restore(blends, deleteRemovedPhotos: false),
      );
    }

    final AiSettings? ai = document.aiSettings;
    if (ai != null) {
      final AiSettings before = aiSettings.value;
      await step(
        () => aiSettings.replace(before),
        () => aiSettings.replace(ai),
      );
    }

    final List<String>? favorites = document.ideaFavorites;
    if (favorites != null) {
      final List<String> before = ideaFavorites.favorites.toList();
      await step(
        () => ideaFavorites.restoreFavorites(before),
        () => ideaFavorites.restoreFavorites(favorites),
      );
    }

    final List<String>? recent = document.recentIdeas;
    if (recent != null) {
      final List<String> before = List<String>.of(ideaFavorites.recent);
      await step(
        () => ideaFavorites.restoreRecent(before),
        () => ideaFavorites.restoreRecent(recent),
      );
    }

    // Publish the Diary last and clean up photos with the final owners in
    // view: once it is in, the restore is done.
    final List<ArtworkEntry>? diary = document.artworkDiary;
    if (diary != null ||
        (recipeRepository != null && blends != null) ||
        (extras != null && document.swatchPhotos != null)) {
      await artworkDiary.restore(
        acceptedPages == null || diary == null
            ? diary
            : [
                for (final entry in diary)
                  if (entry.paintedPhoto != null &&
                      !acceptedPages.contains(entry.paintedPhoto))
                    entry.withPhotosAndMarkers(
                      photos: entry.photos,
                      markerIds: entry.markerIds,
                      paintedPhoto: null,
                    )
                  else
                    entry,
              ],
        previousSharedPhotos: previousSharedPhotos,
      );
    }
  }

  /// For a document that replaces the custom catalogue (an explicit empty
  /// section, or version 2): the live stores the document does not carry,
  /// as the device has them, without the references to custom markers the
  /// new catalogue lacks (ownership: to markers without a colour too). Only
  /// the stores that lose something are filled in; with the count of what
  /// they lose.
  ({_BackupDocument document, int dropped}) _reconcileOmitted(
    _BackupDocument document,
  ) {
    final CustomCatalog? catalog = document.customMarkers;
    if (catalog == null || document.legacy) {
      return (document: document, dropped: 0);
    }
    int dropped = 0;
    bool known(String id) {
      if (!_isCustomRef(id)) return true;
      final String code = id.substring(id.indexOf(':') + 1);
      return catalog.markers.containsKey(code);
    }

    bool coloured(String id) {
      if (!_isCustomRef(id)) return true;
      final String code = id.substring(id.indexOf(':') + 1);
      return catalog.markers[code]?.hasColor ?? false;
    }

    /// [ids] without the ones [test] refuses, or `null` when none goes.
    Set<String>? without(Iterable<String> ids, bool Function(String) test) {
      final Set<String> all = ids.toSet();
      final Set<String> kept = all.where(test).toSet();
      if (kept.length == all.length) return null;
      dropped += all.length - kept.length;
      return kept;
    }

    Map<String, String>? withoutKeys(Map<String, String> map) {
      final Set<String>? keys = without(map.keys, known);
      if (keys == null) return null;
      return <String, String>{
        for (final MapEntry<String, String> entry in map.entries)
          if (keys.contains(entry.key)) entry.key: entry.value,
      };
    }

    AppSettingsState? settings;
    if (document.appSettings == null) {
      final AppSettingsState now = appSettings.state;
      final Set<String>? owned = without(now.settings.extraMarkerIds, coloured);
      final Set<String>? favorites = without(now.favorites, known);
      if (owned != null || favorites != null) {
        settings = now.copyWith(
          settings: owned == null
              ? null
              : now.settings.copyWith(extraMarkerIds: owned),
          favorites: favorites,
        );
      }
    }
    List<String>? list(List<String>? carried, Set<String> device) =>
        carried != null ? null : without(device, known)?.toList();
    final MarkerExtrasRepository? extras = markerExtras;
    return (
      document: document.copyWith(
        appSettings: settings,
        wishlist: list(document.wishlist, wishlist.ids),
        driedMarkers: list(document.driedMarkers, dried.ids),
        runningOutMarkers: extras == null
            ? null
            : list(document.runningOutMarkers, extras.storedRunningOutIds),
        refillNotes: extras == null || document.refillNotes != null
            ? null
            : withoutKeys(extras.notes),
        swatchPhotos: extras == null || document.swatchPhotos != null
            ? null
            : withoutKeys(extras.photoNames),
      ),
      dropped: dropped,
    );
  }

  /// [document] with the photo names of [renames] changed wherever it refers
  /// to them: diary photos and pages, recipe photos and swatch photos.
  static _BackupDocument _renamePhotos(
    _BackupDocument document,
    Map<String, String> renames,
  ) {
    if (renames.isEmpty) return document;
    String name(String photo) => renames[photo] ?? photo;
    return document.copyWith(
      artworkDiary: document.artworkDiary == null
          ? null
          : <ArtworkEntry>[
              for (final ArtworkEntry entry in document.artworkDiary!)
                entry.withPhotosAndMarkers(
                  photos: entry.photos.map(name).toList(),
                  markerIds: entry.markerIds,
                  paintedPhoto: entry.paintedPhoto == null
                      ? null
                      : name(entry.paintedPhoto!),
                ),
            ],
      blendRecipes: document.blendRecipes == null
          ? null
          : <BlendRecipe>[
              for (final BlendRecipe recipe in document.blendRecipes!)
                recipe.photo == null
                    ? recipe
                    : recipe.copyWith(photo: () => name(recipe.photo!)),
            ],
      swatchPhotos: document.swatchPhotos == null
          ? null
          : <String, String>{
              for (final MapEntry<String, String> entry
                  in document.swatchPhotos!.entries)
                entry.key: name(entry.value),
            },
    );
  }

  /// The repository keeps the last entry for each ID. Apply that rule before
  /// the ZIP restore decides which attachments belong to the imported diary.
  List<ArtworkEntry> _readDiary(Object? value) => <String, ArtworkEntry>{
    for (final entry in _parseList(
      'artworkDiary',
      value,
      ArtworkEntry.fromJson,
    ))
      entry.id: entry,
  }.values.toList();

  /// The saved palettes of the document, by brand id.
  Map<String, List<SavedPalette>> _readPalettes(Object? value) {
    final byBrand = _asMap(value, 'savedPalettes', 'an object by brand');
    final restored = <String, List<SavedPalette>>{};
    for (final entry in byBrand.entries) {
      restored[entry.key] = _parseList(
        'savedPalettes',
        entry.value,
        SavedPalette.fromJson,
      );
    }
    return restored;
  }

  /// A section that maps a marker id to a text.
  Map<String, String> _readTextMap(String field, Object? value) {
    final map = _asMap(value, field, 'an object');
    for (final text in map.values) {
      if (text is! String) {
        throw BackupFormatException('each entry must be a text', field: field);
      }
    }
    return map.cast<String, String>();
  }

  /// The own colours of the document: a string for every marker.
  Map<String, String> _readOwnColors(Object? value) {
    final map = _asMap(value, 'ownColors', 'an object of colours');
    for (final color in map.values) {
      if (color is! String) {
        throw const BackupFormatException(
          'each own colour must be a hex string',
          field: 'ownColors',
        );
      }
    }
    return map.cast<String, String>();
  }
}

/// What a backup document holds and what restoring it does, read and checked
/// before anything is written (spec §5.7.5): the confirmation shows it, and
/// the message after the restore reports [droppedReferences].
final class BackupSummary {
  const BackupSummary({
    required this.version,
    this.legacy = false,
    this.customSets = 0,
    this.customMarkers = 0,
    this.droppedReferences = 0,
  });

  /// The version of the document.
  final int version;

  /// Made before custom markers existed (version 1 without the section): the
  /// device keeps its custom markers and what refers to them (spec §5.7.4).
  /// Only while this build offers custom markers.
  final bool legacy;

  /// The custom sets in the backup.
  final int customSets;

  /// The custom markers in the backup.
  final int customMarkers;

  /// The references to custom markers the backup does not hold, left out of
  /// the ownership, favourites, wishlist, ink levels, notes and photos.
  final int droppedReferences;

  /// This summary with [more] references left out.
  BackupSummary leaving(int more) => more == 0
      ? this
      : BackupSummary(
          version: version,
          legacy: legacy,
          customSets: customSets,
          customMarkers: customMarkers,
          droppedReferences: droppedReferences + more,
        );
}

/// A backup document that passed every check, kept to restore it without
/// reading it again.
final class CheckedBackup {
  const CheckedBackup._(this._document);

  final _BackupDocument _document;
}

/// The sections of a backup document, read and checked before any of them is
/// written.
///
/// A `null` section is one the document does not carry: the data the user has
/// stays as it is.
final class _BackupDocument {
  const _BackupDocument({
    this.appSettings,
    this.savedPalettes,
    this.history,
    this.ownColors,
    this.wishlist,
    this.driedMarkers,
    this.runningOutMarkers,
    this.refillNotes,
    this.swatchPhotos,
    this.artworkDiary,
    this.blendRecipes,
    this.aiSettings,
    this.ideaFavorites,
    this.recentIdeas,
    this.customMarkers,
    this.legacy = false,
    required this.summary,
  });

  final AppSettingsState? appSettings;
  final Map<String, List<SavedPalette>>? savedPalettes;
  final List<ColorMatchPick>? history;
  final Map<String, String>? ownColors;
  final List<String>? wishlist;
  final List<String>? driedMarkers;
  final List<String>? runningOutMarkers;
  final Map<String, String>? refillNotes;
  final Map<String, String>? swatchPhotos;
  final List<ArtworkEntry>? artworkDiary;
  final List<BlendRecipe>? blendRecipes;
  final AiSettings? aiSettings;
  final List<String>? ideaFavorites;
  final List<String>? recentIdeas;

  /// The custom catalogue that replaces the device's, or `null` to leave it.
  final CustomCatalog? customMarkers;

  /// Merged with the device's custom data before it is written.
  final bool legacy;

  final BackupSummary summary;

  /// This document with other values for the sections the custom rules
  /// change. A `null` argument keeps the section as it is.
  _BackupDocument copyWith({
    AppSettingsState? appSettings,
    Map<String, List<SavedPalette>>? savedPalettes,
    List<ColorMatchPick>? history,
    List<String>? wishlist,
    List<String>? driedMarkers,
    List<String>? runningOutMarkers,
    Map<String, String>? refillNotes,
    Map<String, String>? swatchPhotos,
    List<ArtworkEntry>? artworkDiary,
    List<BlendRecipe>? blendRecipes,
    CustomCatalog? customMarkers,
    bool? legacy,
    BackupSummary? summary,
  }) => _BackupDocument(
    appSettings: appSettings ?? this.appSettings,
    savedPalettes: savedPalettes ?? this.savedPalettes,
    history: history ?? this.history,
    ownColors: ownColors,
    wishlist: wishlist ?? this.wishlist,
    driedMarkers: driedMarkers ?? this.driedMarkers,
    runningOutMarkers: runningOutMarkers ?? this.runningOutMarkers,
    refillNotes: refillNotes ?? this.refillNotes,
    swatchPhotos: swatchPhotos ?? this.swatchPhotos,
    artworkDiary: artworkDiary ?? this.artworkDiary,
    blendRecipes: blendRecipes ?? this.blendRecipes,
    aiSettings: aiSettings,
    ideaFavorites: ideaFavorites,
    recentIdeas: recentIdeas,
    customMarkers: customMarkers ?? this.customMarkers,
    legacy: legacy ?? this.legacy,
    summary: summary ?? this.summary,
  );
}

bool _sameCodes(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Whether [brandId] names custom markers, as the stores read it (trimmed),
/// or would if a stray automatic `~` were taken off.
bool _isCustomBrand(String brandId) =>
    brandId.trim().replaceFirst(RegExp(r'^~+'), '').trim() == customBrandId;

/// Whether the raw marker id [raw] (`brandId:CODE`, an automatic `~` taken
/// off) is a custom marker's, as the stores read it.
bool _isCustomRef(String raw) {
  final String id = raw.trim();
  final int separator = id.indexOf(':');
  return separator > 0 && _isCustomBrand(id.substring(0, separator));
}

/// Whether [palette] refers to a custom marker: stored under custom markers,
/// or holding a `custom:` id.
bool _paletteRefersToCustom(SavedPalette palette) =>
    _isCustomBrand(palette.brandId) ||
    _isCustomRef(palette.baseCode) ||
    palette.colorCodes.any(_isCustomRef);

/// The Match history of a restore made before custom markers (spec §5.7.4):
/// the device's custom picks (the newest, at most the cap) keep their place,
/// the newest imported picks fill the rest, newest first, ties by id.
List<ColorMatchPick> _mergeMatchHistory(
  List<ColorMatchPick> imported,
  List<ColorMatchPick> device,
) {
  int newestFirst(ColorMatchPick a, ColorMatchPick b) {
    final int byDate = b.createdAtEpochMs.compareTo(a.createdAtEpochMs);
    return byDate != 0 ? byDate : a.id.compareTo(b.id);
  }

  const int cap = ColorMatchHistoryRepository.maxEntries;
  final List<ColorMatchPick> mine = <ColorMatchPick>[
    for (final ColorMatchPick pick in device)
      if (pick.brandId == customBrandId) pick,
  ]..sort(newestFirst);
  final List<ColorMatchPick> kept = mine.take(cap).toList();
  final List<ColorMatchPick> theirs = <ColorMatchPick>[...imported]
    ..sort(newestFirst);
  return <ColorMatchPick>[...kept, ...theirs.take(cap - kept.length)]
    ..sort(newestFirst);
}

/// Finds the references to custom markers in the raw ids of a document and,
/// for a version 2 document ([strict]), refuses the malformed ones before
/// anything normalises them (spec §5.7.3).
final class _CustomReferences {
  _CustomReferences({required this.strict});

  final bool strict;

  /// Whether a custom marker is referred to anywhere.
  bool found = false;

  /// One marker id (`brandId:CODE`; a bare code is a bundled one, read as
  /// before), read literally: only editable pages carry an automatic `~`,
  /// and their ids come without it. A `~custom:` anywhere is a custom id
  /// that is malformed, never an Ohuhu one.
  void id(String raw, String field) {
    final int separator = raw.indexOf(':');
    if (separator < 0) return;
    final String brand = raw.substring(0, separator);
    final String code = raw.substring(separator + 1);
    if (_isCustomBrand(brand)) {
      found = true;
      if (strict && (brand != customBrandId || !isCanonicalCustomCode(code))) {
        throw BackupFormatException(
          'a custom marker id is malformed: "${_cut(raw)}"',
          field: field,
        );
      }
      return;
    }
    if (strict && !MarkerBrand.byId.containsKey(brand)) {
      throw BackupFormatException(
        'a marker id names an unknown brand: "${_cut(raw)}"',
        field: field,
      );
    }
  }

  /// A saved palette under [bucket]: in a version 2 document it is stored
  /// under its own brand, and its bare codes are that brand's.
  void palette(String bucket, SavedPalette palette) {
    const String field = 'savedPalettes';
    if (strict) {
      if (palette.brandId != bucket) {
        throw BackupFormatException(
          'a palette of "${_cut(palette.brandId)}" is under "${_cut(bucket)}"',
          field: field,
        );
      }
      if (!MarkerBrand.byId.containsKey(palette.brandId)) {
        throw BackupFormatException(
          'a palette names an unknown brand: "${_cut(palette.brandId)}"',
          field: field,
        );
      }
    }
    final bool custom = _isCustomBrand(palette.brandId);
    if (custom) found = true;
    for (final String code in <String>[
      palette.baseCode,
      ...palette.colorCodes,
    ]) {
      if (code.contains(':')) {
        id(code, field);
      } else if (custom && strict && !isCanonicalCustomCode(code)) {
        throw BackupFormatException(
          'a custom marker code is malformed: "${_cut(code)}"',
          field: field,
        );
      }
    }
  }

  /// A Match pick: a custom one names a well-formed code.
  void pick(ColorMatchPick pick) {
    if (!_isCustomBrand(pick.brandId)) return;
    found = true;
    if (strict &&
        (pick.brandId != customBrandId ||
            !isCanonicalCustomCode(pick.matchedCode))) {
      throw BackupFormatException(
        'a custom Match pick is malformed: "${_cut(pick.matchedCode)}"',
        field: 'colorMatchHistory',
      );
    }
  }

  static String _cut(String text) =>
      text.length <= 40 ? text : '${text.substring(0, 40)}…';
}

Map<String, dynamic> _asMap(Object? value, String? field, String label) {
  if (value is Map) return value.cast<String, dynamic>();
  throw BackupFormatException('expected $label', field: field);
}

List<Object?> _asList(Object? value, String field) {
  if (value is List) return value;
  throw BackupFormatException('expected an array', field: field);
}

List<String> _parseIds(String field, Object? value) {
  final list = _asList(value, field);
  for (final item in list) {
    if (item is! String) {
      throw BackupFormatException(
        'each entry must be a marker id',
        field: field,
      );
    }
  }
  return list.cast<String>();
}

/// The idea ids of a section: strings, never anything else.
///
/// The list is bounded by [max] and every id is bounded by
/// [BackupService.maxIdeaIdLength], so a hostile document cannot make the app
/// walk an unbounded amount of data. An id that does not look like an id is
/// dropped, the same way the repository drops an id the catalogue does not
/// know. Duplicates are removed here, keeping the first one: the recent list
/// is newest first, so the first one is the newest.
List<String> _parseIdeaIds(String field, Object? value, int max) {
  final list = _asList(value, field);
  if (list.length > max) {
    throw BackupFormatException('expected at most $max entries', field: field);
  }
  final Set<String> ids = <String>{};
  for (final item in list) {
    if (item is! String) {
      throw BackupFormatException(
        'each entry must be an idea id',
        field: field,
      );
    }
    final String id = item.trim();
    if (id.length > BackupService.maxIdeaIdLength) {
      throw BackupFormatException(
        'an idea id cannot be longer than '
        '${BackupService.maxIdeaIdLength} characters',
        field: field,
      );
    }
    if (!BackupService._ideaIdPattern.hasMatch(id)) continue;
    ids.add(id);
  }
  return ids.toList();
}

Map<String, dynamic> _entryMap(Object? value, String field) {
  if (value is Map) return value.cast<String, dynamic>();
  throw BackupFormatException('each entry must be an object', field: field);
}

T _parse<T>(
  String field,
  Object? value,
  T Function(Map<String, dynamic>) fromJson,
) {
  try {
    return fromJson(_asMap(value, field, 'an object'));
  } on BackupFormatException {
    rethrow;
  } catch (error) {
    throw BackupFormatException('could not read $field: $error', field: field);
  }
}

List<T> _parseList<T>(
  String field,
  Object? value,
  T Function(Map<String, dynamic>) fromJson,
) {
  final list = _asList(value, field);
  try {
    return [for (final item in list) fromJson(_entryMap(item, field))];
  } on BackupFormatException {
    rethrow;
  } catch (error) {
    throw BackupFormatException('could not read $field: $error', field: field);
  }
}

// The outer restore owns the mark and both document and attachment rollback.
final class _RestoreAttempt {
  _RestoreAttempt(this.state);

  final RestoreState? state;
  bool _began = false;
  bool _alreadyPending = false;
  bool rollbackComplete = true;

  /// What the restore replaced, once every section is in.
  RestoredData? restored;

  Future<void> begin() async {
    final storage = state;
    if (_began || storage == null) return;
    _alreadyPending = await storage.isPending();
    await storage.start();
    _began = true;
  }

  Future<T> run<T>(Future<T> Function() action) async {
    final T result;
    try {
      result = await action();
    } catch (_) {
      if (_began && rollbackComplete && !_alreadyPending) {
        try {
          await state!.clear();
        } catch (_) {
          // A mark that could not be cleared will be shown on restart.
        }
      }
      rethrow;
    }
    // The mark of an earlier restore stays while something of it can be left.
    if (_began &&
        (!_alreadyPending || (restored?.settlesInterruption ?? false))) {
      await state!.clear();
    }
    return result;
  }
}
