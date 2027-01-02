import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'artwork_diary_storage.dart';
import 'photo_metadata.dart';

/// Where the artwork diary keeps its photos: a private folder on the device.
///
/// Photos are addressed by a bare file name (never a path), so what the
/// diary stores stays valid if the app's folder moves. Nothing here reads the
/// network.
abstract interface class ArtworkPhotoStore {
  /// Keeps [bytes] and returns the file name they were saved under.
  Future<String> save(Uint8List bytes);

  /// The bytes saved under [name], or `null` when there is no such photo
  /// (never saved, deleted, or a name that is not a safe file name).
  Future<Uint8List?> read(String name);

  /// Deletes the photo. A missing file is ignored. Other failures propagate.
  Future<void> delete(String name);

  /// Keeps [bytes] under the exact [name], as a restored backup does.
  ///
  /// The name must be a safe file name ([isSafePhotoName]); anything else is
  /// refused, so a name that comes from a backup can never point outside the
  /// folder. A photo already saved under that name is replaced. The disk
  /// photo store sanitizes the incoming bytes before writing them.
  Future<void> restore(String name, Uint8List bytes);
}

/// A photo store that can tell a missing file from one it could not read.
///
/// [read] answers `null` for both; the custom-marker reference inventory
/// must not take an unreadable editable page for a missing one (a code
/// would be unlocked while a page still names it).
abstract interface class StrictPhotoReader {
  /// The bytes of [name], `null` only when there is no such file. Any other
  /// failure throws.
  Future<Uint8List?> readOrThrow(String name);
}

/// Optional access to a local photo without reading its contents into memory.
abstract interface class ArtworkPhotoFileSource {
  Future<PhotoFileReference?> photoFile(String name);
}

final class PhotoFileReference {
  const PhotoFileReference({required this.file, required this.generation});

  final File file;

  /// Changes when the store replaces the contents at [file].
  final Object generation;
}

Future<Uint8List?> readAttachmentOrThrow(
  ArtworkPhotoStore store,
  String name,
) => store is StrictPhotoReader
    ? (store as StrictPhotoReader).readOrThrow(name)
    : store.read(name);

enum ArtworkPhotoOwner { diary, recipes, swatches }

/// All repositories that share a photo store register their live references.
/// Each lookup reads the current state, including sections already published
/// when a backup import fails partway through.
///
/// A file is also kept while a recovery copy (`.bak`) of any owner, or the
/// temporary page draft, still names it. Leftover files are harmless; losing
/// a file the user can still reach is not.
final class ArtworkPhotoReferences {
  ArtworkPhotoReferences._(this._store);

  static final _byStore = Expando<ArtworkPhotoReferences>();

  static ArtworkPhotoReferences of(ArtworkPhotoStore store) =>
      _byStore[store] ??= ArtworkPhotoReferences._(store);

  final ArtworkPhotoStore _store;
  final _owners = <ArtworkPhotoOwner, Iterable<String> Function()>{};
  final _recovery =
      <ArtworkPhotoOwner, Future<RecoveryAttachmentNames?> Function()>{};
  Completer<void>? _attachmentLock;
  final _deferredDeletes = <Future<void> Function()>[];

  /// The names the temporary page draft refers to, or `null` when the draft
  /// cannot be read (then nothing is deleted).
  Future<Set<String>?> Function()? draftNames;

  Iterable<String> Function()? editablePageNames;

  /// Counts the writes of the page draft, which change [draftNames].
  int Function()? draftRevision;

  /// Moves when a repository with a recovery copy, or the draft, may name
  /// other files.
  int get revision => _changes + (draftRevision?.call() ?? 0);
  int _changes = 0;

  /// A repository that registered its recovery copy published new data.
  void changed() => _changes++;

  /// Whether a ZIP import is staging or publishing files.
  bool get importInProgress => _importing;
  bool _importing = false;

  /// Moves when a ZIP import starts and when it ends: meanwhile the files and
  /// what refers to them do not match.
  int get imports => _imports;
  int _imports = 0;

  /// Ownership is incomplete for this session.
  bool cleanupSuspended = false;

