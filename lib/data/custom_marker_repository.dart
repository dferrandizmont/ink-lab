import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/custom_marker_source.dart';
import '../core/model/custom_marker.dart';
import 'artwork_diary_storage.dart';
import 'data_exceptions.dart';
import 'key_value_store.dart';
import 'replay_stream.dart';
import 'user_data_recovery.dart';

// The stored custom catalogue: every set and marker the person made
// (docs/ideas/custom-markers.md §5.3). The operations that change it together
// with other stores (ownership, favourites, photos…) live in
// `custom_marker_service.dart`; this repository only keeps the document.

/// Where the custom catalogue document is kept: one JSON text.
abstract interface class CustomCatalogStorage {
  /// The stored document, or `null` when there is none.
  Future<String?> read();

  /// Replaces the document. A failure leaves the previous one in place.
  Future<void> write(String document);

  /// The stored bytes as they are (also when they are not UTF-8), or `null`
  /// when there is no document.
  Future<Uint8List?> readBytes();

  /// Replaces the document with [bytes] as they are (a damaged document set
  /// aside keeps its exact bytes).
  Future<void> writeBytes(Uint8List bytes);
}

/// [CustomCatalogStorage] under one key of a [KeyValueStore]. Tests and
/// previews use it; the app keeps the catalogue in a file
/// ([FileCustomCatalogStorage]).
final class KeyValueCustomCatalogStorage implements CustomCatalogStorage {
  KeyValueCustomCatalogStorage(this._store, this.key);

  final KeyValueStore _store;
  final String key;

  @override
  Future<String?> read() => _store.getString(key);

  @override
  Future<void> write(String document) => _store.setString(key, document);

  @override
  Future<Uint8List?> readBytes() async {
    final String? document = await _store.getString(key);
    return document == null ? null : utf8.encode(document);
  }

  /// A key-value store holds text: bytes that are not UTF-8 are kept with
  /// the malformed sequences replaced.
  @override
  Future<void> writeBytes(Uint8List bytes) =>
      _store.setString(key, utf8.decode(bytes, allowMalformed: true));
}

/// [CustomCatalogStorage] in a private JSON file, written atomically (a
/// verified temporary file renamed over the live one, as the diary's).
///
/// The app uses it: the largest catalogue is about 620 KB, and the platform
/// preferences rewrite their whole file on every write of any key, so a
/// catalogue kept there would make every settings change pay for it.
final class FileCustomCatalogStorage implements CustomCatalogStorage {
  FileCustomCatalogStorage({
    FutureOr<Directory> Function()? directory,
    this.name = fileName,
  }) : _directory = directory ?? artworkDocumentsDirectory,
       _file = FileArtworkDiaryStorage(directory: directory, name: name);

  /// The live document, in the app's private documents folder.
  static const String fileName = 'custom_markers.json';

  /// Where an unreadable document is set aside.
  static const String damagedFileName = 'custom_markers.damaged.json';

  /// The file name inside the folder.
  final String name;
  final FutureOr<Directory> Function() _directory;
  final FileArtworkDiaryStorage _file;

  Future<File> _path() async => File('${(await _directory()).path}/$name');

  @override
  Future<String?> read() => _file.read();

  @override
  Future<void> write(String document) => _file.write(document);

