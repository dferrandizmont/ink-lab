// ignore_for_file: depend_on_referenced_packages

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/data/key_value_store.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

base class _Counting extends InMemorySharedPreferencesAsync {
  _Counting() : super.empty();

  int reads = 0;

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) {
    reads++;
    return super.getPreferences(parameters, options);
  }

  @override
  Future<String?> getString(String key, SharedPreferencesOptions options) {
    reads++;
    return super.getString(key, options);
  }

  @override
  Future<List<String>?> getStringList(
    String key,
    SharedPreferencesOptions options,
  ) {
    reads++;
    return super.getStringList(key, options);
  }
}

void main() {
  late _Counting platform;

  setUp(() {
    final SharedPreferencesAsyncPlatform? original =
        SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance = platform = _Counting();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = original);
  });

  Future<SharedPreferencesAsyncStore> store() async {
    final SharedPreferencesAsyncStore store = SharedPreferencesAsyncStore();
    await store.setString('a', 'one');
    await store.setStringList('list', <String>['x']);
    await store.setBool('flag', true);
    await store.setString('other', 'not ahead');
    await store.readAhead(<String>{'a', 'list', 'flag', 'missing'});
    platform.reads = 0;
    return store;
  }

  test('keys read ahead need no more trips to the platform', () async {
    final SharedPreferencesAsyncStore prefs = await store();
    expect(await prefs.getString('a'), 'one');
    expect(await prefs.getRawValue('a'), 'one');
    expect(await prefs.getStringList('list'), <String>['x']);
    expect(await prefs.getBool('flag'), isTrue);
    expect(await prefs.getString('missing'), isNull);
    expect(await prefs.containsKey('missing'), isFalse);
    expect(platform.reads, 0);
    expect(await prefs.getString('other'), 'not ahead');
    expect(platform.reads, 1);
  });

  test('writes are seen at once and reach the platform', () async {
    final SharedPreferencesAsyncStore prefs = await store();
    await prefs.setString('a', 'two');
    await prefs.setString('missing', 'now');
    await prefs.remove('list');
    expect(await prefs.getString('a'), 'two');
    expect(await prefs.getString('missing'), 'now');
    expect(await prefs.getStringList('list'), isNull);
    prefs.endReadAhead();
    expect(await prefs.getString('a'), 'two');
    expect(await prefs.getString('missing'), 'now');
    expect(await prefs.getStringList('list'), isNull);
  });

  test('reads and writes made meanwhile wait for the copy', () async {
    final SharedPreferencesAsyncStore prefs = await store();
    prefs.endReadAhead();
    platform.reads = 0;
    final Future<void> ahead = prefs.readAhead(<String>{'a', 'flag'});
    final Future<String?> before = prefs.getString('a');
    final Future<void> write = prefs.setString('a', 'two');
    await Future.wait(<Future<void>>[ahead, before, write]);
    expect(await before, 'one');
    expect(await prefs.getString('a'), 'two');
    expect(platform.reads, 1);
    prefs.endReadAhead();
    expect(await prefs.getString('a'), 'two');
  });
}
