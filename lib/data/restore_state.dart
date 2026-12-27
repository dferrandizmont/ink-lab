import 'key_value_store.dart';

/// One durable mark shared by file and clipboard restores.
final class RestoreState {
  RestoreState(this._store);
  final KeyValueStore _store;

  static const key = 'restore_in_progress';

  Future<bool> isPending() async {
    if (_store case final RawKeyValueReader raw) {
      final value = await raw.getRawValue(key);
      return value != null && value != false;
    }
    return await _store.getBool(key) ?? false;
  }

  Future<void> start() => _store.setBool(key, true);

  Future<void> clear() => _store.remove(key);
}
