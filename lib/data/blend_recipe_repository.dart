import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../core/models.dart';
import 'artwork_diary_storage.dart';
import 'artwork_photo_store.dart';
import 'brand_scoping.dart';
import 'data_exceptions.dart';
import 'replay_stream.dart';
import 'user_data_recovery.dart';

/// The user's own blending recipes, the last one edited first.
///
/// The recipes are text and ids kept in a private JSON file (the same atomic
/// storage the artwork diary uses); the optional photo of a recipe is a file
/// in the private photo folder, referenced by file name. Photos never leave
/// the device: nothing here uploads, shares or sends them anywhere.
abstract class BlendRecipeRepository {
  /// Every recipe, the last one edited first.
  List<BlendRecipe> get recipes;

  /// Emits the current list, then every change.
  Stream<List<BlendRecipe>> get changes;

  /// The recipe with [id], or `null`.
  BlendRecipe? byId(String id);

  Future<void> load();

  /// Adds [recipe], or replaces the recipe with the same id. A photo the old
  /// version had and the new one does not is deleted from the device.
  /// If supplied, [newPhotoBytes] replaces the photo as part of this save.
  Future<void> save(BlendRecipe recipe, {Uint8List? newPhotoBytes});

  /// Removes the recipe and deletes its photo from the device.
  Future<void> delete(String id);

  /// Replaces every recipe, as a backup restore does. Photos of the recipes
  /// that go away are deleted; a photo name with no file just shows no photo.
  Future<void> restore(
    Iterable<BlendRecipe> recipes, {
    bool deleteRemovedPhotos = true,
  });

  /// Copies a new photo into the private folder and returns its file name.
  Future<String> addPhoto(Uint8List bytes);

  /// The bytes of the photo [name], or `null` when the file is missing.
  Future<Uint8List?> photoBytes(String name, {bool strict = false});
}

/// [BlendRecipeRepository] on top of an [ArtworkDiaryStorage] document and an
/// [ArtworkPhotoStore].
///
/// Recipes can share photos with the diary and marker swatches. The document
/// is a JSON array with brand-scoped markers (`brandId:CODE`).
final class StoredBlendRecipeRepository implements BlendRecipeRepository {
  StoredBlendRecipeRepository({
    required this._storage,
    required this._photos,
    UserDataRecovery? recovery,
    this._decodeJson = jsonDecode,
  }) : _damage = ArtworkDocumentRecovery(_storage, UserData.recipes, recovery) {
    _photoReferences.register(
      ArtworkPhotoOwner.recipes,
      () => _recipes.map((recipe) => recipe.photo).nonNulls,
    );
    _photoReferences.registerRecovery(
      ArtworkPhotoOwner.recipes,
      () => _damage.attachmentNames(photoField: 'photo'),
    );
  }

  static const String storageKey = 'blend_recipes';

  /// The document's file name, next to the diary's.
  static const String fileName = 'blend_recipes.json';

  final ArtworkDiaryStorage _storage;
  final Object? Function(String) _decodeJson;
  final ArtworkDocumentRecovery _damage;
  final ArtworkPhotoStore _photos;
  late final _photoReferences = ArtworkPhotoReferences.of(_photos);
  Future<void> _pending = Future<void>.value();
  final StreamController<List<BlendRecipe>> _controller =
      StreamController<List<BlendRecipe>>.broadcast();

  List<BlendRecipe> _recipes = const <BlendRecipe>[];

  @override
  List<BlendRecipe> get recipes => _recipes;

  @override
  Stream<List<BlendRecipe>> get changes =>
      replayStream<List<BlendRecipe>>(() => _recipes, _controller.stream);

  @override
  BlendRecipe? byId(String id) {
    for (final BlendRecipe recipe in _recipes) {
      if (recipe.id == id) return recipe;
    }
    return null;
  }

  @override
  Future<void> load() => _serial(() async {
    final live = await _damage.read(_decode);
    final canRepairBackup = live?.document.rejected == 0 && !_damage.damaged;
    ({String raw, ArtworkDocument<BlendRecipe> document})? backup;
    try {
      backup = await _damage.read(
        (raw) => live != null && raw == live.raw ? live.document : _decode(raw),
        backup: true,
      );
    } on Exception {
      // With a verified live document, an unreadable copy can be refreshed.
      if (!canRepairBackup) rethrow;
    }
    final selected = live ?? (backup?.document.rejected == 0 ? backup : null);
    if (selected?.document.rejected == 0) _damage.markRecovered();
    Future<void> repair() async {
      if (selected == null ||
          selected.document.rejected != 0 ||
          !_damage.writable) {
        return;
      }
      if (live == null) await _storage.write(selected.raw);
      if (backup?.raw != selected.raw &&
          (canRepairBackup || !_damage.damaged)) {
        // Repair runs after any damaged backup has been set aside.
        final refreshed = await _refreshBackup(selected.raw);
        if (canRepairBackup && refreshed) _damage.markBackupRepaired();
      }
    }

    final session = _damage.session;
    if (session == null) {
      await repair();
    } else {
      await session.afterReads(repair);
    }
    _recipes = _normalize(selected?.document.records ?? const []);
    _controller.add(_recipes);
  });