  /// Holds the same lock as deletion from staging through publication or
  /// rollback. Repository cleanup requested during import is deferred so the
  /// import can publish without waiting for itself.
  Future<T> runImport<T>(Future<T> Function() action) async {
    var held = _attachmentLock;
    while (held != null) {
      await held.future;
      held = _attachmentLock;
    }
    return _withAttachmentLock(() async {
      _importing = true;
      _imports++;
      try {
        return await action();
      } finally {
        _importing = false;
        _imports++;
      }
    });
  }

  Future<T> _withAttachmentLock<T>(Future<T> Function() action) async {
    final lock = _attachmentLock = Completer<void>();
    try {
      return await action();
    } finally {
      // Publication and rollback have finished before any queued deletion
      // reads references. More callers can enqueue while the lock is held.
      try {
        for (var i = 0; i < _deferredDeletes.length; i++) {
          await _deferredDeletes[i]();
        }
      } finally {
        _deferredDeletes.clear();
        _attachmentLock = null;
        lock.complete();
      }
    }
  }

  void register(ArtworkPhotoOwner owner, Iterable<String> Function() names) {
    _owners[owner] = names;
  }

  /// Registers what the recovery copy of [owner] names. `null` means the copy
  /// could not be read, so every file is kept.
  void registerRecovery(
    ArtworkPhotoOwner owner,
    Future<RecoveryAttachmentNames?> Function() names,
  ) {
    _recovery[owner] = names;
  }

  Set<String> get liveNames => {for (final names in _owners.values) ...names()};

  /// Deletes files only after checking live owners, recovery copies and the
  /// draft. Returns names whose cleanup was deferred or could not be verified.
  /// With [deferIfBusy] false, a held lock returns the names without scheduling
  /// a delete.
  Future<List<String>> deleteUnused(
    Iterable<String> names, {
    ArtworkPhotoStore? from,
    bool deferIfBusy = true,
  }) => _scheduleDelete(
    names,
    from ?? _store,
    page: false,
    deferIfBusy: deferIfBusy,
  );

  Future<List<String>> deleteUnusedPages(
    Iterable<String> names,
    ArtworkPhotoStore pages, {
    bool deferIfBusy = true,
  }) => _scheduleDelete(names, pages, page: true, deferIfBusy: deferIfBusy);

  Future<List<String>> _scheduleDelete(
    Iterable<String> names,
    ArtworkPhotoStore store, {
    required bool page,
    required bool deferIfBusy,
  }) async {
    final candidates = names.toSet();
    if (candidates.isEmpty) return [];
    if (cleanupSuspended) return candidates.toList();
    if (_attachmentLock != null) {
      if (deferIfBusy) {
        _deferredDeletes.add(() async {
          await _deleteUnused(candidates, store, page: page);
        });
      }
      return candidates.toList();
    }
    return _withAttachmentLock(
      () => _deleteUnused(candidates, store, page: page),
    );
  }

  /// The recovery copies and the draft are whole documents, so they are read
  /// once for all [names], and again only when one of them changed. The live
  /// owners are asked right before each delete.
  Future<List<String>> _deleteUnused(
    Set<String> names,
    ArtworkPhotoStore store, {
    required bool page,
  }) async {
    final kept = <String>[];
    ({int revision, Set<String>? names})? held;
    for (final name in names) {
      try {
        if (_isLive(name, page: page)) continue;
        for (int i = 0; i < 3 && held?.revision != revision; i++) {
          final readAt = revision;
          held = (revision: readAt, names: await _heldNames(page: page));
        }
        final Set<String>? inUse = held?.names;
        if (held?.revision != revision ||
            inUse == null ||
            inUse.contains(name)) {
          kept.add(name);
        } else if (!_isLive(name, page: page)) {
          await store.delete(name);
        }
      } catch (_) {
        kept.add(name);
      }
    }
    return kept;
  }

  bool _isLive(String name, {required bool page}) => page
      ? editablePageNames?.call().contains(name) ?? true
      : liveNames.contains(name);

