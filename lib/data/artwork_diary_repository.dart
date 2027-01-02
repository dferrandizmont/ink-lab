import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../core/models.dart';
import 'artwork_diary_storage.dart';
import 'artwork_photo_store.dart';
import 'brand_scoping.dart';
import 'data_exceptions.dart';
import 'key_value_store.dart';
import 'page_try_draft.dart';
import 'replay_stream.dart';
import 'user_data_recovery.dart';

/// The artwork diary: a log of finished or in-progress artworks, newest first.
///
/// The entries are text and ids kept in a private JSON file; the photos are
/// files in a private folder behind an [ArtworkPhotoStore], referenced by file
/// name. Photos never leave the device: nothing here uploads, shares or sends
/// them to the AI features.
abstract class ArtworkDiaryRepository {
  /// Every entry, newest first (by date, then by when it was created).
  List<ArtworkEntry> get entries;

  /// Emits the current list, then every change.
  Stream<List<ArtworkEntry>> get changes;

  /// The entry with [id], or `null`.
  ArtworkEntry? byId(String id);

  Future<void> load();

  /// Adds [entry], or replaces the entry with the same id. Photos the old
  /// version had and the new one does not are deleted from the device.
  ///
  /// An edit passes the entry it started from as [basedOn]. It fails, without
  /// writing, when that entry is gone (a deleted entry never comes back) or
  /// when it has since got a painting that this save would drop.
  Future<void> save(
    ArtworkEntry entry, {
    PageTryDraft? editablePage,
    ArtworkEntry? basedOn,
  });

  /// Replaces the painted photo in place and keeps the entry's other fields.
  Future<String> repaint(
    String id,
    Uint8List photo,
    PageTryDraft page,
    Iterable<String> markerIds, {
    String? expectedPaintedPhoto,
  });

  /// A validated editable page, if the entry has one.
  Future<PageTryDraft?> editablePage(String id);

  /// Editable page files, keyed by their painted photo name, for ZIP backups.
  ArtworkPhotoStore get editablePageStore;

  /// Removes the entry and deletes its photos from the device.
  Future<void> delete(String id);

  /// Retries pending attachment deletes after references may have changed.
  Future<void> retryPendingDeletes();

  /// Replaces every entry, as a backup restore does. Photos of the entries
  /// that go away are deleted; a photo name with no file just shows no photo.
  /// With no Diary section, only the shared photo cleanup runs.
  Future<void> restore(
    Iterable<ArtworkEntry>? entries, {
    Set<String> previousSharedPhotos = const <String>{},
  });

  /// Copies a new photo into the private folder and returns its file name.
  Future<String> addPhoto(Uint8List bytes);

  /// The bytes of the photo [name], or `null` when the file is missing.
  Future<Uint8List?> photoBytes(String name, {bool strict = false});

  /// The store the photos live in, for the backup file that carries them.
  ArtworkPhotoStore get photoStore;
}

/// [ArtworkDiaryRepository] on top of an [ArtworkDiaryStorage] and an
/// [ArtworkPhotoStore], migrating the legacy [KeyValueStore] once.
///
/// A JSON array of [ArtworkEntry] objects. Ids stay stable across edits;
/// a marker id is stored brand-scoped (`brandId:CODE`).
final class StoredArtworkDiaryRepository implements ArtworkDiaryRepository {
  StoredArtworkDiaryRepository(
    this._store, {
    required this._photos,
    ArtworkDiaryStorage? storage,
    ArtworkPhotoStore? editablePages,
    PageTryDraftStore? draftStore,
    this._decodeJson = jsonDecode,
  }) : _storage = storage ?? FileArtworkDiaryStorage(),
       editablePageStore =
           editablePages ??
           switch (_photos) {
             final DirectoryArtworkPhotoStore photos => photos.editablePages(),
             _ => InMemoryArtworkPhotoStore(),
           } {
    _damage = ArtworkDocumentRecovery(
      _storage,
      UserData.diary,
      _store.userDataRecovery,
    );
    _photoReferences.register(
      ArtworkPhotoOwner.diary,
      () => _entries.expand((entry) => entry.photos),
    );
    _photoReferences.editablePageNames = () =>
        _entries.map((entry) => entry.paintedPhoto).nonNulls;
    _photoReferences.registerRecovery(
      ArtworkPhotoOwner.diary,
      () => _damage.attachmentNames(
        photosField: 'photos',
        paintedPhotoField: 'paintedPhoto',
      ),
    );
    if (draftStore != null) {
      _photoReferences
        ..draftNames = draftStore.referencedNames
        ..draftRevision = () => draftStore.revision;
    }
  }

