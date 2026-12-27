import 'dart:convert';

import 'data_exceptions.dart';
import 'key_value_store.dart';

enum UserData {
  settings,
  palettes,
  matchHistory,
  ownColors,
  wishlist,
  dried,
  markerExtras,
  swatchPhotos,
  diary,
  recipes,
  aiSettings,
  ideas,
  customMarkers,
  chartPrints,
}

/// Recovery and write protection for one app session. Startup reads all
/// stores before it makes recovery copies or runs migrations.
final class UserDataRecovery {
  UserDataRecovery({bool deferStartupWrites = false})
    : _startupWrites = deferStartupWrites ? [] : null;

  List<Future<void> Function()>? _startupWrites;
  final _damaged = <UserData>{};
  final _uncopied = <UserData>{};
  final _recovered = <UserData>{};

  Set<UserData> get damaged => Set.unmodifiable(_damaged);
  bool get allCopiesKept => _uncopied.isEmpty;

  /// What the user has to know about: the damaged sections, without those
  /// whose own second copy gave everything back. A backup is only needed for
  /// these; restoring an old one over recovered data would lose the newest.
  Set<UserData> get unrecovered => {
    for (final data in _damaged)
      if (!_recovered.contains(data) || _uncopied.contains(data)) data,
  };

  /// [data] was read in full from its own second copy.
  void markRecovered(UserData data) => _recovered.add(data);
  bool get photoOwnersDamaged =>
      _damaged.contains(UserData.diary) ||
      _damaged.contains(UserData.recipes) ||
      _damaged.contains(UserData.swatchPhotos) ||
      _damaged.contains(UserData.customMarkers);

  /// Sections whose damaged original was already kept elsewhere.
  void markSetAside(Set<UserData> sections) => _damaged.addAll(sections);

  /// The sections of [markSetAside] the user has not been told about yet. The
  /// damaged file is gone after one start, so the notice cannot be found again
  /// by reading the data: it stays here until it is read.
  static const setAsideKey = 'user_data_set_aside';

  /// [markSetAside], kept until the notice is read.
  Future<void> rememberSetAside(
    KeyValueStore store,
    Set<UserData> sections,
  ) async {
    markSetAside(sections);
    try {
      await store.setString(
        setAsideKey,
        sections.map((data) => data.name).join(','),
      );
    } catch (_) {
      // This session still tells the user.
    }
  }

  /// Whether an earlier session set data aside and its notice was never read.
  Future<bool> loadSetAside(KeyValueStore store) async {
    final String? names;
    try {
      names = await store.getString(setAsideKey);
    } catch (_) {
      return false;
    }
    if (names == null) return false;
    final kept = names.split(',').toSet();
    markSetAside({
      for (final data in UserData.values)
        if (kept.contains(data.name)) data,
    });
    return true;
  }

  static const noticeKey = 'user_data_damage_notice';
  KeyValueStore? _noticeStore;
  bool _noticeSeen = false;

  /// Whether the user was already told about exactly this damage. An unread
  /// original can stay in place for many sessions; it is announced once.
  bool get noticeSeen => _noticeSeen;

  String get _noticeSignature =>
      (unrecovered.map((data) => data.name).toList()..sort()).join(',') +
      (allCopiesKept ? '' : '!');

  Future<void> loadNotice(KeyValueStore store) async {
    _noticeStore = store;
    final seen = await store.getString(noticeKey);
    final nothingToSay = unrecovered.isEmpty;
    _noticeSeen = !nothingToSay && seen == _noticeSignature;
    if (nothingToSay && seen != null) await store.remove(noticeKey);
    if (_noticeSeen) await store.remove(setAsideKey);
  }

  Future<void> markNoticeSeen() async {
    if (unrecovered.isEmpty) return;
    _noticeSeen = true;
    await _noticeStore?.setString(noticeKey, _noticeSignature);
    await _noticeStore?.remove(setAsideKey);
  }

  Future<void> afterReads(Future<void> Function() action) async {
    final pending = _startupWrites;
    if (pending == null) {
      await action();
    } else {
      pending.add(action);
    }
  }

  Future<void> finishStartup() async {
    final pending = _startupWrites;
    _startupWrites = null;
    if (pending == null) return;
    for (final action in pending) {
      await action();
    }
  }

  Future<void> preserve(
    UserData data,
    Future<void> Function() copy, {
    required void Function() onFailure,
  }) async {
    _damaged.add(data);
    await afterReads(() async {
      try {
        await copy();
      } catch (_) {
        _uncopied.add(data);
        onFailure();
      }
    });
  }
}

/// Adds recovery to the preferences named by [sections]. Other keys keep
/// their existing read and write behaviour.
final class RecoveringKeyValueStore implements KeyValueStore {
  RecoveringKeyValueStore(this._store, this.recovery, this.sections);

