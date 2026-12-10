import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/data/data.dart';

import 'fixtures.dart';

void main() {
  test('a fresh install has no backup date', () async {
    final h = await harness();
    expect(h.appSettings.lastBackupAt, isNull);
    expect(h.appSettings.state.lastBackupAtEpochMs, isNull);
  });

  test('the date is stored, emitted and survives a reopen', () async {
    final h = await harness();
    final stamp = DateTime(2026, 11, 5, 18, 30);

    final emitted = <int?>[];
    final sub = h.appSettings.changes.listen(
      (state) => emitted.add(state.lastBackupAtEpochMs),
    );
    await h.appSettings.setLastBackupAt(stamp);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(h.appSettings.lastBackupAt, stamp);
    expect(emitted.last, stamp.millisecondsSinceEpoch);
    expect(
      await h.store.getInt(StoredAppSettingsRepository.keyLastBackupAt),
      stamp.millisecondsSinceEpoch,
    );

    final reopened = StoredAppSettingsRepository(h.store);
    await reopened.load();
    expect(reopened.lastBackupAt, stamp);
  });

  test('a later backup replaces the date', () async {
    final h = await harness();
    await h.appSettings.setLastBackupAt(DateTime(2026, 10, 1));
    await h.appSettings.setLastBackupAt(DateTime(2026, 11, 5));
    expect(h.appSettings.lastBackupAt, DateTime(2026, 11, 5));
  });

  test('setting it changes nothing else', () async {
    final h = await harness();
    await h.appSettings.setThemeMode(AppThemeMode.dark);
    await h.appSettings.setLastBackupAt(DateTime(2026, 11, 5));
    expect(h.appSettings.themeMode, AppThemeMode.dark);
    expect(h.appSettings.state.toJson().containsKey('lastBackupAtEpochMs'), isFalse);
  });

  test('the date is not written to a backup and a restore keeps it', () async {
    final h = await harness();
    final stamp = DateTime(2026, 11, 5, 9);
    await h.appSettings.setLastBackupAt(stamp);

    final json = h.backup().exportJson();
    expect(json, isNot(contains('lastBackup')));
    expect(json, isNot(contains('last_backup')));

    // Restoring a backup made before this one does not rewind the date.
    await h.backup().importJson(json);
    expect(h.appSettings.lastBackupAt, stamp);
    await h.appSettings.restore(AppSettingsState());
    expect(h.appSettings.lastBackupAt, stamp);
    expect(
      await h.store.getInt(StoredAppSettingsRepository.keyLastBackupAt),
      stamp.millisecondsSinceEpoch,
    );
  });
}