  /// What the recovery copies and the draft name, or `null` when one of them
  /// cannot be read: then every file is in use.
  Future<Set<String>?> _heldNames({required bool page}) async {
    final held = <String>{};
    try {
      for (final readNames in _recovery.values.toList()) {
        final names = await readNames();
        if (names == null) return null;
        held.addAll(page ? names.pages : names.photos);
      }
      final readDraft = draftNames;
      if (readDraft != null) {
        final names = await readDraft();
        if (names == null) return null;
        held.addAll(names);
      }
    } catch (_) {
      return null;
    }
    return held;
  }
}

/// Whether [name] is a bare, safe file name the store may touch: letters,
/// digits, dots, dashes and underscores, not starting with a dot. Anything
/// else (a path, `..`) is refused, so a name from a restored backup can never
/// point outside the folder.
bool isSafePhotoName(String name) =>
    RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(name) &&
    !name.contains('..');

/// Whether [bytes] start like a JPEG, a PNG or a WebP image.
bool looksLikePhotoBytes(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
    return true;
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return true;
  }
  return bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50;
}

/// The extension for [bytes]: `png` for a PNG file, `jpg` otherwise.
String photoExtension(Uint8List bytes) =>
    bytes.length > 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47
    ? 'png'
    : 'jpg';

String _newPhotoName(Uint8List bytes, Random random) {
  final String time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final String salt = random.nextInt(1 << 31).toRadixString(36);
  return '$time-$salt.${photoExtension(bytes)}';
}