  static const String storageKey = 'artwork_diary';

  final KeyValueStore _store;
  final ArtworkPhotoStore _photos;
  late final _photoReferences = ArtworkPhotoReferences.of(_photos);
  final ArtworkDiaryStorage _storage;
  final Object? Function(String) _decodeJson;
  late final ArtworkDocumentRecovery _damage;
  @override
  final ArtworkPhotoStore editablePageStore;
  Future<void> _pending = Future<void>.value();
  final StreamController<List<ArtworkEntry>> _controller =
      StreamController<List<ArtworkEntry>>.broadcast();

  List<ArtworkEntry> _entries = const <ArtworkEntry>[];
  bool _backupCurrent = true;
  final Set<String> _obsoletePhotos = <String>{};
  final Set<String> _obsoletePages = <String>{};

  @override
  List<ArtworkEntry> get entries => _entries;

  @override
  Stream<List<ArtworkEntry>> get changes =>
      replayStream<List<ArtworkEntry>>(() => _entries, _controller.stream);

  @override
  ArtworkEntry? byId(String id) {
    for (final ArtworkEntry entry in _entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  @override
  Future<void> load() => _serial(() async {
    final live = await _damage.read(_decode);
    String? raw = live?.raw;
    var document = live?.document;

    final legacy = await _store.getString(storageKey);
    bool removeLegacy = false;
    if (legacy != null) {
      try {
        final decoded = live != null && legacy == live.raw
            ? live.document
            : _decode(legacy);
        removeLegacy = decoded.rejected == 0;
        if (raw == null) {
          if (!removeLegacy) {
            _damage.keepPartial(legacy);
            await _store.preservePreference(storageKey, legacy);
          }
          raw = legacy;
          document = decoded;
        } else if (!removeLegacy) {
          _damage.protectPartialReferences(legacy);
        }
      } on DataStoreException {
        if (raw == null) await _store.preservePreference(storageKey, legacy);
      }
    }

    final canRepairBackup = live?.document.rejected == 0 && !_damage.damaged;
    ({String raw, ArtworkDocument<ArtworkEntry> document})? backup;
    try {
      backup = await _damage.read(
        (raw) => live != null && raw == live.raw ? live.document : _decode(raw),
        backup: true,
      );
    } on Exception {
      // With a verified live document, an unreadable copy can be refreshed.
      if (!canRepairBackup) rethrow;
    }
    if (raw == null && backup?.document.rejected == 0) {
      raw = backup?.raw;
      document = backup?.document;
    }

    final selected = raw;
    if (selected != null && document?.rejected == 0) _damage.markRecovered();
    await _store.afterStartupReads(() async {
      if (selected == null || document?.rejected != 0) return;
      final matchesBackup = backup?.raw == selected;
      if (matchesBackup || canRepairBackup) _backupCurrent = matchesBackup;
      if (!_damage.writable) return;
      if (live == null) await _writeLiveVerified(selected, document: document);
      if (!matchesBackup && (canRepairBackup || !_damage.damaged)) {
        // Repair runs after any damaged backup has been set aside.
        await _refreshBackup(selected);
        if (canRepairBackup && _backupCurrent) _damage.markBackupRepaired();
      }
      if (removeLegacy && (live != null || _backupCurrent)) {
        await _store.remove(storageKey);
      }
    });
    _entries = _normalize(document?.records ?? const []);
    _controller.add(_entries);
  });

  @override
  Future<void> save(
    ArtworkEntry entry, {
    PageTryDraft? editablePage,
    ArtworkEntry? basedOn,
  }) => _serial(() {
    if (basedOn != null) _checkEdit(entry, basedOn);
    return _save(entry, editablePage);
  });

  void _checkEdit(ArtworkEntry entry, ArtworkEntry basedOn) {
    final ArtworkEntry? stored = byId(entry.id);
    if (stored == null) {
      throw StateError('The Diary entry no longer exists');
    }
    final String? painting = stored.paintedPhoto;
    if (painting != null &&
        painting != basedOn.paintedPhoto &&
        painting != entry.paintedPhoto) {
      throw StateError('The Diary entry has a newer painting');
    }
  }

  Future<void> _save(ArtworkEntry entry, PageTryDraft? page) async {
    _damage.checkWritable();
    final ArtworkEntry? previous = byId(entry.id);
    final ArtworkEntry next = _normalizeEntry(entry);
    final String? name = next.paintedPhoto;
    Uint8List? previousPage;
    if (page != null) {
      if (name == null) throw StateError('The painted photo is missing');
      previousPage = await readAttachmentOrThrow(editablePageStore, name);
    }
    try {
      if (page != null) {
        await editablePageStore.restore(
          name!,
          await page.encode(forDiary: true),
        );
      }
      await _persist(<ArtworkEntry>[
        for (final ArtworkEntry e in _entries)
          if (e.id != entry.id) e,
        next,
      ]);
    } catch (_) {
      if (page != null) {
        if (previousPage == null) {
          await _photoReferences.deleteUnusedPages([name!], editablePageStore);
        } else {
          await editablePageStore.restore(name!, previousPage);
        }
      }
      rethrow;
    }
    await _deleteAttachments([?previous]);
  }

  @override
  Future<String> repaint(
    String id,
    Uint8List photo,
    PageTryDraft page,
    Iterable<String> markerIds, {
    String? expectedPaintedPhoto,
  }) => _serial(() async {
    _damage.checkWritable();
    final ArtworkEntry? entry = byId(id);
    final String? oldPhoto = entry?.paintedPhoto;
    if (entry == null || oldPhoto == null) {
      throw StateError('The Diary entry no longer has a painted photo');
    }
    if (expectedPaintedPhoto != null && oldPhoto != expectedPaintedPhoto) {
      throw StateError('The Diary revision changed before saving');
    }
    final String name = await _photos.save(photo);
    try {
      await _save(
        entry.withPhotosAndMarkers(
          photos: [
            for (final photo in entry.photos) photo == oldPhoto ? name : photo,
          ],
          markerIds: [...entry.markerIds, ...markerIds],
          paintedPhoto: name,
        ),
        page,
      );
    } catch (_) {
      await _photoReferences.deleteUnused([name]);
      rethrow;
    }
    return name;
  });

  @override
  Future<PageTryDraft?> editablePage(String id) async {
    final String? name = byId(id)?.paintedPhoto;
    if (name == null) return null;
    try {
      final Uint8List? bytes = await editablePageStore.read(name);
      if (bytes == null) return null;
      final PageTryDraft page = await PageTryDraft.decode(bytes);
      return page.entryId == null && byId(id)?.paintedPhoto == name
          ? page
          : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> delete(String id) => _serial(() async {
    final ArtworkEntry? gone = byId(id);
    if (gone == null) return;
    await _persist(<ArtworkEntry>[
      for (final ArtworkEntry e in _entries)
        if (e.id != id) e,
    ]);
    await _deleteAttachments([gone]);
  });

  @override
  Future<void> retryPendingDeletes() =>
      _serial(() => _retryPendingDeletes(deferIfBusy: false));

  @override
  Future<void> restore(
    Iterable<ArtworkEntry>? entries, {
    Set<String> previousSharedPhotos = const <String>{},
  }) => _serial(() async {
    final List<ArtworkEntry> before = entries == null ? const [] : _entries;
    if (entries != null) await _persist(entries);
    await _deleteAttachments(
      before,
      previousSharedPhotos: previousSharedPhotos,
    );
  });

  @override
  Future<String> addPhoto(Uint8List bytes) => _photos.save(bytes);

  @override
  Future<Uint8List?> photoBytes(String name, {bool strict = false}) =>
      strict ? readAttachmentOrThrow(_photos, name) : _photos.read(name);

  @override
  ArtworkPhotoStore get photoStore => _photos;

  /// Deletes the files the given entries and shared photos no longer need.
  ///
  /// Files that cannot go yet (a stale recovery copy or the page draft still
  /// names them, or a delete failed) stay in an in-memory queue. A Diary change
  /// or a draft clear can retry the queue. If the app exits first, the files
  /// simply remain on disk.
  Future<void> _deleteAttachments(
    Iterable<ArtworkEntry> before, {
    Set<String> previousSharedPhotos = const <String>{},
  }) {
    _obsoletePhotos
      ..addAll(previousSharedPhotos)
      ..addAll(before.expand((entry) => entry.photos));
    _obsoletePages.addAll(before.map((entry) => entry.paintedPhoto).nonNulls);
    return _retryPendingDeletes();
  }

  Future<void> _retryPendingDeletes({bool deferIfBusy = true}) async {
    if (_obsoletePhotos.isEmpty && _obsoletePages.isEmpty) return;
    _obsoletePhotos.removeAll(_photoReferences.liveNames);
    _obsoletePages.removeAll(
      _entries.map((entry) => entry.paintedPhoto).nonNulls,
    );
    // A previous recovery copy may still refer to the removed attachments.
    if (!_backupCurrent) return;
    // A draft clear holds the session chain only for the duration of this
    // call. Keep busy candidates queued so their deletes cannot outlive it.
    final photos = await _photoReferences.deleteUnused(
      _obsoletePhotos,
      deferIfBusy: deferIfBusy,
    );
    final pages = await _photoReferences.deleteUnusedPages(
      _obsoletePages,
      editablePageStore,
      deferIfBusy: deferIfBusy,
    );
    _obsoletePhotos
      ..clear()
      ..addAll(photos);
    _obsoletePages
      ..clear()
      ..addAll(pages);
  }

  Future<void> _persist(Iterable<ArtworkEntry> next) async {
    final List<ArtworkEntry> normalized = _normalize(next);
    final String raw = jsonEncode(<Object>[
      for (final ArtworkEntry e in normalized) e.toJson(),
    ]);
    await _writeLiveVerified(raw);
    _entries = normalized;
    _photoReferences.changed();
    if (!_damage.damaged) await _refreshBackup(raw);
    _controller.add(_entries);
  }

  Future<void> _refreshBackup(String raw) async {
    try {
      await _storage.write(raw, backup: true);
      _backupCurrent = true;
    } on Exception {
      // The verified live document already references the new files.
      // Keep the old attachments until a load or save advances the copy.
      _backupCurrent = false;
    }
  }

  Future<void> _writeLiveVerified(
    String raw, {
    ArtworkDocument<ArtworkEntry>? document,
  }) async {
    _damage.checkWritable();
    if (_store case final RecoveringKeyValueStore store) {
      store.checkWritable([storageKey]);
    }
    if ((document ?? _decode(raw)).rejected != 0) {
      throw const DataStoreException('the diary document did not verify');
    }
    await _storage.write(raw);
  }

  // Queue the whole read/modify/write, including photo cleanup, so rapid
  // overlapping saves cannot overwrite each other's entries or temp files.
  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  /// Scoped markers, at most [ArtworkEntry.maxPhotos] photos, no duplicate id
  /// (the last wins), newest first.
  List<ArtworkEntry> _normalize(Iterable<ArtworkEntry> entries) {
    final Map<String, ArtworkEntry> byId = <String, ArtworkEntry>{};
    for (final ArtworkEntry entry in entries) {
      byId[entry.id] = _normalizeEntry(entry);
    }
    final List<ArtworkEntry> sorted = byId.values.toList()
      ..sort((ArtworkEntry a, ArtworkEntry b) {
        final int byDate = b.date.compareTo(a.date);
        if (byDate != 0) return byDate;
        final int byCreated = b.createdAtEpochMs.compareTo(a.createdAtEpochMs);
        return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
      });
    return List<ArtworkEntry>.unmodifiable(sorted);
  }

  ArtworkEntry _normalizeEntry(ArtworkEntry entry) {
    final List<String> markers = <String>[];
    for (final String raw in entry.markerIds) {
      final String? scoped = scopedColorId(raw);
      if (scoped != null && !markers.contains(scoped)) markers.add(scoped);
    }
    return entry.withPhotosAndMarkers(
      markerIds: markers,
      photos: entry.photos.toSet().take(ArtworkEntry.maxPhotos).toList(),
      paintedPhoto: entry.paintedPhoto,
    );
  }

  ArtworkDocument<ArtworkEntry> _decode(String raw) {
    final Object? decoded;
    try {
      decoded = _decodeJson(raw);
    } on FormatException catch (error) {
      throw DataStoreException(
        'could not parse the artwork diary: ${error.message}',
        key: storageKey,
      );
    }
    if (decoded is! List) {
      throw const DataStoreException(
        'expected a JSON array of artworks',
        key: storageKey,
      );
    }
    // One damaged entry must not hide the others (or stop the app).
    final List<ArtworkEntry> entries = <ArtworkEntry>[];
    for (final Object? item in decoded) {
      try {
        entries.add(
          ArtworkEntry.fromJson((item as Map).cast<String, dynamic>()),
        );
      } catch (_) {
        continue;
      }
    }
    return (records: entries, rejected: decoded.length - entries.length);
  }
}
