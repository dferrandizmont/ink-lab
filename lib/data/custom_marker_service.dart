import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../core/custom_import_preview.dart';
import '../core/custom_marker_codes.dart';
import '../core/model/custom_marker.dart';
import '../core/models.dart';
import 'app_settings_repository.dart';
import 'artwork_diary_repository.dart';
import 'artwork_photo_store.dart';
import 'blend_recipe_repository.dart';
import 'color_id_set_repository.dart';
import 'color_match_history_repository.dart';
import 'custom_marker_repository.dart';
import 'data_exceptions.dart';
import 'key_value_store.dart';
import 'marker_extras_repository.dart';
import 'page_try_draft.dart';
import 'saved_palette_repository.dart';
import 'user_data_recovery.dart';
import 'wishlist_ownership_sync.dart';

// Every change to custom markers that reaches more than the catalogue:
// ownership intent, the reference inventory, rename, delete and Undo, photos
// kept for Undo (docs/ideas/custom-markers.md §5.6).
//
// Each operation runs in one serialised queue. One that writes more than one
// store first builds its complete receipt (the value before and after of
// every entry it touches) from what is in memory, writes it as a journal,
// and only then writes the stores, counting the steps done. A failing step
// rolls back the steps done, in reverse, from the receipt. A journal left by
// an app that was killed is rolled back by [CustomMarkerService.recover]
// before the UI opens. Every step sets values (never toggles), so running
// it twice, or rolling back a step that never ran, changes nothing.

/// Why a custom marker operation was refused. Nothing was written.
enum CustomMarkerFailure {
  /// A set name that is empty, too long or on more than one line.
  invalidName,

  /// A code that breaks the rules of spec §6.1.
  invalidCode,

  /// The code exists already, or is too close to one
  /// ([CustomMarkerOperationException.clashWith]).
  codeTaken,

  /// The code is used somewhere of the inventory (palettes, diary,
  /// favourites…): it cannot be renamed.
  codeLocked,

  /// A limit of spec §5.2 (sets, markers per set, markers, memberships).
  limitReached,

  /// No set or marker with that id or code.
  notFound,

  /// The catalogue changed since the import preview was computed.
  catalogChanged,

  /// "Remove from this set" would leave a marker in no set: that is a
  /// deletion, which only [CustomMarkerService.deleteMarkers] does (after its
  /// confirmation).
  lastSet,
}

/// A custom marker operation that was refused before anything was written.
final class CustomMarkerOperationException implements Exception {
  const CustomMarkerOperationException(this.failure, {this.clashWith});

  final CustomMarkerFailure failure;

  /// For [CustomMarkerFailure.codeTaken]: the code it clashes with.
  final String? clashWith;

  @override
  String toString() =>
      'CustomMarkerOperationException(${failure.name}'
      '${clashWith == null ? '' : ', $clashWith'})';
}

/// Where the custom markers of a code list are used (spec §5.6): what the
/// delete dialog lists, what locks a code, and what the re-creation warning
/// checks. Containers are counted once even when they hold several of the
/// codes.
final class CustomUsage {
  const CustomUsage({
    this.palettes = 0,
    this.diaryEntries = 0,
    this.recipes = 0,
    this.matchPicks = 0,
    this.inDraft = false,
    this.favorites = 0,
    this.wishlist = 0,
    this.dried = 0,
    this.runningOut = 0,
    this.notes = 0,
    this.photos = 0,
    this.complete = true,
  });

  /// Whether every store could be read. When one could not (an editable page
  /// or the draft that exists but cannot be read), the counts may be short
  /// and the code counts as locked ([locksCode]): absence of references was
  /// not established.
  final bool complete;

  /// Saved palettes holding one of the codes (colours or base, also the base
  /// of older palettes kept only in `baseCode`).
  final int palettes;

  /// Diary entries holding one in their markers or in their editable page
  /// (assignments, automatic ids, baseline, undo and redo history).
  final int diaryEntries;

  /// Blending recipes holding one.
  final int recipes;

  /// Match history picks of one.
  final int matchPicks;

  /// Whether the Try on a page draft names one anywhere.
  final bool inDraft;

  /// Codes among the favourites, on the wishlist, dried out, running out,
  /// with a refill note, with a swatch photo.
  final int favorites, wishlist, dried, runningOut, notes, photos;

  /// Whether one is kept by history (palettes, diary, recipes, Match, the
  /// draft): those keep the id after a delete, and a code created again
  /// shows there again.
  bool get inHistory =>
      palettes > 0 ||
      diaryEntries > 0 ||
      recipes > 0 ||
      matchPicks > 0 ||
      inDraft;

  /// Whether a code is used anywhere that locks it (Q2): everything but
  /// ownership and set memberships, which a rename rewrites. Also when the
  /// inventory is not [complete]: the lock fails closed.
  bool get locksCode =>
      !complete ||
      inHistory ||
      favorites + wishlist + dried + runningOut + notes + photos > 0;
}

/// A colour to give one marker, found by its immutable uid (print
/// manifests keep uids, so a renamed marker still gets its colour).
final class CustomColorAssignment {
  const CustomColorAssignment(this.hex, this.source, {this.blender});

  final String hex;
  final CustomColorSource source;

  /// `null` keeps the blender flag while the colour stays white.
  final bool? blender;
}

/// A finished operation that can be undone while nothing it touched has
/// changed since ([CustomMarkerService.isUndoable]).
final class CustomUndo {
  CustomUndo._(this.op, this._receipt, this._fingerprint);

  /// `delete`, `setColors`, `import`, …
  final String op;
  final _Receipt _receipt;
  final _Fingerprint _fingerprint;
  bool _settled = false;

  /// Whether [CustomMarkerService.undo] or [CustomMarkerService.discard] was
  /// called.
  bool get settled => _settled;

  /// The photo names this operation detached (kept on disk for Undo).
  List<String> get detachedPhotos => _receipt.detachedPhotos;
}

/// The result of deleting markers or a set.
final class CustomDeleteResult {
  const CustomDeleteResult(this.undo, {required this.deletedCodes});

  final CustomUndo undo;

  /// The markers that left the catalogue (in no set any more).
  final List<String> deletedCodes;
}

/// The result of [CustomMarkerService.setColors].
final class CustomColorsResult {
  const CustomColorsResult(
    this.undo, {
    required this.saved,
    required this.skipped,
  });

  /// `null` when nothing was saved.
  final CustomUndo? undo;

  /// Colours written.
  final int saved;

  /// Assignments whose marker no longer exists (deleted or re-created).
  final int skipped;
}

/// The result of [CustomMarkerService.applyImport].
final class CustomImportApplied {
  const CustomImportApplied(this.undo, this.result);

  final CustomUndo undo;

  /// What the import did ([CustomImportResult.addedCodes] for "64 markers
  /// added", the target set).
  final CustomImportResult result;
}

/// The one place that changes custom markers together with the stores that
/// reference them. See the comment at the top of this file.
final class CustomMarkerService {
  CustomMarkerService({
    required this.repository,
    required this.settings,
    required this.wishlist,
    required this.dried,
    required this.extras,
    required this.savedPalettes,
    required this.artworkDiary,
    required this.blendRecipes,
    required this.matchHistory,
    required this.wishlistSync,
    required this._store,
    this._draftMarkerIds,
    CustomIdSource? ids,
    DateTime Function()? clock,
    bool journalPending = false,
  }) : _journalLeft = journalPending,
       _ids = ids ?? CustomIdSource(),
       _clock = clock ?? DateTime.now;

  /// The journal of the multi-store operation in progress:
  /// `{"op": …, "receipt": […]}`.
  static const String journalKey = 'custom_marker_journal';

  /// How many steps of the journal are done (an int next to it, so a step
  /// does not rewrite the receipt). It reaching the step count is the commit
  /// point: from then on the operation is never rolled back.
  static const String journalStepsKey = 'custom_marker_journal_steps';