  final KeyValueStore _store;
  final UserDataRecovery recovery;
  final Map<String, UserData> sections;
  final _readOnly = <String>{};
  final _damagedKeys = <String>{};

  bool isDamaged(String key) => _damagedKeys.contains(key);

  Future<void> preserve(String key, Object raw) async {
    _damagedKeys.add(key);
    await recovery.preserve(sections[key]!, () async {
      for (var index = 0; ; index++) {
        final copy = '$key.damaged${index == 0 ? '' : '.$index'}';
        if (_store case final RawKeyValueReader reader) {
          final previous = await reader.getRawValue(copy);
          if (previous != null) {
            if (jsonEncode(previous) == jsonEncode(raw)) return;
            continue;
          }
        } else if (await _store.containsKey(copy)) {
          continue;
        }
        await _copyValue(copy, raw);
        return;
      }
    }, onFailure: () => _readOnly.add(key));
  }

  Future<void> _copyValue(String key, Object raw) => switch (raw) {
    final String value => _store.setString(key, value),
    final bool value => _store.setBool(key, value),
    final int value => _store.setInt(key, value),
    final double value => _store.setDouble(key, value),
    final List value when value.every((item) => item is String) =>
      _store.setStringList(key, value.cast<String>()),
    _ => _store.setString(key, jsonEncode(raw)),
  };

  Future<T?> _read<T>(
    String key,
    Future<T?> Function(String) read,
    T? Function(Object) decode,
  ) async {
    final store = _store;
    if (!sections.containsKey(key) || store is! RawKeyValueReader) {
      return read(key);
    }
    final raw = await (store as RawKeyValueReader).getRawValue(key);
    if (raw == null) return null;
    final value = decode(raw);
    if (value == null) await preserve(key, raw);
    return value;
  }

  static T? _typed<T>(Object raw) => raw is T ? raw as T : null;

  void checkWritable(Iterable<String> keys) {
    for (final key in keys) {
      if (_readOnly.contains(key)) {
        throw DataStoreException('the original could not be copied', key: key);
      }
    }
  }

  @override
  Future<String?> getString(String key) => _read(key, _store.getString, _typed);
  @override
  Future<bool?> getBool(String key) => _read(key, _store.getBool, _typed);
  @override
  Future<int?> getInt(String key) => _read(key, _store.getInt, _typed);
  @override
  Future<double?> getDouble(String key) => _read(key, _store.getDouble, _typed);
  @override
  Future<List<String>?> getStringList(String key) => _read(
    key,
    _store.getStringList,
    (raw) => raw is List && raw.every((item) => item is String)
        ? List<String>.from(raw)
        : null,
  );

  @override
  Future<void> setString(String key, String value) async {
    checkWritable([key]);
    await _store.setString(key, value);
  }

  @override
  Future<void> setBool(String key, bool value) async {
    checkWritable([key]);
    await _store.setBool(key, value);
  }

  @override
  Future<void> setInt(String key, int value) async {
    checkWritable([key]);
    await _store.setInt(key, value);
  }

  @override
  Future<void> setDouble(String key, double value) async {
    checkWritable([key]);
    await _store.setDouble(key, value);
  }

  @override
  Future<void> setStringList(String key, List<String> value) async {
    checkWritable([key]);
    await _store.setStringList(key, value);
  }

  @override
  Future<void> remove(String key) async {
    checkWritable([key]);
    await _store.remove(key);
  }

  @override
  Future<bool> containsKey(String key) => _store.containsKey(key);
  @override
  Future<Set<String>> keys() => _store.keys();
}

extension RecoverablePreferences on KeyValueStore {
  UserDataRecovery? get userDataRecovery => switch (this) {
    RecoveringKeyValueStore(:final recovery) => recovery,
    _ => null,
  };

  bool preferenceDamaged(String key) => switch (this) {
    final RecoveringKeyValueStore store => store.isDamaged(key),
    _ => false,
  };

  Future<void> afterStartupReads(Future<void> Function() action) =>
      userDataRecovery?.afterReads(action) ?? action();

  Future<void> preservePreference(String key, Object raw) async {
    if (this case final RecoveringKeyValueStore store
        when store.sections.containsKey(key)) {
      await store.preserve(key, raw);
    }
  }

  Future<T> readDecoded<T>(String key, T Function(String?) decode) async {
    final raw = await getString(key);
    try {
      return decode(raw);
    } on DataStoreException {
      if (this case final RecoveringKeyValueStore store
          when raw != null && store.sections.containsKey(key)) {
        await store.preserve(key, raw);
        return decode(null);
      }
      rethrow;
    }
  }
}
