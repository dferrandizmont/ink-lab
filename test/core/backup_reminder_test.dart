import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/core/backup_reminder.dart';

void main() {
  final DateTime now = DateTime(2026, 11, 6, 12);

  BackupReminder of(DateTime? last, {bool hasData = true}) =>
      BackupReminders.of(lastBackup: last, now: now, hasData: hasData);

  test('no data, no hint: there is nothing to lose', () {
    expect(of(null, hasData: false), BackupReminder.none);
    expect(of(DateTime(2020), hasData: false), BackupReminder.none);
  });

  test('data and no backup ever: the "never" hint', () {
    expect(of(null), BackupReminder.never);
  });

  test('a recent backup needs no hint', () {
    expect(of(now), BackupReminder.none);
    expect(of(now.subtract(const Duration(days: 1))), BackupReminder.none);
    expect(of(now.subtract(const Duration(days: 29))), BackupReminder.none);
  });

  test('exactly 30 days is not stale, anything older is', () {
    expect(of(now.subtract(const Duration(days: 30))), BackupReminder.none);
    expect(
      of(now.subtract(const Duration(days: 30, minutes: 1))),
      BackupReminder.stale,
    );
    expect(of(now.subtract(const Duration(days: 200))), BackupReminder.stale);
  });

  test('a backup dated in the future (clock moved back) counts as recent', () {
    expect(of(now.add(const Duration(days: 3))), BackupReminder.none);
  });
}