  /// The journal a restore replaced the custom markers over. It is never
  /// rolled back: what it knows is older than the data. Kept as a copy of the
  /// journal, so a later one is not taken for it.
  static const String supersededJournalKey = 'custom_marker_journal.superseded';

  /// A journal that could not be read, or was superseded, kept aside.
  static const String damagedJournalKey = 'custom_marker_journal.damaged';

  /// [journalStepsKey] after a rollback finished: only the clearing is left.
  static const int _rolledBack = -1;

  final CustomMarkerRepository repository;
  final AppSettingsRepository settings;
  final WishlistRepository wishlist;
  final DriedMarkerRepository dried;
  final MarkerExtrasRepository extras;
  final SavedPaletteRepository savedPalettes;
  final ArtworkDiaryRepository artworkDiary;
  final BlendRecipeRepository blendRecipes;
  final ColorMatchHistoryRepository matchHistory;
  final WishlistOwnershipSync wishlistSync;
  final KeyValueStore _store;
  final Future<Set<String>> Function()? _draftMarkerIds;
  final CustomIdSource _ids;
  final DateTime Function() _clock;

  Future<void> _queue = Future<void>.value();

  /// A journal whose rollback failed: tried again before the next operation.
  bool _journalLeft;

  CustomCatalog get _catalog => repository.snapshot;
  int get _now => _clock().millisecondsSinceEpoch;