  @override
  Future<void> save(BlendRecipe recipe, {Uint8List? newPhotoBytes}) =>
      _serial(() async {
        _damage.checkWritable();
        final String? oldPhoto = byId(recipe.id)?.photo;
        final String? added = newPhotoBytes == null
            ? null
            : await _photos.save(newPhotoBytes);
        try {
          await _persist(<BlendRecipe>[
            for (final BlendRecipe r in _recipes)
              if (r.id != recipe.id) r,
            added == null ? recipe : recipe.copyWith(photo: () => added),
          ]);
        } catch (_) {
          if (added != null) await _photoReferences.deleteUnused([added]);
          rethrow;
        }
        if (oldPhoto != null) await _photoReferences.deleteUnused([oldPhoto]);
      });

  @override
  Future<void> delete(String id) => _serial(() async {
    final BlendRecipe? gone = byId(id);
    if (gone == null) return;
    await _persist(<BlendRecipe>[
      for (final BlendRecipe r in _recipes)
        if (r.id != id) r,
    ]);
    final String? photo = gone.photo;
    if (photo != null) await _photoReferences.deleteUnused([photo]);
  });

  @override
  Future<void> restore(
    Iterable<BlendRecipe> recipes, {
    bool deleteRemovedPhotos = true,
  }) => _serial(() async {
    final List<BlendRecipe> before = _recipes;
    await _persist(recipes);
    if (deleteRemovedPhotos) {
      await _photoReferences.deleteUnused(<String>[
        for (final BlendRecipe r in before) ?r.photo,
      ]);
    }
  });

  @override
  Future<String> addPhoto(Uint8List bytes) => _photos.save(bytes);

  @override
  Future<Uint8List?> photoBytes(String name, {bool strict = false}) =>
      strict ? readAttachmentOrThrow(_photos, name) : _photos.read(name);

  Future<void> _persist(Iterable<BlendRecipe> next) async {
    _damage.checkWritable();
    final List<BlendRecipe> normalized = _normalize(next);
    final String raw = jsonEncode([
      for (final BlendRecipe recipe in normalized) recipe.toJson(),
    ]);
    await _storage.write(raw);
    _recipes = normalized;
    _photoReferences.changed();
    _controller.add(_recipes);
    if (!_damage.damaged) await _refreshBackup(raw);
  }

  Future<bool> _refreshBackup(String raw) async {
    try {
      await _storage.write(raw, backup: true);
      return true;
    } catch (_) {
      // The live document already holds the change. Attachment cleanup also
      // checks the recovery copy, which may still reference older photos.
      return false;
    }
  }

  // Queue the whole read/modify/write, including photo cleanup, so rapid
  // overlapping saves cannot overwrite each other's recipes or temp files.
  Future<void> _serial(Future<void> Function() action) {
    final Future<void> result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  /// Scoped markers (at most [BlendRecipe.maxMarkers]), no duplicate id (the
  /// last wins), the last one edited first.
  List<BlendRecipe> _normalize(Iterable<BlendRecipe> recipes) {
    final Map<String, BlendRecipe> byId = <String, BlendRecipe>{};
    for (final BlendRecipe recipe in recipes) {
      byId[recipe.id] = _normalizeRecipe(recipe);
    }
    final List<BlendRecipe> sorted = byId.values.toList()
      ..sort((BlendRecipe a, BlendRecipe b) {
        final int byEdit = b.updatedAtEpochMs.compareTo(a.updatedAtEpochMs);
        if (byEdit != 0) return byEdit;
        final int byCreated = b.createdAtEpochMs.compareTo(a.createdAtEpochMs);
        return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
      });
    return List<BlendRecipe>.unmodifiable(sorted);
  }

  BlendRecipe _normalizeRecipe(BlendRecipe recipe) {
    final List<String> markers = <String>[];
    for (final String raw in recipe.markerIds) {
      final String? scoped = scopedColorId(raw);
      if (scoped != null) markers.add(scoped);
    }
    return BlendRecipe(
      id: recipe.id,
      title: recipe.title,
      markerIds: markers.take(BlendRecipe.maxMarkers).toList(),
      note: recipe.note,
      photo: recipe.photo,
      createdAtEpochMs: recipe.createdAtEpochMs,
      updatedAtEpochMs: recipe.updatedAtEpochMs,
    );
  }

  ArtworkDocument<BlendRecipe> _decode(String raw) {
    final Object? decoded;
    try {
      decoded = _decodeJson(raw);
    } on FormatException catch (error) {
      throw DataStoreException(
        'could not parse the blending recipes: ${error.message}',
        key: storageKey,
      );
    }
    if (decoded is! List) {
      throw const DataStoreException(
        'expected a JSON array of recipes',
        key: storageKey,
      );
    }
    // One damaged recipe must not hide the others (or stop the app).
    final List<BlendRecipe> recipes = <BlendRecipe>[];
    for (final Object? item in decoded) {
      try {
        recipes.add(
          BlendRecipe.fromJson((item as Map).cast<String, dynamic>()),
        );
      } catch (_) {
        continue;
      }
    }
    return (records: recipes, rejected: decoded.length - recipes.length);
  }
}