  @override
  Future<Uint8List?> readBytes() async {
    try {
      return await (await _path()).readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> writeBytes(Uint8List bytes) async {
    final File file = await _path();
    await file.parent.create(recursive: true);
    final File temporary = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(file.path);
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }
}

/// The person's custom sets and markers.
///
/// It publishes immutable [CustomCatalog] snapshots: every change gets a
/// revision one above the last, and [changes] fires after it is in force.
abstract class CustomMarkerRepository implements CustomMarkerSource {
  /// The catalogue in force now.
  @override
  CustomCatalog get snapshot;

  /// The revision of [snapshot].
  int get revision;

  /// Replays once to a new listener, then fires after every change.
  @override
  Stream<void> get changes;

  /// Whether the stored catalogue could not be read and was set aside: My
  /// sets shows "Your sets could not be read…" once, until
  /// [dismissDamagedNotice].
  bool get damagedNotice;

  /// Forgets [damagedNotice].
  Future<void> dismissDamagedNotice();

  /// Reads the stored catalogue. Never throws, so the app always starts: a
  /// document that breaks a rule of spec §5.2 is set aside and the catalogue
  /// starts empty; a storage that cannot be read at all leaves the catalogue
  /// empty and refuses every [save] (it would overwrite what could not be
  /// read).
  Future<void> load();

  /// Stores [catalog] and publishes it with the next revision (its own
  /// revision is ignored). Returns the published snapshot. A failing write
  /// changes nothing and throws; a storage that could not be read throws a
  /// [DataStoreException].
  Future<CustomCatalog> save(CustomCatalog catalog);

  /// Replaces the catalogue with a backup section (spec §5.7.1). Throws a
  /// [CustomCatalogException] naming the field when [document] breaks a rule,
  /// before anything is written. Allowed after an unreadable load: the person
  /// chose to replace what is there.
  Future<CustomCatalog> restore(Map<String, dynamic> document);
}

/// [CustomMarkerRepository] on a [CustomCatalogStorage], with the "set aside"
/// copy of a damaged document in a second one and the notice flag in a
/// [KeyValueStore].
final class StoredCustomMarkerRepository implements CustomMarkerRepository {
  /// Everything in [store]: the document under [key], a damaged one under
  /// [damagedKey].
  StoredCustomMarkerRepository(
    KeyValueStore store, {
    CustomCatalogStorage? storage,
    CustomCatalogStorage? damagedStorage,
    DateTime Function()? clock,
    CustomIdSource? ids,
  }) : _store = store,
       _storage = storage ?? KeyValueCustomCatalogStorage(store, key),
       _damaged =
           damagedStorage ?? KeyValueCustomCatalogStorage(store, damagedKey),
       _clock = clock ?? DateTime.now,
       _ids = ids ?? CustomIdSource();

  /// The app's repository: the document in a private file
  /// ([FileCustomCatalogStorage]), the notice flag in [store].
  factory StoredCustomMarkerRepository.files(
    KeyValueStore store, {
    FutureOr<Directory> Function()? directory,
  }) => StoredCustomMarkerRepository(
    store,
    storage: FileCustomCatalogStorage(directory: directory),
    damagedStorage: FileCustomCatalogStorage(
      directory: directory,
      name: FileCustomCatalogStorage.damagedFileName,
    ),
  );

  /// The key of the document in a key-value storage.
  static const String key = 'custom_markers';

  /// Where an unreadable document is set aside in a key-value storage.
  static const String damagedKey = 'custom_markers.damaged';

  /// Set while the "could not be read" notice is to be shown.
  static const String damagedNoticeKey = 'custom_markers.damaged_notice';

  /// The name of the set that takes markers found in no set ("Recovered 2",
  /// "Recovered 3"… when they need more than one set).
  static const String recoveredSetName = 'Recovered';

  final KeyValueStore _store;
  final CustomCatalogStorage _storage;
  final CustomCatalogStorage _damaged;
  final DateTime Function() _clock;
  final CustomIdSource _ids;
  final StreamController<void> _controller = StreamController<void>.broadcast();
  Future<void> _pending = Future<void>.value();

  CustomCatalog _snapshot = CustomCatalog.empty;
  bool _damagedNotice = false;

  /// Why the storage could not be read at the last [load], or `null`.
  DataStoreException? _unreadable;

  @override
  CustomCatalog get snapshot => _snapshot;

  @override
  int get revision => _snapshot.revision;

  @override
  Stream<void> get changes => replayStream<void>(() {}, _controller.stream);

  @override
  bool get damagedNotice => _damagedNotice;

  @override
  Future<void> dismissDamagedNotice() async {
    if (!_damagedNotice) return;
    await _store.remove(damagedNoticeKey);
    _damagedNotice = false;
  }

  @override
  Future<void> load() => _serial(() async {
    try {
      _damagedNotice = await _store.getBool(damagedNoticeKey) ?? false;
    } catch (_) {
      if (_store.userDataRecovery != null) rethrow;
      _damagedNotice = false;
    }
    final Uint8List? bytes;
    try {
      bytes = await _storage.readBytes();
    } catch (error) {
      if (_store.userDataRecovery != null) rethrow;
      _unreadable = DataStoreException(
        'could not read custom markers: $error',
        key: key,
      );
      _publish(CustomCatalog.empty);
      return;
    }
    _unreadable = null;
    if (bytes == null) {
      _publish(CustomCatalog.empty);
      return;
    }
    // A document that exists but is empty, blank or not UTF-8 is damaged,
    // not missing: it is set aside like any other.
    String? raw;
    try {
      raw = utf8.decode(bytes);
    } on FormatException {
      raw = null;
    }
    final ({CustomCatalog catalog, bool repaired})? read =
        raw == null || raw.trim().isEmpty ? null : _read(raw);
    if (read == null) {
      final original = bytes;
      final recovery = _store.userDataRecovery;
      if (recovery == null) {
        try {
          await _setAside(bytes);
        } catch (error) {
          _blockReplacement(error);
        }
      } else {
        await recovery.preserve(
          UserData.customMarkers,
          () => _setAside(original),
          onFailure: () => _blockReplacement('copy failed'),
        );
      }
      _publish(CustomCatalog.empty);
      return;
    }
    _publish(read.catalog);
    if (read.repaired) {
      await _store.afterStartupReads(() async {
        try {
          await _storage.write(_encode(_snapshot));
        } catch (_) {
          // The next load can repair the original again.
        }
      });
    }
  });

  @override
  Future<CustomCatalog> save(CustomCatalog catalog) => _serial(() async {
    final DataStoreException? unreadable = _unreadable;
    if (unreadable != null) throw unreadable;
    return _write(catalog);
  });

  @override
  Future<CustomCatalog> restore(Map<String, dynamic> document) {
    // Checked before anything waits or is written.
    final CustomCatalog catalog = CustomCatalog.fromJson(document);
    return _serial(() async {
      final unreadable = _unreadable;
      if (unreadable != null) throw unreadable;
      final CustomCatalog published = await _write(catalog);
      _unreadable = null;
      return published;
    });
  }

  Future<CustomCatalog> _write(CustomCatalog catalog) async {
    final CustomCatalog next = catalog.copyWith(
      revision: _snapshot.revision + 1,
    );
    await _storage.write(_encode(next));
    _publish(next);
    return next;
  }

  /// A valid catalogue from [raw], with markers found in no set gathered in
  /// a new set "Recovered"; `null` when it cannot be read or repaired.
  ({CustomCatalog catalog, bool repaired})? _read(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      try {
        return (catalog: CustomCatalog.fromJson(decoded), repaired: false);
      } on CustomCatalogException {
        final Map<String, dynamic>? repaired = _gatherOrphans(decoded);
        if (repaired == null) return null;
        return (catalog: CustomCatalog.fromJson(repaired), repaired: true);
      }
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// [document] with its markers that no set holds in new last sets
  /// [recoveredSetName] (as many as the per-set limit needs), or `null` when
  /// none is orphaned or they do not fit the limits.
  Map<String, dynamic>? _gatherOrphans(Map<String, dynamic> document) {
    final Object? sets = document['sets'];
    final Object? markers = document['markers'];
    if (sets is! List || markers is! List) return null;
    final Set<String> held = <String>{
      for (final Object? set in sets)
        if (set is Map && set['codes'] is List)
          for (final Object? code in set['codes'] as List)
            if (code is String) code,
    };
    final List<String> orphans = <String>[
      for (final Object? marker in markers)
        if (marker is Map && marker['code'] is String)
          if (!held.contains(marker['code'])) marker['code'] as String,
    ]..sort();
    if (orphans.isEmpty) return null;
    final int needed =
        (orphans.length + customMaxMarkersPerSet - 1) ~/ customMaxMarkersPerSet;
    if (sets.length + needed > customMaxSets) return null;
    final Set<String> taken = <String>{
      for (final Object? set in sets)
        if (set is Map && set['id'] is String) set['id'] as String,
    };
    final List<Object?> recovered = <Object?>[];
    for (int i = 0; i < needed; i++) {
      final String id = _ids.setId(taken);
      taken.add(id);
      recovered.add(
        CustomMarkerSet(
          id: id,
          name: i == 0 ? recoveredSetName : '$recoveredSetName ${i + 1}',
          codes: orphans
              .skip(i * customMaxMarkersPerSet)
              .take(customMaxMarkersPerSet)
              .toList(),
          createdAtEpochMs: _clock().millisecondsSinceEpoch,
        ).toJson(),
      );
    }
    return <String, dynamic>{
      ...document,
      'sets': <Object?>[...sets, ...recovered],
    };
  }

  /// Keeps [bytes] in the damaged slot, exactly. The notice is raised
  /// before the copy is written, so a kill in between still shows it at the
  /// next start (the copy is written then). The same document set aside
  /// again keeps the notice as it is (shown once). When the copy cannot be
  /// written, the live document is never written over: every [save] is
  /// refused until a load reads it.
  Future<void> _setAside(Uint8List bytes) async {
    for (var index = 0; ; index++) {
      final CustomCatalogStorage slot = switch (_damaged) {
        final KeyValueCustomCatalogStorage storage when index != 0 =>
          KeyValueCustomCatalogStorage(_store, '${storage.key}.$index'),
        final FileCustomCatalogStorage storage when index != 0 =>
          FileCustomCatalogStorage(
            directory: storage._directory,
            name: '${storage.name}.$index',
          ),
        _ when index == 0 => _damaged,
        _ => throw StateError('No free custom-marker recovery slot'),
      };
      final before = await slot.readBytes();
      if (before != null) {
        if (_sameBytes(before, bytes)) return;
        continue;
      }
      await _store.setBool(damagedNoticeKey, true);
      _damagedNotice = true;
      if (_damaged case final FileCustomCatalogStorage storage) {
        await keepRecoveryFile(await storage._path(), bytes);
      } else {
        await slot.writeBytes(bytes);
      }
      return;
    }
  }

  void _blockReplacement(Object error) {
    _unreadable = DataStoreException(
      'could not set aside unreadable custom markers: $error',
      key: key,
    );
  }

  static bool _sameBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _publish(CustomCatalog catalog) {
    _snapshot = catalog.revision > _snapshot.revision
        ? catalog
        : catalog.copyWith(revision: _snapshot.revision + 1);
    _controller.add(null);
  }

  static String _encode(CustomCatalog catalog) => jsonEncode(catalog.toJson());

  Future<T> _serial<T>(Future<T> Function() action) {
    final Future<T> result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}