  /// Runs [action] alone in the queue of custom operations. Backup restore
  /// runs inside it, so a restore never interleaves with a custom operation.
  ///
  /// A restore passes [recoverJournal] false: it must stay possible whatever
  /// the journal is like, and must not change anything before it starts.
  Future<T> exclusive<T>(
    Future<T> Function() action, {
    bool recoverJournal = true,
  }) {
    final Future<T> result = _queue.then((_) async {
      if (recoverJournal && _journalLeft) {
        await _recoverJournal(rethrowFailure: true);
      }
      return action();
    });
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// A restore is about to replace the custom markers: from here on a journal
  /// left by an earlier operation is not rolled back, even if the app is
  /// killed half-way. [keepJournal] takes it back when the restore fails, and
  /// [dropJournal] ends it when the restore is committed. `false` when there
  /// is nothing to take back: no journal, or an earlier restore that never
  /// finished had already superseded it.
  Future<bool> supersedeJournal() async {
    final String? raw = await _store.getString(journalKey);
    if (raw == null || raw == await _store.getString(supersededJournalKey)) {
      return false;
    }
    await _store.setString(supersededJournalKey, raw);
    return true;
  }

  Future<void> keepJournal() => _store.remove(supersededJournalKey);

  /// Never throws: a superseded journal that stays is set aside later.
  Future<void> dropJournal() async {
    try {
      if (await _store.containsKey(journalKey)) await _clearJournal();
      _journalLeft = false;
    } catch (_) {
      _journalLeft = true;
    }
  }

  /// [exclusive] for an operation that writes custom markers: refused while
  /// this build does not offer them, because every store would read
  /// `custom:CODE` as an Ohuhu id then ([MarkerBrand.offersCustom]).
  Future<T> _custom<T>(Future<T> Function() action) {
    if (!MarkerBrand.offersCustom) {
      return Future<T>.error(
        StateError('Custom markers are not offered by this build'),
      );
    }
    return exclusive(action);
  }

  // -------------------------------------------------------------------------
  // Start-up.

  /// Rolls back a journal left by an app that was killed in the middle of an
  /// operation, then deletes the photos kept for an Undo that can no longer
  /// happen (unless something still references them). Call it once, after
  /// every repository has loaded and before the UI opens. Never throws: a
  /// rollback that fails, or a journal that cannot be read, keeps the
  /// journal and the photos and blocks every custom operation until a later
  /// recovery succeeds. Does nothing while this build does not offer custom
  /// markers (the stores would read their ids as Ohuhu ones).
  Future<void> recover() {
    if (!MarkerBrand.offersCustom) return Future<void>.value();
    final Future<void> result = _queue.then((_) async {
      try {
        await _recoverJournal(rethrowFailure: false);
      } catch (_) {
        // Kept for the next start.
      }
      if (_journalLeft) return;
      try {
        // A journal set aside unread may still need the photos it detached.
        if (await _store.containsKey(damagedJournalKey)) return;
      } catch (_) {
        return;
      }
      try {
        final Set<String> pending = extras.pendingPhotoDeletes;
        if (pending.isNotEmpty) await extras.deletePendingPhotos(pending);
      } catch (_) {
        // The files stay; the next start tries again.
      }
    });
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Resolves a journal left by an earlier run: rolled back while it is not
  /// complete, only cleared once its steps all landed (the counter reached
  /// the step count: the operation committed) or its rollback did
  /// ([_rolledBack]). Sets [_journalLeft] whenever that cannot be done, a
  /// failed read included, so nothing else runs over it.
  Future<void> _recoverJournal({required bool rethrowFailure}) async {
    try {
      final String? raw = await _store.getString(journalKey);
      if (raw == null) {
        _journalLeft = false;
        return;
      }
      final bool superseded =
          await _store.getString(supersededJournalKey) == raw;
      final _Receipt? receipt = superseded ? null : _readReceipt(raw);
      if (receipt == null) {
        // It cannot be rolled back. It is kept aside (with the photos it may
        // have detached: the start-up sweep leaves them while it is there)
        // so it does not block every operation for good.
        await _store.setString(damagedJournalKey, raw);
        await _clearJournal();
        _journalLeft = false;
        return;
      }
      final int done = await _store.getInt(journalStepsKey) ?? 0;
      if (done != _rolledBack && done < receipt.steps.length) {
        await _rollbackSuppressed(receipt, done);
        await _store.setInt(journalStepsKey, _rolledBack);
      }
      await _clearJournal();
      _journalLeft = false;
    } catch (_) {
      _journalLeft = true;
      if (rethrowFailure) rethrow;
    }
  }

  static _Receipt? _readReceipt(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      return _Receipt.fromJson(
        (decoded! as Map<String, dynamic>)['receipt'] as List<dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // The reference inventory.

  /// Where the markers [codes] are used (spec §5.6).
  Future<CustomUsage> usageOf(Iterable<String> codes) async {
    final Set<String> ids = <String>{
      for (final String code in codes) customColorId(code),
    };
    if (ids.isEmpty) return const CustomUsage();
    bool holds(Iterable<String> raw) =>
        raw.any((String id) => ids.contains(_customId(id)));

    int palettes = 0;
    for (final SavedPalette palette in savedPalettes.all) {
      if (holds(<String>[...palette.colorIds, palette.baseColorId])) {
        palettes++;
      }
    }
    final damaged = _store.userDataRecovery?.damaged;
    bool complete =
        damaged == null ||
        !damaged.any(
          const {
            UserData.settings,
            UserData.palettes,
            UserData.matchHistory,
            UserData.wishlist,
            UserData.dried,
            UserData.markerExtras,
            UserData.swatchPhotos,
            UserData.diary,
            UserData.recipes,
            UserData.customMarkers,
          }.contains,
        );
    int diary = 0;
    for (final ArtworkEntry entry in artworkDiary.entries) {
      if (holds(entry.markerIds)) {
        diary++;
        continue;
      }
      final bool? page = await _pageHolds(entry, holds);
      if (page == null) {
        complete = false;
      } else if (page) {
        diary++;
      }
    }
    final int recipes = blendRecipes.recipes
        .where((BlendRecipe r) => holds(r.markerIds))
        .length;
    final int picks = matchHistory.entries
        .where(
          (ColorMatchPick p) =>
              p.brandId == customBrandId &&
              ids.contains(customColorId(p.matchedCode.trim().toUpperCase())),
        )
        .length;
    bool inDraft = false;
    final Future<Set<String>> Function()? draft = _draftMarkerIds;
    if (draft != null) {
      try {
        inDraft = holds(await draft());
      } catch (_) {
        complete = false;
      }
    }
    int count(Iterable<String> raw) =>
        raw.where((String id) => ids.contains(_customId(id))).length;
    return CustomUsage(
      palettes: palettes,
      diaryEntries: diary,
      recipes: recipes,
      matchPicks: picks,
      inDraft: inDraft,
      favorites: count(settings.favorites),
      wishlist: count(wishlist.ids),
      dried: count(dried.ids),
      runningOut: count(extras.storedRunningOutIds),
      notes: count(extras.notes.keys),
      photos: count(extras.photoNames.keys),
      complete: complete,
    );
  }

  /// Whether the editable page of [entry] names one of the codes; `null`
  /// when a page exists but cannot be read or parsed. Only a missing page
  /// names none.
  Future<bool?> _pageHolds(
    ArtworkEntry entry,
    bool Function(Iterable<String>) holds,
  ) async {
    final String? name = entry.paintedPhoto;
    if (name == null) return false;
    try {
      final ArtworkPhotoStore pages = artworkDiary.editablePageStore;
      final Uint8List? bytes = pages is StrictPhotoReader
          ? await (pages as StrictPhotoReader).readOrThrow(name)
          : await pages.read(name);
      return bytes != null && holds(PageTryDraft.markerIdsIn(bytes));
    } catch (_) {
      return null;
    }
  }

  /// Whether [code] can be renamed: it is used nowhere that locks it (Q2).
  Future<bool> canRenameCode(String code) async =>
      !(await usageOf(<String>[code])).locksCode;

  // -------------------------------------------------------------------------
  // Sets.

  /// Creates an empty set called [name] (trimmed) and returns its id.
  Future<String> createSet(String name) => _custom(() async {
    final String clean = name.trim();
    if (!isValidCustomSetName(clean)) {
      throw const CustomMarkerOperationException(
        CustomMarkerFailure.invalidName,
      );
    }
    final CustomCatalog current = _catalog;
    final String id = _ids.setId(<String>{
      for (final CustomMarkerSet s in current.sets) s.id,
    });
    await _commit(
      'createSet',
      current,
      _next(
        current,
        sets: <CustomMarkerSet>[
          ...current.sets,
          CustomMarkerSet(
            id: id,
            name: clean,
            codes: const <String>[],
            createdAtEpochMs: _now,
          ),
        ],
      ),
    );
    return id;
  });

  /// Gives the set [setId] the name [name] (trimmed).
  Future<void> renameSet(String setId, String name) => _custom(() async {
    final String clean = name.trim();
    if (!isValidCustomSetName(clean)) {
      throw const CustomMarkerOperationException(
        CustomMarkerFailure.invalidName,
      );
    }
    final CustomCatalog current = _catalog;
    final CustomMarkerSet set = _set(current, setId);
    if (set.name == clean) return;
    await _commit(
      'renameSet',
      current,
      _next(
        current,
        sets: <CustomMarkerSet>[
          for (final CustomMarkerSet s in current.sets)
            s.id == setId ? s.copyWith(name: clean) : s,
        ],
      ),
    );
  });

  /// Deletes the set [setId]. Its markers that are in no other set are
  /// deleted with it (see [deleteMarkers]); the others stay.
  Future<CustomDeleteResult> deleteSet(String setId) => _custom(() async {
    final CustomCatalog current = _catalog;
    _set(current, setId);
    return _delete('deleteSet', current, <CustomMarkerSet>[
      for (final CustomMarkerSet s in current.sets)
        if (s.id != setId) s,
    ]);
  });

  /// Takes [codes] out of the set [setId] ("Remove from this set"). The
  /// markers stay in their other sets. Refused with
  /// [CustomMarkerFailure.lastSet] when a marker would be left in no set,
  /// checked inside the queue: only [deleteMarkers] deletes a marker.
  Future<CustomDeleteResult> removeFromSet(String setId, Set<String> codes) =>
      _custom(() async {
        final CustomCatalog current = _catalog;
        _set(current, setId);
        for (final String code in codes) {
          if (current.setsHolding(code).every((s) => s.id == setId) &&
              current.markers.containsKey(code)) {
            throw const CustomMarkerOperationException(
              CustomMarkerFailure.lastSet,
            );
          }
        }
        return _delete('removeFromSet', current, <CustomMarkerSet>[
          for (final CustomMarkerSet s in current.sets)
            s.id == setId
                ? s.copyWith(
                    codes: <String>[
                      for (final String c in s.codes)
                        if (!codes.contains(c)) c,
                    ],
                  )
                : s,
        ]);
      });

  // -------------------------------------------------------------------------
  // Markers.

  /// Adds a new marker to the set [setId] and returns it.
  ///
  /// [code] is made canonical (§6.1); one that exists or is too close to one
  /// is refused with its clash ("Use that marker": [addToSet]). [blender]
  /// defaults to the heuristic; a blender is white. [owned] ("I own these
  /// markers") is an ownership intent: ownership at once with a colour,
  /// when the marker gets one otherwise.
  Future<CustomMarker> addMarker(
    String setId, {
    required String code,
    String name = '',
    String? hex,
    CustomColorSource? source,
    bool? blender,
    bool owned = true,
  }) => _custom(() async {
    final CustomCatalog current = _catalog;
    final CustomMarkerSet set = _set(current, setId);
    final String canonical = _validCode(current, code);
    final String cleanName = name.trim();
    if (!isValidCustomMarkerName(cleanName)) {
      throw const CustomMarkerOperationException(
        CustomMarkerFailure.invalidName,
      );
    }
    String? stored = hex == null ? null : normalizeCustomHex(hex);
    if (hex != null && stored == null) {
      throw ArgumentError.value(hex, 'hex', 'Not a hex');
    }
    final bool isBlender =
        blender ??
        defaultCustomBlender(code: canonical, name: cleanName, hex: stored);
    if (isBlender) {
      if (stored != null && stored != 'ffffff') {
        throw ArgumentError.value(hex, 'hex', 'A blender is white');
      }
      stored = 'ffffff';
    }
    final CustomMarker marker = CustomMarker(
      uid: _ids.markerUid(<String>{
        for (final CustomMarker m in current.markers.values) m.uid,
      }),
      code: canonical,
      name: cleanName,
      hex: stored,
      source: stored == null ? null : (source ?? CustomColorSource.typed),
      blender: isBlender,
      ownPending: owned && stored == null,
      updatedAtEpochMs: _now,
    );
    await _commit(
      'addMarker',
      current,
      _next(
        current,
        sets: <CustomMarkerSet>[
          for (final CustomMarkerSet s in current.sets)
            s.id == set.id
                ? s.copyWith(codes: <String>[...s.codes, canonical])
                : s,
        ],
        markers: <String, CustomMarker>{...current.markers, canonical: marker},
      ),
      ownershipAdd: owned && stored != null
          ? <String>{marker.colorId}
          : const <String>{},
    );
    return marker;
  });

  /// Saves the editor's final marker and memberships as one receipt. A null
  /// [oldCode] creates a marker with the usual ownership intent. A null
  /// [refillNote] keeps the note; an empty note clears it.
  Future<CustomMarker> saveMarkerEdit({
    String? oldCode,
    required String code,
    required String name,
    required String? hex,
    required CustomColorSource? source,
    required bool blender,
    required Set<String> setIds,
    String? refillNote,
  }) {
    final selected = Set<String>.of(setIds);
    return _custom(() async {
      final current = _catalog;
      final before = oldCode == null ? null : _marker(current, oldCode);
      final canonical = oldCode == null
          ? _validCode(current, code)
          : await _renameDestination(current, oldCode, code);
      final cleanName = name.trim();
      if (!isValidCustomMarkerName(cleanName)) {
        throw const CustomMarkerOperationException(
          CustomMarkerFailure.invalidName,
        );
      }
      if (selected.isEmpty) {
        throw const CustomMarkerOperationException(CustomMarkerFailure.lastSet);
      }
      for (final id in selected) {
        _set(current, id);
      }

      final stored = blender
          ? 'ffffff'
          : (hex == null ? null : normalizeCustomHex(hex));
      if (hex != null && stored == null) {
        throw ArgumentError.value(hex, 'hex', 'Not a hex');
      }
      final wasOwned =
          before != null &&
          settings.settings.extraMarkerIds.contains(before.colorId);
      final wantOwned = before == null || before.ownPending || wasOwned;
      final willOwn = wantOwned && stored != null;
      var marker = CustomMarker(
        uid:
            before?.uid ??
            _ids.markerUid({for (final m in current.markers.values) m.uid}),
        code: canonical,
        name: cleanName,
        hex: stored,
        source: stored == null
            ? null
            : blender && before?.hex != 'ffffff'
            ? CustomColorSource.typed
            : source ?? CustomColorSource.typed,
        blender: blender,
        ownPending: wantOwned && stored == null,
        updatedAtEpochMs: before?.updatedAtEpochMs ?? _now,
      );
      if (before != null && marker != before) {
        marker = marker.copyWith(updatedAtEpochMs: _now);
      }

      final sets = <CustomMarkerSet>[];
      for (final set in current.sets) {
        final include = selected.contains(set.id);
        final had = set.codes.contains(oldCode);
        sets.add(
          had
              ? set.copyWith(
                  codes: [
                    for (final member in set.codes)
                      if (member != oldCode) member else if (include) canonical,
                  ],
                )
              : include
              ? set.copyWith(codes: [...set.codes, canonical])
              : set,
        );
      }
      final markers = {...current.markers};
      if (oldCode != null && oldCode != canonical) markers.remove(oldCode);
      markers[canonical] = marker;
      final next = _next(current, sets: sets, markers: markers);

      final oldNote = extras.noteOf(marker.colorId);
      final newNote = refillNote == null
          ? oldNote
          : cleanRefillNote(refillNote);
      await _commit(
        'saveMarkerEdit',
        current,
        next,
        ownershipAdd: willOwn ? {marker.colorId} : const {},
        ownershipRemove: wasOwned && (!willOwn || oldCode != canonical)
            ? {before.colorId}
            : const {},
        notes: {if (oldNote != newNote) marker.colorId: (oldNote, newNote)},
        ownershipFirst: true,
        journalSingleStep: true,
      );
      return marker;
    });
  }

  /// Adds the existing marker [code] to the set [setId] ("Use that marker").
  Future<void> addToSet(String setId, String code) => _custom(() async {
    final CustomCatalog current = _catalog;
    final CustomMarkerSet set = _set(current, setId);
    _marker(current, code);
    if (set.codes.contains(code)) return;
    await _commit(
      'addToSet',
      current,
      _next(
        current,
        sets: <CustomMarkerSet>[
          for (final CustomMarkerSet s in current.sets)
            s.id == setId ? s.copyWith(codes: <String>[...s.codes, code]) : s,
        ],
      ),
    );
  });

  /// Changes the name and the blender flag of [code]. Turning [blender] on
  /// makes the marker white (a pending ownership intent becomes ownership);
  /// turning it off keeps its colour.
  Future<CustomMarker> updateMarker(
    String code, {
    String? name,
    bool? blender,
  }) => _custom(() async {
    final CustomCatalog current = _catalog;
    CustomMarker next = _marker(current, code);
    if (name != null) {
      final String clean = name.trim();
      if (!isValidCustomMarkerName(clean)) {
        throw const CustomMarkerOperationException(
          CustomMarkerFailure.invalidName,
        );
      }
      next = next.copyWith(name: clean, updatedAtEpochMs: _now);
    }
    bool takesOwnership = false;
    if (blender != null && blender != next.blender) {
      final CustomColoring coloring = colorCustomMarker(
        next,
        blender ? 'ffffff' : next.hex!,
        blender && next.hex != 'ffffff'
            ? CustomColorSource.typed
            : (next.source ?? CustomColorSource.typed),
        blender: blender,
        atEpochMs: _now,
      );
      next = coloring.marker;
      takesOwnership = coloring.takesOwnership;
    }
    await _commit(
      'updateMarker',
      current,
      _next(
        current,
        markers: <String, CustomMarker>{...current.markers, code: next},
      ),
      ownershipAdd: takesOwnership ? <String>{next.colorId} : const <String>{},
    );
    return next;
  });

  /// Whether [code] counts as owned: ticked when coloured, an intent when not.
  /// Unticking a coloured marker is kept: colour changes, re-imports and
  /// sharing never tick it again.
  Future<void> setOwned(String code, bool owned) => _custom(() async {
    final CustomCatalog current = _catalog;
    final CustomMarker marker = _marker(current, code);
    if (marker.hasColor) {
      if (owned) {
        await settings.addExtraMarkerIds(<String>{marker.colorId});
      } else {
        await settings.removeExtraMarkerIds(<String>{marker.colorId});
      }
      return;
    }
    if (marker.ownPending == owned) return;
    await _commit(
      'setOwned',
      current,
      _next(
        current,
        markers: <String, CustomMarker>{
          ...current.markers,
          code: marker.copyWith(ownPending: owned, updatedAtEpochMs: _now),
        },
      ),
    );
  });

  /// Renames the marker [oldCode] to [newCode] (same uid), in every set and
  /// in the ownership. Refused while the code is used anywhere that locks it
  /// ([CustomMarkerFailure.codeLocked]); print manifests are not touched,
  /// they resolve boxes by uid.
  Future<CustomMarker> renameCode(String oldCode, String newCode) =>
      _custom(() async {
        final CustomCatalog current = _catalog;
        final CustomMarker marker = _marker(current, oldCode);
        final canonical = await _renameDestination(current, oldCode, newCode);
        if (canonical == oldCode) return marker;
        final CustomMarker renamed = marker.copyWith(
          code: canonical,
          updatedAtEpochMs: _now,
        );
        final bool owned = settings.settings.extraMarkerIds.contains(
          marker.colorId,
        );
        await _commit(
          'renameCode',
          current,
          _next(
            current,
            sets: <CustomMarkerSet>[
              for (final CustomMarkerSet s in current.sets)
                s.codes.contains(oldCode)
                    ? s.copyWith(
                        codes: <String>[
                          for (final String c in s.codes)
                            c == oldCode ? canonical : c,
                        ],
                      )
                    : s,
            ],
            markers: <String, CustomMarker>{
              for (final MapEntry<String, CustomMarker> e
                  in current.markers.entries)
                if (e.key != oldCode) e.key: e.value,
              canonical: renamed,
            },
          ),
          ownershipAdd: owned ? <String>{renamed.colorId} : const <String>{},
          ownershipRemove: owned ? <String>{marker.colorId} : const <String>{},
        );
        return renamed;
      });

  Future<String> _renameDestination(
    CustomCatalog catalog,
    String oldCode,
    String newCode,
  ) async {
    final canonical = canonicalCustomCode(newCode);
    if (canonical == null) {
      throw const CustomMarkerOperationException(
        CustomMarkerFailure.invalidCode,
      );
    }
    if (canonical == oldCode) return canonical;
    final others = CustomCodeIndex(
      catalog.markers.keys.where((c) => c != oldCode),
    );
    final clash = others.clash(canonical);
    if (clash != null) {
      throw CustomMarkerOperationException(
        CustomMarkerFailure.codeTaken,
        clashWith: clash,
      );
    }
    if ((await usageOf([oldCode])).locksCode) {
      throw const CustomMarkerOperationException(
        CustomMarkerFailure.codeLocked,
      );
    }
    return canonical;
  }

  /// Deletes the markers [codes] from every set and the catalogue.
  ///
  /// Live references go with them (ownership, favourites, wishlist, dried
  /// out, running out, notes); the swatch photo is detached, its file kept
  /// until the Undo is [discard]ed. History (palettes, diary, recipes, Match
  /// history, the page draft) keeps the id: the marker shows there again if
  /// the same code is created later.
  Future<CustomDeleteResult> deleteMarkers(Set<String> codes) =>
      _custom(() async {
        final CustomCatalog current = _catalog;
        for (final String code in codes) {
          _marker(current, code);
        }
        return _delete('deleteMarkers', current, <CustomMarkerSet>[
          for (final CustomMarkerSet s in current.sets)
            s.copyWith(
              codes: <String>[
                for (final String c in s.codes)
                  if (!codes.contains(c)) c,
              ],
            ),
        ]);
      });

  // -------------------------------------------------------------------------
  // Colours.

  /// Gives each marker of [byUid] its colour, in one journaled operation
  /// (methods A, B and C). A marker that no longer exists is skipped and
  /// counted. A pending ownership intent becomes ownership; an untick is
  /// kept. The Undo restores the previous colours (or none) and the
  /// ownership saving materialised.
  Future<CustomColorsResult> setColors(
    Map<String, CustomColorAssignment> byUid,
  ) => _custom(() => _setColors(byUid));

  /// [setColors] inside the queue.
  Future<CustomColorsResult> _setColors(
    Map<String, CustomColorAssignment> byUid,
  ) async {
    final CustomCatalog current = _catalog;
    final Map<String, CustomMarker> byUidNow = <String, CustomMarker>{
      for (final CustomMarker m in current.markers.values) m.uid: m,
    };
    final Map<String, CustomMarker> markers = <String, CustomMarker>{
      ...current.markers,
    };
    final Set<String> owned = <String>{};
    int saved = 0;
    int skipped = 0;
    for (final MapEntry<String, CustomColorAssignment> e in byUid.entries) {
      final CustomMarker? marker = byUidNow[e.key];
      if (marker == null) {
        skipped++;
        continue;
      }
      final CustomColoring coloring = colorCustomMarker(
        marker,
        e.value.hex,
        e.value.source,
        blender: e.value.blender,
        atEpochMs: _now,
      );
      markers[marker.code] = coloring.marker;
      if (coloring.takesOwnership) owned.add(marker.colorId);
      saved++;
    }
    if (saved == 0) {
      return CustomColorsResult(null, saved: 0, skipped: skipped);
    }
    final CustomUndo undo = await _commit(
      'setColors',
      current,
      _next(current, markers: markers),
      ownershipAdd: owned,
    );
    return CustomColorsResult(undo, saved: saved, skipped: skipped);
  }

  /// [setColors] for one marker by code (the marker editor, method C). The
  /// code is resolved inside the queue, after the operations asked for
  /// before it.
  Future<CustomUndo?> setColor(
    String code,
    String hex,
    CustomColorSource source, {
    bool? blender,
  }) => _custom(() async {
    final CustomMarker marker = _marker(_catalog, code);
    final CustomColorsResult result = await _setColors(
      <String, CustomColorAssignment>{
        marker.uid: CustomColorAssignment(hex, source, blender: blender),
      },
    );
    return result.undo;
  });

  /// Takes the colour of [code] away. If it was owned, ownership goes back
  /// to being an intent (a marker without colour is never owned).
  Future<CustomUndo> clearColor(String code) => _custom(() async {
    final CustomCatalog current = _catalog;
    final CustomMarker marker = _marker(current, code);
    final bool owned = settings.settings.extraMarkerIds.contains(
      marker.colorId,
    );
    final CustomUncoloring uncoloring = uncolorCustomMarker(
      marker,
      owned: owned,
      atEpochMs: _now,
    );
    return _commit(
      'clearColor',
      current,
      _next(
        current,
        markers: <String, CustomMarker>{
          ...current.markers,
          code: uncoloring.marker,
        },
      ),
      ownershipRemove: uncoloring.releasesOwnership
          ? <String>{marker.colorId}
          : const <String>{},
      ownershipFirst: true,
    );
  });

  // -------------------------------------------------------------------------
  // Import.

  /// Writes [preview] (computed on the current catalogue) as one journaled
  /// operation: new set or new markers, colours and names, and the ownership
  /// of the new coloured markers. A catalogue that changed since the preview
  /// is refused ([CustomMarkerFailure.catalogChanged]): compute it again.
  Future<CustomImportApplied> applyImport(
    CustomImportPreview preview, {
    required bool useSharedColors,
    CustomColorSource source = CustomColorSource.imported,
  }) => _custom(() async {
    final CustomCatalog current = _catalog;
    if (preview.catalogRevision != current.revision) {
      throw const CustomMarkerOperationException(
        CustomMarkerFailure.catalogChanged,
      );
    }
    final CustomImportResult result;
    try {
      result = applyCustomImport(
        current,
        preview,
        useSharedColors: useSharedColors,
        nowEpochMs: _now,
        ids: _ids,
        source: source,
      );
    } on CustomCatalogException {
      throw const CustomMarkerOperationException(
        CustomMarkerFailure.limitReached,
      );
    }
    final CustomUndo undo = await _commit(
      'import',
      current,
      result.catalog,
      ownershipAdd: <String>{
        for (final String code in result.ownershipToAdd) customColorId(code),
      },
    );
    return CustomImportApplied(undo, result);
  });

  // -------------------------------------------------------------------------
  // Undo.

  /// Whether [undo] can still be undone: not settled, and neither the
  /// catalogue nor any store it touched changed since (ownership changed
  /// elsewhere included).
  bool isUndoable(CustomUndo undo) =>
      !undo._settled && undo._fingerprint.matches(this);

  /// Fires once when [undo] stops being undoable (a later change to the
  /// catalogue or to a store it touched), so a snackbar can close early.
  Stream<void> watchExpiry(CustomUndo undo) =>
      Stream<void>.multi((MultiStreamController<void> controller) {
        final List<StreamSubscription<Object?>> subscriptions =
            <StreamSubscription<Object?>>[];
        bool done = false;
        Future<void> close() async {
          for (final StreamSubscription<Object?> s in subscriptions) {
            await s.cancel();
          }
        }

        void check(Object? _) {
          if (done || isUndoable(undo)) return;
          done = true;
          controller.add(null);
          unawaited(close());
          unawaited(controller.close());
        }

        for (final Stream<Object?> stream in <Stream<Object?>>[
          repository.changes,
          settings.changes,
          wishlist.changes,
          dried.changes,
          extras.changes,
        ]) {
          subscriptions.add(stream.listen(check));
        }
        controller.onCancel = close;
      });

  /// Undoes [undo] in one journaled operation: catalogue first, then the
  /// references, then the photos. Runs inside
  /// [WishlistOwnershipSync.runSuppressed], so restored ownership never takes
  /// restored wishes off. Answers `false`, writing nothing, when it is no
  /// longer undoable ([isUndoable]).
  Future<bool> undo(CustomUndo undo) => exclusive(() async {
    if (!isUndoable(undo)) return false;
    final bool undone = await wishlistSync.runSuppressed(() async {
      // Checked again once the pass that was in flight has finished: it may
      // have changed a store the operation touched.
      if (!isUndoable(undo)) return false;
      await _run('undo', undo._receipt.inverse());
      return true;
    });
    if (undone) undo._settled = true;
    return undone;
  });

  /// Lets [undo] go (its snackbar closed without Undo): the photos it kept
  /// are deleted unless something references them. Does nothing after
  /// [undo] or a second call.
  Future<void> discard(CustomUndo undo) => exclusive(() async {
    if (undo._settled) return;
    undo._settled = true;
    final List<String> photos = undo._receipt.detachedPhotos;
    if (photos.isNotEmpty) await extras.deletePendingPhotos(photos);
  });

  // -------------------------------------------------------------------------
  // Internals.

  Future<CustomDeleteResult> _delete(
    String op,
    CustomCatalog current,
    List<CustomMarkerSet> sets,
  ) async {
    final Set<String> held = <String>{
      for (final CustomMarkerSet s in sets) ...s.codes,
    };
    final List<String> gone = <String>[
      for (final String code in current.markers.keys)
        if (!held.contains(code)) code,
    ];
    final Set<String> goneIds = <String>{
      for (final String code in gone) customColorId(code),
    };
    final Map<String, CustomMarker> markers = <String, CustomMarker>{
      for (final MapEntry<String, CustomMarker> e in current.markers.entries)
        if (held.contains(e.key)) e.key: e.value,
    };
    final CustomCatalog next = _next(current, sets: sets, markers: markers);

    Set<String> among(Iterable<String> ids) => <String>{
      for (final String id in ids)
        if (goneIds.contains(id)) id,
    };
    final List<_Step> steps = <_Step>[
      _PhotoStep(<String, (String?, String?)>{
        for (final MapEntry<String, String> e in extras.photoNames.entries)
          if (goneIds.contains(e.key)) e.key: (e.value, null),
      }),
      _IdSetStep(
        _IdStore.ownership,
        remove: among(settings.settings.extraMarkerIds),
      ),
      _IdSetStep(_IdStore.favorites, remove: among(settings.favorites)),
      _IdSetStep(_IdStore.wishlist, remove: among(wishlist.ids)),
      _IdSetStep(_IdStore.dried, remove: among(dried.ids)),
      _IdSetStep(
        _IdStore.runningOut,
        remove: among(extras.storedRunningOutIds),
      ),
      _NoteStep(<String, (String?, String?)>{
        for (final MapEntry<String, String> e in extras.notes.entries)
          if (goneIds.contains(e.key)) e.key: (e.value, null),
      }),
      _CatalogStep.between(current, next),
    ];
    final CustomUndo undo = await _runAndKeep(op, _Receipt(steps));
    return CustomDeleteResult(
      undo,
      deletedCodes: List<String>.unmodifiable(gone),
    );
  }

  /// Writes [next] (and the ownership changes) as one operation and returns
  /// its Undo.
  Future<CustomUndo> _commit(
    String op,
    CustomCatalog current,
    CustomCatalog next, {
    Set<String> ownershipAdd = const <String>{},
    Set<String> ownershipRemove = const <String>{},
    Map<String, (String?, String?)> notes = const {},
    bool ownershipFirst = false,
    bool journalSingleStep = false,
  }) {
    final Set<String> extraIds = settings.settings.extraMarkerIds;
    // Only what really changes: rolling back never takes away an id that
    // was there before, nor adds one that was not.
    final Set<String> adding = ownershipAdd.difference(extraIds);
    final _Step ownership = _IdSetStep(
      _IdStore.ownership,
      add: adding,
      remove: ownershipRemove.intersection(extraIds),
    );
    // A wished marker that becomes owned leaves the wishlist (the rule of
    // WishlistOwnershipSync). Done here, in the receipt, with the sync
    // paused, so Undo and a rollback give the wish back.
    final _Step wishes = _IdSetStep(
      _IdStore.wishlist,
      remove: adding.intersection(wishlist.ids),
    );
    final _Step catalog = _CatalogStep.between(current, next);
    final _Step noteChanges = _NoteStep(notes);
    return _runAndKeep(
      op,
      _Receipt(
        ownershipFirst
            ? <_Step>[ownership, wishes, noteChanges, catalog]
            : <_Step>[catalog, ownership, wishes, noteChanges],
        journalSingleStep: journalSingleStep,
      ),
    );
  }

  Future<CustomUndo> _runAndKeep(String op, _Receipt receipt) async {
    final _Receipt done = await _run(op, receipt);
    return CustomUndo._(op, done, _Fingerprint.of(this, done));
  }

  /// Runs the steps of [receipt] in order and answers what they really did
  /// (a store written by someone else in between may have had an id
  /// already). With the wishlist sync paused when it touches ownership or
  /// the wishlist.
  Future<_Receipt> _run(String op, _Receipt receipt) => receipt.touchesWishes
      ? wishlistSync.runSuppressed(() => _runSteps(op, receipt))
      : _runSteps(op, receipt);

  /// For a journaled receipt, the journal is written first and each step
  /// counted. The counter reaching the step count is the commit point. A
  /// failing step rolls back the steps done (and itself) in reverse and
  /// rethrows. A journal that cannot be cleared (after a commit or a
  /// rollback) blocks the next operation until it is.
  Future<_Receipt> _runSteps(String op, _Receipt receipt) async {
    final List<_Step> planned = receipt.steps;
    if (planned.isEmpty) return receipt;
    final bool journaled = planned.length > 1 || receipt.journalSingleStep;
    if (journaled) {
      await _store.setInt(journalStepsKey, 0);
      await _writeJournal(op, planned);
    }
    final List<_Step> effective = <_Step>[];
    try {
      for (int i = 0; i < planned.length; i++) {
        final _Step did = await planned[i].apply(this, forward: true);
        effective.add(did);
        if (!journaled) continue;
        if (!identical(did, planned[i])) {
          await _writeJournal(op, <_Step>[
            ...effective,
            ...planned.skip(i + 1),
          ]);
        }
        await _store.setInt(journalStepsKey, effective.length);
      }
    } catch (_) {
      if (journaled) {
        try {
          await _rollback(
            _Receipt.raw(<_Step>[
              ...effective,
              ...planned.skip(effective.length),
            ]),
            effective.length,
          );
          await _store.setInt(journalStepsKey, _rolledBack);
          await _clearJournal();
        } catch (_) {
          _journalLeft = true;
        }
      } else {
        try {
          await planned.single.apply(this, forward: false);
        } catch (_) {
          // One store, one write: nothing more to undo.
        }
      }
      rethrow;
    }
    if (journaled) {
      try {
        await _clearJournal();
      } catch (_) {
        // Committed: the next recovery only clears it.
        _journalLeft = true;
      }
    }
    return _Receipt(effective);
  }

  Future<void> _writeJournal(String op, List<_Step> steps) => _store.setString(
    journalKey,
    jsonEncode(<String, Object?>{
      'op': op,
      'receipt': <Object?>[for (final _Step s in steps) s.toJson()],
    }),
  );

  /// [_rollback] with the wishlist sync paused: a rollback gives ownership
  /// back, and that must never take the wishes it also gives back off.
  Future<void> _rollbackSuppressed(_Receipt receipt, int done) =>
      wishlistSync.runSuppressed(() => _rollback(receipt, done));

  /// Rolls back the steps [done] counted and the one after it (it may have
  /// been half written), last first.
  Future<void> _rollback(_Receipt receipt, int done) async {
    final int last = done < receipt.steps.length
        ? done
        : receipt.steps.length - 1;
    for (int i = last; i >= 0; i--) {
      await receipt.steps[i].apply(this, forward: false);
    }
  }

  Future<void> _clearJournal() async {
    await _store.remove(journalKey);
    await _store.remove(journalStepsKey);
    await _store.remove(supersededJournalKey);
  }

  CustomCatalog _next(
    CustomCatalog current, {
    List<CustomMarkerSet>? sets,
    Map<String, CustomMarker>? markers,
  }) {
    try {
      return current.copyWith(sets: sets, markers: markers);
    } on CustomCatalogException {
      throw const CustomMarkerOperationException(
        CustomMarkerFailure.limitReached,
      );
    }
  }

  CustomMarkerSet _set(CustomCatalog catalog, String id) =>
      catalog.setById(id) ??
      (throw const CustomMarkerOperationException(
        CustomMarkerFailure.notFound,
      ));

  CustomMarker _marker(CustomCatalog catalog, String code) =>
      catalog.markers[code] ??
      (throw const CustomMarkerOperationException(
        CustomMarkerFailure.notFound,
      ));

  String _validCode(CustomCatalog catalog, String code) {
    final String? canonical = canonicalCustomCode(code);
    if (canonical == null) {
      throw const CustomMarkerOperationException(
        CustomMarkerFailure.invalidCode,
      );
    }
    final CustomMarker? clash = catalog.clash(canonical);
    if (clash != null) {
      throw CustomMarkerOperationException(
        CustomMarkerFailure.codeTaken,
        clashWith: clash.code,
      );
    }
    return canonical;
  }

  /// [raw] as a custom colour id (`custom:CODE`, automatic `~` taken off,
  /// code upper case), or `null` for another brand.
  static String? _customId(String raw) {
    final String id = PageTryDraft.markerId(raw.trim());
    const String prefix = '$customBrandId:';
    if (!id.startsWith(prefix)) return null;
    return customColorId(id.substring(prefix.length).trim().toUpperCase());
  }
}

// ---------------------------------------------------------------------------
// Receipts: what an operation changes, store by store, with the value before
// and after, so it can be applied, rolled back and undone.

final class _Receipt {
  _Receipt(List<_Step> steps, {this.journalSingleStep = false})
    : steps = List<_Step>.unmodifiable(steps.where((_Step s) => !s.isEmpty));

  /// The steps as given, empty ones included (a rollback counts them).
  _Receipt.raw(List<_Step> steps)
    : steps = List<_Step>.unmodifiable(steps),
      journalSingleStep = false;

  factory _Receipt.fromJson(List<dynamic> json) => _Receipt(<_Step>[
    for (final Object? step in json)
      _Step.fromJson(step as Map<String, dynamic>),
  ]);

  final List<_Step> steps;
  final bool journalSingleStep;

  /// The same changes the other way, last first.
  _Receipt inverse() => _Receipt(<_Step>[
    for (final _Step step in steps.reversed) step.inverse(),
  ]);

  /// Whether it changes ownership or the wishlist: it runs with the
  /// wishlist sync paused.
  bool get touchesWishes => steps.any(
    (_Step s) =>
        s is _IdSetStep &&
        (s.store == _IdStore.ownership || s.store == _IdStore.wishlist),
  );

  /// Whether undoing it takes a marker or its colour away. Live references
  /// added to such a marker since (ownership, favourites, wishlist, notes…)
  /// would be left behind, so any change to them expires the Undo.
  bool get inverseDropsMarkers => steps.any(
    (_Step s) =>
        s is _CatalogStep &&
        s.markers.values.any(
          ((CustomMarker?, CustomMarker?) m) =>
              m.$2 != null &&
              (m.$1 == null || (m.$1!.hex == null && m.$2!.hex != null)),
        ),
  );

  /// Photo names this receipt detaches.
  List<String> get detachedPhotos => <String>[
    for (final _Step step in steps)
      if (step is _PhotoStep)
        for (final (String?, String?) change in step.changes.values)
          if (change.$1 != null && change.$2 == null) change.$1!,
  ];

  List<Object?> toJson() => <Object?>[
    for (final _Step step in steps) step.toJson(),
  ];
}

sealed class _Step {
  const _Step();

  factory _Step.fromJson(Map<String, dynamic> json) => switch (json['store']) {
    'catalog' => _CatalogStep.fromJson(json),
    'photos' => _PhotoStep.fromJson(json),
    'notes' => _NoteStep.fromJson(json),
    final String store => _IdSetStep.fromJson(
      _IdStore.values.byName(store),
      json,
    ),
    _ => throw const FormatException('Unknown journal step'),
  };

  bool get isEmpty;

  /// Writes the values after ([forward]) or before, and answers the step as
  /// it really happened going [forward] (`this` when it is the same); the
  /// answer is meaningless going back.
  Future<_Step> apply(CustomMarkerService service, {required bool forward});

  _Step inverse();

  Map<String, Object?> toJson();
}

/// The catalogue: the sets before and after (`null` when unchanged) and the
/// markers that change, by code (`null` = absent).
final class _CatalogStep extends _Step {
  const _CatalogStep(this.sets, this.markers);

  factory _CatalogStep.between(CustomCatalog before, CustomCatalog after) {
    final Map<String, (CustomMarker?, CustomMarker?)> markers =
        <String, (CustomMarker?, CustomMarker?)>{};
    for (final String code in <String>{
      ...before.markers.keys,
      ...after.markers.keys,
    }) {
      final CustomMarker? was = before.markers[code];
      final CustomMarker? now = after.markers[code];
      if (was != now) markers[code] = (was, now);
    }
    final bool setsChanged = !_sameSets(before.sets, after.sets);
    return _CatalogStep(
      setsChanged ? (before.sets, after.sets) : null,
      markers,
    );
  }

  factory _CatalogStep.fromJson(Map<String, dynamic> json) {
    List<CustomMarkerSet> sets(Object? raw) => <CustomMarkerSet>[
      for (final Object? s in raw! as List<dynamic>)
        CustomMarkerSet.fromJson(s! as Map<String, dynamic>),
    ];
    CustomMarker? marker(Object? raw) =>
        raw == null ? null : CustomMarker.fromJson(raw as Map<String, dynamic>);
    final Object? rawSets = json['sets'];
    return _CatalogStep(
      rawSets == null
          ? null
          : (sets((rawSets as List<dynamic>)[0]), sets(rawSets[1])),
      <String, (CustomMarker?, CustomMarker?)>{
        for (final MapEntry<String, dynamic> e
            in (json['markers'] as Map<String, dynamic>).entries)
          e.key: (
            marker((e.value as List<dynamic>)[0]),
            marker((e.value as List<dynamic>)[1]),
          ),
      },
    );
  }

  final (List<CustomMarkerSet>, List<CustomMarkerSet>)? sets;
  final Map<String, (CustomMarker?, CustomMarker?)> markers;

  @override
  bool get isEmpty => sets == null && markers.isEmpty;

  @override
  Future<_Step> apply(
    CustomMarkerService service, {
    required bool forward,
  }) async {
    final CustomCatalog current = service.repository.snapshot;
    final Map<String, CustomMarker> next = <String, CustomMarker>{
      ...current.markers,
    };
    for (final MapEntry<String, (CustomMarker?, CustomMarker?)> e
        in markers.entries) {
      final CustomMarker? value = forward ? e.value.$2 : e.value.$1;
      if (value == null) {
        next.remove(e.key);
      } else {
        next[e.key] = value;
      }
    }
    final (List<CustomMarkerSet>, List<CustomMarkerSet>)? change = sets;
    final List<CustomMarkerSet> nextSets = change == null
        ? current.sets
        : (forward ? change.$2 : change.$1);
    final CustomCatalog target = current.copyWith(
      sets: nextSets,
      markers: next,
    );
    if (_sameSets(target.sets, current.sets) &&
        _sameMarkers(target.markers, current.markers)) {
      return this;
    }
    await service.repository.save(target);
    return this;
  }

  @override
  _Step inverse() => _CatalogStep(
    sets == null ? null : (sets!.$2, sets!.$1),
    <String, (CustomMarker?, CustomMarker?)>{
      for (final MapEntry<String, (CustomMarker?, CustomMarker?)> e
          in markers.entries)
        e.key: (e.value.$2, e.value.$1),
    },
  );

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'store': 'catalog',
    if (sets != null)
      'sets': <Object?>[
        <Object?>[for (final CustomMarkerSet s in sets!.$1) s.toJson()],
        <Object?>[for (final CustomMarkerSet s in sets!.$2) s.toJson()],
      ],
    'markers': <String, Object?>{
      for (final MapEntry<String, (CustomMarker?, CustomMarker?)> e
          in markers.entries)
        e.key: <Object?>[e.value.$1?.toJson(), e.value.$2?.toJson()],
    },
  };

  static bool _sameSets(List<CustomMarkerSet> a, List<CustomMarkerSet> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameMarkers(
    Map<String, CustomMarker> a,
    Map<String, CustomMarker> b,
  ) {
    if (a.length != b.length) return false;
    for (final MapEntry<String, CustomMarker> e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }
}

/// The stores that are sets of colour ids.
enum _IdStore { ownership, favorites, wishlist, dried, runningOut }

/// Ids added to and removed from one id set.
final class _IdSetStep extends _Step {
  _IdSetStep(
    this.store, {
    Set<String> add = const <String>{},
    Set<String> remove = const <String>{},
  }) : add = Set<String>.unmodifiable(add),
       remove = Set<String>.unmodifiable(remove);

  factory _IdSetStep.fromJson(_IdStore store, Map<String, dynamic> json) =>
      _IdSetStep(
        store,
        add: <String>{...(json['add'] as List<dynamic>).cast<String>()},
        remove: <String>{...(json['remove'] as List<dynamic>).cast<String>()},
      );

  final _IdStore store;
  final Set<String> add;
  final Set<String> remove;

  @override
  bool get isEmpty => add.isEmpty && remove.isEmpty;

  /// Every write goes through the store's own atomic update, applied to the
  /// store as it is when the write runs, and is made even when the store
  /// looks right in memory: a write that failed half way may have left the
  /// disk ahead of memory, and a rollback must put the disk back too.
  @override
  Future<_Step> apply(
    CustomMarkerService service, {
    required bool forward,
  }) async {
    final Set<String> adding = forward ? add : remove;
    final Set<String> removing = forward ? remove : add;
    final ({Set<String> added, Set<String> removed}) did;
    switch (store) {
      case _IdStore.ownership:
        final AppSettingsRepository settings = service.settings;
        did = (
          added: adding.isEmpty
              ? const <String>{}
              : await settings.addExtraMarkerIds(adding),
          removed: removing.isEmpty
              ? const <String>{}
              : await settings.removeExtraMarkerIds(removing),
        );
      case _IdStore.favorites:
        did = await service.settings.updateFavorites(
          add: adding,
          remove: removing,
        );
      case _IdStore.wishlist:
        did = await service.wishlist.update(add: adding, remove: removing);
      case _IdStore.dried:
        did = await service.dried.update(add: adding, remove: removing);
      case _IdStore.runningOut:
        did = await service.extras.updateRunningOut(
          add: adding,
          remove: removing,
        );
    }
    if (!forward ||
        (did.added.length == add.length &&
            did.added.containsAll(add) &&
            did.removed.length == remove.length &&
            did.removed.containsAll(remove))) {
      return this;
    }
    return _IdSetStep(store, add: did.added, remove: did.removed);
  }

  @override
  _Step inverse() => _IdSetStep(store, add: remove, remove: add);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'store': store.name,
    'add': add.toList()..sort(),
    'remove': remove.toList()..sort(),
  };
}

/// Refill notes, by colour id: before and after (`null` = none).
final class _NoteStep extends _Step {
  _NoteStep(Map<String, (String?, String?)> changes)
    : changes = Map<String, (String?, String?)>.unmodifiable(changes);

  factory _NoteStep.fromJson(Map<String, dynamic> json) =>
      _NoteStep(_pairs(json['changes']));

  final Map<String, (String?, String?)> changes;

  @override
  bool get isEmpty => changes.isEmpty;

  @override
  Future<_Step> apply(
    CustomMarkerService service, {
    required bool forward,
  }) async {
    final Map<String, (String?, String?)> did = await service.extras
        .updateNotes(<String, String?>{
          for (final MapEntry<String, (String?, String?)> e in changes.entries)
            e.key: forward ? e.value.$2 : e.value.$1,
        });
    if (!forward || _samePairs(did, changes)) return this;
    return _NoteStep(did);
  }

  @override
  _Step inverse() => _NoteStep(<String, (String?, String?)>{
    for (final MapEntry<String, (String?, String?)> e in changes.entries)
      e.key: (e.value.$2, e.value.$1),
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'store': 'notes',
    'changes': _pairsToJson(changes),
  };
}

/// Swatch photo names, by colour id. Going to `null` detaches the photo
/// (its file is kept, pending); coming back from `null` attaches it again.
final class _PhotoStep extends _Step {
  _PhotoStep(Map<String, (String?, String?)> changes)
    : changes = Map<String, (String?, String?)>.unmodifiable(changes);

  factory _PhotoStep.fromJson(Map<String, dynamic> json) =>
      _PhotoStep(_pairs(json['changes']));

  final Map<String, (String?, String?)> changes;

  @override
  bool get isEmpty => changes.isEmpty;

  @override
  Future<_Step> apply(
    CustomMarkerService service, {
    required bool forward,
  }) async {
    final MarkerExtrasRepository extras = service.extras;
    final Map<String, (String?, String?)> did = <String, (String?, String?)>{};
    for (final MapEntry<String, (String?, String?)> e in changes.entries) {
      final String? target = forward ? e.value.$2 : e.value.$1;
      final String? now = extras.photoNameOf(e.key);
      if (target == null) {
        if (now != null) {
          final String? name = await extras.detachPhoto(e.key);
          if (name != null) did[e.key] = (name, null);
        }
      } else if (now == null ||
          now == target && extras.pendingPhotoDeletes.contains(target)) {
        if (!await extras.attachExistingPhoto(e.key, target)) {
          throw const DataStoreException(
            'could not attach the swatch photo again',
            key: MarkerExtrasRepository.photoNamePrefix,
          );
        }
        if (now == null) did[e.key] = (null, target);
      }
    }
    if (!forward || _samePairs(did, changes)) return this;
    return _PhotoStep(did);
  }

  @override
  _Step inverse() => _PhotoStep(<String, (String?, String?)>{
    for (final MapEntry<String, (String?, String?)> e in changes.entries)
      e.key: (e.value.$2, e.value.$1),
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'store': 'photos',
    'changes': _pairsToJson(changes),
  };
}

bool _samePairs(
  Map<String, (String?, String?)> a,
  Map<String, (String?, String?)> b,
) =>
    a.length == b.length &&
    a.entries.every(
      (MapEntry<String, (String?, String?)> e) => b[e.key] == e.value,
    );

Map<String, (String?, String?)> _pairs(Object? json) =>
    <String, (String?, String?)>{
      for (final MapEntry<String, dynamic> e
          in (json! as Map<String, dynamic>).entries)
        e.key: (
          (e.value as List<dynamic>)[0] as String?,
          (e.value as List<dynamic>)[1] as String?,
        ),
    };

Map<String, Object?> _pairsToJson(Map<String, (String?, String?)> pairs) =>
    <String, Object?>{
      for (final MapEntry<String, (String?, String?)> e in pairs.entries)
        e.key: <String?>[e.value.$1, e.value.$2],
    };

/// The state, after an operation, of every store it touched: Undo expires
/// when any of them moves.
final class _Fingerprint {
  const _Fingerprint({
    required this.catalogRevision,
    this.collection,
    this.favorites,
    this.wishlistRevision,
    this.driedRevision,
    this.extrasRevision,
  });

  factory _Fingerprint.of(CustomMarkerService service, _Receipt receipt) {
    bool touches(bool Function(_Step) test) => receipt.steps.any(test);
    // Undoing it would leave references to a marker it takes away: every
    // live store counts.
    final bool all = receipt.inverseDropsMarkers;
    bool idStore(_IdStore store) =>
        all || touches((_Step s) => s is _IdSetStep && s.store == store);
    return _Fingerprint(
      catalogRevision: service.repository.revision,
      // Any change of the collection expires it, ownership changed
      // elsewhere included.
      collection: idStore(_IdStore.ownership)
          ? service.settings.settings
          : null,
      favorites: idStore(_IdStore.favorites)
          ? service.settings.favorites
          : null,
      wishlistRevision: idStore(_IdStore.wishlist)
          ? service.wishlist.revision
          : null,
      driedRevision: idStore(_IdStore.dried) ? service.dried.revision : null,
      extrasRevision:
          idStore(_IdStore.runningOut) ||
              touches((_Step s) => s is _NoteStep || s is _PhotoStep)
          ? service.extras.revision
          : null,
    );
  }

  final int catalogRevision;
  final AppSettings? collection;
  final Set<String>? favorites;
  final int? wishlistRevision;
  final int? driedRevision;
  final int? extrasRevision;

  bool matches(CustomMarkerService service) =>
      service.repository.revision == catalogRevision &&
      (collection == null ||
          identical(service.settings.settings, collection)) &&
      (favorites == null || identical(service.settings.favorites, favorites)) &&
      (wishlistRevision == null ||
          service.wishlist.revision == wishlistRevision) &&
      (driedRevision == null || service.dried.revision == driedRevision) &&
      (extrasRevision == null || service.extras.revision == extrasRevision);
}
