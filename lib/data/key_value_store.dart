import 'package:shared_preferences/shared_preferences.dart';

/// Asynchronous key/value seam for the local storage layer.
///
/// Every repository depends on this interface only. The app wires the
/// platform-backed implementation ([SharedPreferencesStore] or
/// [SharedPreferencesAsyncStore]); tests wire either [InMemoryKeyValueStore]
/// or a [SharedPreferences] instance prepared with
/// `SharedPreferences.setMockInitialValues`.
///
/// The surface mirrors the subset of `shared_preferences` the data layer uses,
/// so swapping the platform implementation never changes repository code.
abstract interface class KeyValueStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);

  Future<bool?> getBool(String key);
  Future<void> setBool(String key, bool value);

  Future<int?> getInt(String key);
  Future<void> setInt(String key, int value);

  Future<double?> getDouble(String key);
  Future<void> setDouble(String key, double value);

  Future<List<String>?> getStringList(String key);
  Future<void> setStringList(String key, List<String> value);

  Future<bool> containsKey(String key);
  Future<void> remove(String key);
  Future<Set<String>> keys();
}

/// Access to the actual preference value when the stored type is damaged.
abstract interface class RawKeyValueReader {
  Future<Object?> getRawValue(String key);
}

/// [KeyValueStore] on top of the legacy `SharedPreferences` API.
///
/// This is the default production store and the one tests can prepare with
/// `SharedPreferences.setMockInitialValues`.
final class SharedPreferencesStore implements KeyValueStore {
  SharedPreferencesStore(this._preferences);

  final SharedPreferences _preferences;

  /// Opens the platform store, returning the shared [SharedPreferences]
  /// singleton.
  static Future<SharedPreferencesStore> open() async =>
      SharedPreferencesStore(await SharedPreferences.getInstance());

  @override
  Future<String?> getString(String key) async => _preferences.getString(key);

  @override
  Future<void> setString(String key, String value) async =>
      _preferences.setString(key, value);

  @override
  Future<bool?> getBool(String key) async => _preferences.getBool(key);

  @override
  Future<void> setBool(String key, bool value) async =>
      _preferences.setBool(key, value);

  @override
  Future<int?> getInt(String key) async => _preferences.getInt(key);

  @override
  Future<void> setInt(String key, int value) async =>
      _preferences.setInt(key, value);

  @override
  Future<double?> getDouble(String key) async => _preferences.getDouble(key);

  @override
  Future<void> setDouble(String key, double value) async =>
      _preferences.setDouble(key, value);

  @override
  Future<List<String>?> getStringList(String key) async =>
      _preferences.getStringList(key);

  @override
  Future<void> setStringList(String key, List<String> value) async =>
      _preferences.setStringList(key, value);

  @override
  Future<bool> containsKey(String key) async => _preferences.containsKey(key);

  @override
  Future<void> remove(String key) async => _preferences.remove(key);

  @override
  Future<Set<String>> keys() async => _preferences.getKeys();
}