/// [ArtworkPhotoStore] on a folder of the file system.
///
/// The app wires it to `artworks/` inside the private documents directory;
/// tests give it a temporary folder. The folder is created on the first save.
final class DirectoryArtworkPhotoStore
    implements ArtworkPhotoStore, StrictPhotoReader, ArtworkPhotoFileSource {
  DirectoryArtworkPhotoStore(this._directory, {Random? random})
    : _random = random ?? Random.secure(),
      _isPageStore = false;

  DirectoryArtworkPhotoStore._pages(this._directory, this._random)
    : _isPageStore = true;

  /// Resolves the folder (the documents directory is only known
  /// asynchronously).
  final FutureOr<Directory> Function() _directory;
  final Random _random;
  final bool _isPageStore;
  final _initialGeneration = Object();
  final _generations = <String, Object>{};
  final _photoChanges = StreamController<String>.broadcast(sync: true);
  int _photoRevision = 0;

  /// A separate namespace for editable pages keyed by their painted photo.
  DirectoryArtworkPhotoStore editablePages() =>
      DirectoryArtworkPhotoStore._pages(
        () async => Directory('${(await _directory()).path}/.pages'),
        _random,
      );

  Future<File> _file(String name) async =>
      File('${(await _directory()).path}${Platform.pathSeparator}$name');

  String _photoKey(String name) =>
      Platform.isWindows ? name.toLowerCase() : name;

  /// Notifies mounted consumers after replacement, rollback or deletion.
  Stream<String> photoChanges(String name) {
    final key = _photoKey(name);
    return _photoChanges.stream.where((changed) => changed == key);
  }

  void _photoChanged(String name, {required bool deleted}) {
    if (_isPageStore) return;
    final key = _photoKey(name);
    if (deleted) {
      _generations.remove(key);
    } else {
      _generations[key] = Object();
    }
    _photoRevision++;
    _photoChanges.add(key);
  }

  bool _isPhotoName(String name) => !_isPageStore && isSafePhotoName(name);

  Future<bool> _isPhotoFile(File file) async =>
      await FileSystemEntity.type(file.path, followLinks: false) ==
      FileSystemEntityType.file;

  /// A metadata-only check for the stored-photo viewer's page order.
  Future<bool> photoExists(String name) async {
    if (!_isPhotoName(name)) return false;
    try {
      return await _isPhotoFile(await _file(name));
    } on FileSystemException {
      return false;
    }
  }

  Future<bool> _canReadPhoto(File file) async {
    try {
      if (!await _isPhotoFile(file)) return false;
      final handle = await file.open();
      await handle.close();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  @override
  Future<PhotoFileReference?> photoFile(String name) async {
    if (!_isPhotoName(name)) return null;
    try {
      final file = await _file(name);
      final key = _photoKey(name);
      while (true) {
        final revision = _photoRevision;
        final generation = _generations[key] ?? _initialGeneration;
        final readable = await _canReadPhoto(file);
        // A write may have finished while checking the file. Pair the
        // readability result with the generation that was actually checked.
        if (revision == _photoRevision) {
          return readable
              ? PhotoFileReference(file: file, generation: generation)
              : null;
        }
      }
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<String> save(Uint8List bytes) async {
    final Uint8List clean = await stripPhotoMetadata(bytes);
    final Directory directory = await _directory();
    await directory.create(recursive: true);
    final String name = _newPhotoName(clean, _random);
    await File('${directory.path}${Platform.pathSeparator}$name')
        .writeAsBytes(clean, flush: true);
    _photoChanged(name, deleted: false);
    return name;
  }

  @override
  Future<Uint8List?> read(String name) async {
    if (!isSafePhotoName(name)) return null;
    try {
      final File file = await _file(name);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<Uint8List?> readOrThrow(String name) async {
    if (!isSafePhotoName(name)) return null;
    try {
      return await (await _file(name)).readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> delete(String name) async {
    if (!isSafePhotoName(name)) return;
    final File file = await _file(name);
    try {
      await file.delete();
    } on PathNotFoundException {
      // The file is already gone.
    }
    _photoChanged(name, deleted: true);
  }

  @override
  Future<void> restore(String name, Uint8List bytes) async {
    if (!isSafePhotoName(name)) {
      throw ArgumentError('not a safe photo name');
    }
    await _replace(
      name,
      _isPageStore ? bytes : await stripPhotoMetadata(bytes),
    );
  }

  Future<void> _replace(String name, Uint8List bytes) async {
    final Directory directory = await _directory();
    await directory.create(recursive: true);
    final File file = File('${directory.path}${Platform.pathSeparator}$name');
    final String salt = _random.nextInt(1 << 31).toRadixString(36);
    final File temporary = File(
      '${directory.path}${Platform.pathSeparator}.$name.$salt.tmp',
    );
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(file.path);
      _photoChanged(name, deleted: false);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}

/// Captures an existing file for transaction rollback. The returned action
/// can only restore bytes already read from this store under this name.
Future<Future<void> Function()?> captureAttachmentRollback(
  ArtworkPhotoStore store,
  String name,
) async {
  if (!isSafePhotoName(name)) throw ArgumentError('not a safe photo name');
  final Uint8List? bytes = await readAttachmentOrThrow(store, name);
  if (bytes == null) return null;
  return switch (store) {
    DirectoryArtworkPhotoStore() => () => store._replace(name, bytes),
    _ => () => store.restore(name, bytes),
  };
}

/// [ArtworkPhotoStore] in memory, for tests and previews. It keeps the exact
/// bytes provided by fixtures, including when saving or restoring a photo.
final class InMemoryArtworkPhotoStore
    implements ArtworkPhotoStore, StrictPhotoReader {
  InMemoryArtworkPhotoStore({Random? random}) : _random = random ?? Random();

  final Random _random;
  final Map<String, Uint8List> _files = <String, Uint8List>{};

  /// The names currently stored.
  Set<String> get names => _files.keys.toSet();

  /// Puts a photo under an exact [name] (for tests that seed an entry).
  void put(String name, Uint8List bytes) => _files[name] = bytes;

  @override
  Future<String> save(Uint8List bytes) async {
    final String name = _newPhotoName(bytes, _random);
    _files[name] = Uint8List.fromList(bytes);
    return name;
  }

  @override
  Future<Uint8List?> read(String name) async =>
      isSafePhotoName(name) ? _files[name] : null;

  @override
  Future<Uint8List?> readOrThrow(String name) => read(name);

  @override
  Future<void> delete(String name) async {
    if (isSafePhotoName(name)) _files.remove(name);
  }

  @override
  Future<void> restore(String name, Uint8List bytes) async {
    if (!isSafePhotoName(name)) {
      throw ArgumentError('not a safe photo name');
    }
    _files[name] = Uint8List.fromList(bytes);
  }
}
