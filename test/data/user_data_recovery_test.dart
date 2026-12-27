import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/ideas_engine.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';

import 'fixtures.dart';

const ohuhu = MarkerBrand.ohuhuOahu;
const copic = MarkerBrand.copic;

void main() {
  test(
    'startup isolates palette brands, idea lists, swatch keys and AI',
    () async {
      final ohuhuKey = StoredSavedPaletteRepository.keyFor(ohuhu);
      final copicKey = StoredSavedPaletteRepository.keyFor(copic);
      final memory = InMemoryKeyValueStore({
        ohuhuKey: 'broken palette',
        '$ohuhuKey.damaged': 'earlier palette',
        copicKey: jsonEncode([palette(brandId: copic.id).toJson()]),
        StoredIdeaFavoritesRepository.recentKey: 'broken recents',
        StoredIdeaFavoritesRepository.favoritesKey: jsonEncode([
          IdeasEngine.presets.first.id,
        ]),
        StoredMarkerExtrasRepository.photosKey: 'broken photos',
        StoredMarkerExtrasRepository.notesKey: jsonEncode({
          'copic:B00': 'kept',
        }),
        StoredAiSettingsRepository.key: 'broken AI',
      });
      final recovery = UserDataRecovery(deferStartupWrites: true);
      final store = RecoveringKeyValueStore(memory, recovery, {
        ohuhuKey: UserData.palettes,
        copicKey: UserData.palettes,
        StoredIdeaFavoritesRepository.recentKey: UserData.ideas,
        StoredIdeaFavoritesRepository.favoritesKey: UserData.ideas,
        StoredMarkerExtrasRepository.photosKey: UserData.swatchPhotos,
        StoredMarkerExtrasRepository.notesKey: UserData.markerExtras,
        StoredAiSettingsRepository.key: UserData.aiSettings,
      });
      final palettes = StoredSavedPaletteRepository(store);
      final ideas = StoredIdeaFavoritesRepository(store);
      final extras = StoredMarkerExtrasRepository(
        store,
        dried: StoredDriedMarkerRepository(store),
        photos: InMemoryArtworkPhotoStore(),
      );
      final ai = StoredAiSettingsRepository(store);
      await Future.wait([
        palettes.load(),
        ideas.load(),
        extras.load(),
        ai.load(),
      ]);
      expect(await memory.containsKey('$ohuhuKey.damaged.1'), isFalse);
      await recovery.finishStartup();

      expect(palettes.palettesOf(ohuhu), isEmpty);
      expect(palettes.palettesOf(copic), hasLength(1));
      expect(ideas.recent, isEmpty);
      expect(ideas.favorites, {IdeasEngine.presets.first.id});
      expect(extras.notes['copic:B00'], 'kept');
      expect(ai.value.enabled, isFalse);
      expect(recovery.damaged, {
        UserData.palettes,
        UserData.ideas,
        UserData.swatchPhotos,
        UserData.aiSettings,
      });
      expect(recovery.photoOwnersDamaged, isTrue);
      expect(await memory.getString('$ohuhuKey.damaged'), 'earlier palette');
      expect(await memory.getString('$ohuhuKey.damaged.1'), 'broken palette');
    },
  );

  test(
    'a failed recovery copy protects the original from subsequent writes',
    () async {
      const key = StoredAiSettingsRepository.key;
      final storage = _FaultStore({key: 'broken AI'})
        ..failWrite = '$key.damaged';
      final recovery = UserDataRecovery();
      final store = RecoveringKeyValueStore(storage, recovery, {
        key: UserData.aiSettings,
      });
      final ai = StoredAiSettingsRepository(store);
      await ai.load();
      expect(recovery.allCopiesKept, isFalse);
      await expectLater(
        ai.setEnabled(true),
        throwsA(isA<DataStoreException>()),
      );
      expect(await storage.getString(key), 'broken AI');
      expect(ai.value.enabled, isFalse);
    },
  );

  test(
    'a temporary read error leaves every value alone until startup is retried',
    () async {
      const damaged = StoredAiSettingsRepository.key;
      const unreadable = StoredColorMatchHistoryRepository.key;
      final storage = _FaultStore({damaged: 'broken AI', unreadable: '[]'})
        ..failRead = unreadable;
      RecoveringKeyValueStore newSession() => RecoveringKeyValueStore(
        storage,
        UserDataRecovery(deferStartupWrites: true),
        {damaged: UserData.aiSettings, unreadable: UserData.matchHistory},
      );
      final first = newSession();
      await StoredAiSettingsRepository(first).load();
      await expectLater(
        StoredColorMatchHistoryRepository(first).load(),
        throwsA(isA<FileSystemException>()),
      );
      expect(await storage.getString(damaged), 'broken AI');
      expect(await storage.getString('$damaged.damaged'), isNull);
      final retry = newSession();
      await Future.wait([
        StoredAiSettingsRepository(retry).load(),
        StoredColorMatchHistoryRepository(retry).load(),
      ]);
      await retry.recovery.finishStartup();
      expect(await storage.getString('$damaged.damaged'), 'broken AI');
    },
  );

  test('the same damage is announced once, new damage again', () async {
    final store = InMemoryKeyValueStore();
    Future<UserDataRecovery> session(List<UserData> damaged) async {
      final recovery = UserDataRecovery();
      for (final data in damaged) {
        await recovery.preserve(data, () async {}, onFailure: () {});
      }
      await recovery.loadNotice(store);
      return recovery;
    }

    final first = await session([UserData.matchHistory]);
    expect(first.noticeSeen, isFalse);
    await first.markNoticeSeen();
    expect((await session([UserData.matchHistory])).noticeSeen, isTrue);
    expect(
      (await session([UserData.matchHistory, UserData.diary])).noticeSeen,
      isFalse,
    );
    await session([]);
    expect((await session([UserData.matchHistory])).noticeSeen, isFalse);
  });
}

final class _FaultStore implements KeyValueStore, RawKeyValueReader {
  _FaultStore(Map<String, Object> initial)
    : memory = InMemoryKeyValueStore(initial);
  final InMemoryKeyValueStore memory;
  String? failRead;
  String? failWrite;

  @override
  Future<Object?> getRawValue(String key) async {
    if (key == failRead) {
      failRead = null;
      throw const FileSystemException('temporary read error');
    }
    return memory.getRawValue(key);
  }

  @override
  Future<String?> getString(String key) => memory.getString(key);

  @override
  Future<void> setString(String key, String value) async {
    if (key == failWrite) throw const FileSystemException('copy failed');
    await memory.setString(key, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