/// [KeyValueStore] on top of the newer `SharedPreferencesAsync` API.
///
/// Provided so the app can migrate to the async API without changing any
/// repository. It shares the same backing store as [SharedPreferencesStore].
final class SharedPreferencesAsyncStore
    implements KeyValueStore, RawKeyValueReader {
  SharedPreferencesAsyncStore([SharedPreferencesAsync? preferences])
    : _preferences = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;

  /// The values read by [readAhead], for the keys in [_aheadKeys].
  Map<String, Object?>? _ahead;
  Set<String> _aheadKeys = const <String>{};
  Future<void>? _aheadRead;

  /// Reads [keys] in one trip and answers from that copy until
  /// [endReadAhead]. Every single read makes Android walk its whole file, so
  /// opening the app key by key was slow. Writes keep the copy current.
  ///
  /// Nothing has to wait for it: a read or write of one of [keys] made
  /// meanwhile waits for the copy by itself. A failure leaves no copy, and
  /// the reads that follow report it themselves.
  Future<void> readAhead(Set<String> keys) {
    _aheadKeys = Set<String>.of(keys);
    return _aheadRead = _readAhead(_aheadKeys);
  }

  Future<void> _readAhead(Set<String> keys) async {
    try {
      _ahead = Map<String, Object?>.of(
        await _preferences.getAll(allowList: keys),
      );
    } catch (_) {
      endReadAhead();
    }
  }

  /// Whether [readAhead] worked and found none of its keys.
  bool get aheadIsEmpty => _ahead?.isEmpty ?? false;

  void endReadAhead() {
    _ahead = null;
    _aheadKeys = const <String>{};
    _aheadRead = null;
  }

  /// Whether the copy answers for [key], once it is there.
  Future<bool> _isAhead(String key) async {
    if (!_aheadKeys.contains(key)) return false;
    if (_ahead == null) await _aheadRead;
    return _ahead != null && _aheadKeys.contains(key);
  }

  Future<T?> _get<T>(String key, Future<T?> Function(String) read) async =>
      await _isAhead(key) ? _ahead![key] as T? : await read(key);

  Future<void> _set(
    String key,
    Object? value,
    Future<void> Function() write,
  ) async {
    // Never while the copy is being made: it could keep the old value.
    await _isAhead(key);
    await write();
    if (!await _isAhead(key)) return;
    if (value == null) {
      _ahead!.remove(key);
    } else {
      _ahead![key] = value;
    }
  }

  @override
  Future<Object?> getRawValue(String key) => _get<Object>(
    key,
    (String key) async => (await _preferences.getAll(allowList: {key}))[key],
  );

  @override
  Future<String?> getString(String key) => _get(key, _preferences.getString);

  @override
  Future<void> setString(String key, String value) =>
      _set(key, value, () => _preferences.setString(key, value));

  @override
  Future<bool?> getBool(String key) => _get(key, _preferences.getBool);

  @override
  Future<void> setBool(String key, bool value) =>
      _set(key, value, () => _preferences.setBool(key, value));

  @override
  Future<int?> getInt(String key) => _get(key, _preferences.getInt);

  @override
  Future<void> setInt(String key, int value) =>
      _set(key, value, () => _preferences.setInt(key, value));

  @override
  Future<double?> getDouble(String key) => _get(key, _preferences.getDouble);

  @override
  Future<void> setDouble(String key, double value) =>
      _set(key, value, () => _preferences.setDouble(key, value));

  @override
  Future<List<String>?> getStringList(String key) async => await _isAhead(key)
      ? (_ahead![key] as List<Object?>?)?.cast<String>().toList()
      : await _preferences.getStringList(key);

  @override
  Future<void> setStringList(String key, List<String> value) => _set(
    key,
    List<String>.of(value),
    () => _preferences.setStringList(key, value),
  );

  @override
  Future<bool> containsKey(String key) async => await _isAhead(key)
      ? _ahead![key] != null
      : await _preferences.containsKey(key);

  @override
  Future<void> remove(String key) =>
      _set(key, null, () => _preferences.remove(key));

  @override
  Future<Set<String>> keys() => _preferences.getKeys();
}

/// In-memory [KeyValueStore] for tests and for building backups without I/O.
///
/// Values keep the same types as the platform stores (`String`, `bool`, `int`,
/// `double`, `List<String>`), so a mismatch throws exactly like the real store.
final class InMemoryKeyValueStore implements KeyValueStore, RawKeyValueReader {
  InMemoryKeyValueStore([Map<String, Object>? initial])
    : _values = {...?initial};

  final Map<String, Object> _values;

  @override
  Future<Object?> getRawValue(String key) async => _values[key];

  @override
  Future<String?> getString(String key) async => _values[key] as String?;

  @override
  Future<void> setString(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<bool?> getBool(String key) async => _values[key] as bool?;

  @override
  Future<void> setBool(String key, bool value) async {
    _values[key] = value;
  }

  @override
  Future<int?> getInt(String key) async => _values[key] as int?;

  @override
  Future<void> setInt(String key, int value) async {
    _values[key] = value;
  }

  @override
  Future<double?> getDouble(String key) async => _values[key] as double?;

  @override
  Future<void> setDouble(String key, double value) async {
    _values[key] = value;
  }

  @override
  Future<List<String>?> getStringList(String key) async {
    final value = _values[key];
    return value == null ? null : List<String>.from(value as List);
  }

  @override
  Future<void> setStringList(String key, List<String> value) async {
    _values[key] = List<String>.of(value);
  }

  @override
  Future<bool> containsKey(String key) async => _values.containsKey(key);

  @override
  Future<void> remove(String key) async {
    _values.remove(key);
  }

  @override
  Future<Set<String>> keys() async => _values.keys.toSet();
}
