import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/ui/pages/settings/backup_section.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/fake_backup_file_io.dart';
import '../../support/l10n.dart';

MarkerRepository _markers() =>
    MarkerRepository(loadAsset: (String path) => File(path).readAsStringSync());

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// The day the tests run on.
final DateTime _today = DateTime(2026, 11, 6, 12);

class _Env {
  _Env(this.scope, this.io);
  final AppScope scope;
  final FakeBackupFileIo io;
}

Future<_Env> _pump(
  WidgetTester tester, {
  bool diaryEntry = false,
  bool savedPalette = false,
  DateTime? lastBackup,
  Locale locale = const Locale('en'),
  double width = 390,
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = Size(width, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final FakeBackupFileIo io = FakeBackupFileIo();
  final AppScope scope = AppScope.inMemory(
    markers: _markers(),
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: brightness == Brightness.dark
          ? AppTheme.dark()
          : AppTheme.light(),
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Builder(
            builder: (BuildContext context) => BackupSection(
              scope: AppScope.of(context),
              fileIo: io,
              now: () => _today,
            ),
          ),
        ),
      ),
    ),
  );
  if (lastBackup != null) await scope.settings.setLastBackupAt(lastBackup);
  if (diaryEntry) {
    await scope.artworkDiary.save(
      ArtworkEntry(
        id: 'e1',
        title: 'Sky',
        date: DateTime(2026, 11, 1),
        photos: const <String>[],
        createdAtEpochMs: 1,
      ),
    );
  }
  if (savedPalette) {
    await scope.savedPalettes.save(
      SavedPalette(
        id: 'p1',
        name: 'Dusk',
        baseCode: 'B1',
        baseName: 'Blue',
        mode: PaletteMode.analogous,
        paletteSize: 2,
        createdAtEpochMs: 1,
        colorCodes: const <String>['B1', 'B2'],
      ),
    );
  }
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  return _Env(scope, io);
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('the status and the explanation come before the buttons', (
    WidgetTester tester,
  ) async {
    await _pump(tester, diaryEntry: true);
    final double status = tester.getTopLeft(_key('settings-backup-last')).dy;
    final double caption = tester
        .getTopLeft(_key('settings-backup-file-caption'))
        .dy;
    final double save = tester.getTopLeft(_key('settings-backup-file-save')).dy;
    final double restore = tester
        .getTopLeft(_key('settings-backup-file-restore'))
        .dy;
    expect(status, lessThan(caption));
    expect(caption, lessThan(save));
    expect(save, lessThan(restore));
  });

  testWidgets('with no backup it says so; no data means no hint', (
    WidgetTester tester,
  ) async {
    await _pump(tester);
    expect(find.text(l10n.settingsNoBackupYet), findsOneWidget);
    expect(_key('settings-backup-reminder'), findsNothing);
  });

  testWidgets('data and no backup yet: the gentle hint shows', (
    WidgetTester tester,
  ) async {
    await _pump(tester, diaryEntry: true);
    expect(find.text(l10n.settingsNoBackupYet), findsOneWidget);
    expect(find.text(l10n.settingsBackupReminderNever), findsOneWidget);
    // Inline text only: no dialog, no snackbar.
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a saved palette counts as data too', (
    WidgetTester tester,
  ) async {
    await _pump(tester, savedPalette: true);
    expect(find.text(l10n.settingsBackupReminderNever), findsOneWidget);
  });

  testWidgets('shows the date, and no hint, for a recent backup', (
    WidgetTester tester,
  ) async {
    final DateTime last = _today.subtract(const Duration(days: 5));
    await _pump(tester, diaryEntry: true, lastBackup: last);
    expect(find.text(l10n.settingsLastBackup(last)), findsOneWidget);
    expect(find.text(l10n.settingsNoBackupYet), findsNothing);
    expect(_key('settings-backup-reminder'), findsNothing);
  });

  testWidgets('a backup older than 30 days brings the hint back', (
    WidgetTester tester,
  ) async {
    final DateTime last = _today.subtract(const Duration(days: 31));
    await _pump(tester, savedPalette: true, lastBackup: last);
    expect(find.text(l10n.settingsLastBackup(last)), findsOneWidget);
    expect(find.text(l10n.settingsBackupReminderOld), findsOneWidget);
    expect(find.text(l10n.settingsBackupReminderNever), findsNothing);
  });

  testWidgets('an old backup but no data: no hint', (WidgetTester tester) async {
    await _pump(
      tester,
      lastBackup: _today.subtract(const Duration(days: 90)),
    );
    expect(_key('settings-backup-reminder'), findsNothing);
  });

  testWidgets('saving a backup file stores the date and clears the hint', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester, diaryEntry: true);
    expect(find.text(l10n.settingsBackupReminderNever), findsOneWidget);

    await tester.tap(_key('settings-backup-file-save'));
    await settleBackupWork(tester);

    expect(env.scope.settings.lastBackupAt, _today);
    expect(find.text(l10n.settingsLastBackup(_today)), findsOneWidget);
    expect(_key('settings-backup-reminder'), findsNothing);
  });

  testWidgets('a share sheet closed without choosing keeps the old state', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester, diaryEntry: true);
    env.io.shareCompleted = false;

    await tester.tap(_key('settings-backup-file-save'));
    await settleBackupWork(tester);

    expect(env.io.sharedName, isNotNull);
    expect(env.scope.settings.lastBackupAt, isNull);
    expect(find.text(l10n.settingsNoBackupYet), findsOneWidget);
    expect(find.text(l10n.settingsBackupReminderNever), findsOneWidget);
  });

  testWidgets('a failed backup does not store a date', (
    WidgetTester tester,
  ) async {
    final _Env env = await _pump(tester, diaryEntry: true);
    env.io.shareError = const FileSystemException('disk full');

    await tester.tap(_key('settings-backup-file-save'));
    await settleBackupWork(tester);

    expect(env.scope.settings.lastBackupAt, isNull);
    expect(find.text(l10n.settingsBackupFileSaveFailed), findsOneWidget);
  });

  group('layout', () {
    for (final Brightness brightness in Brightness.values) {
      for (final double width in <double>[360, 412]) {
        for (final double scale in <double>[1.0, 1.3]) {
          testWidgets(
            'the status and the hint fit at ${width.toInt()} dp x$scale '
            '${brightness.name} in all six languages',
            (WidgetTester tester) async {
              for (final Locale locale in AppLocalizations.supportedLocales) {
                await _pump(
                  tester,
                  diaryEntry: true,
                  lastBackup: _today.subtract(const Duration(days: 40)),
                  locale: locale,
                  width: width,
                  textScale: scale,
                  brightness: brightness,
                );
                expect(
                  tester.takeException(),
                  isNull,
                  reason: '${locale.languageCode} $width x$scale',
                );
                expect(_key('settings-backup-last'), findsOneWidget);
                expect(_key('settings-backup-reminder'), findsOneWidget);
                expect(
                  tester.getRect(_key('settings-backup-reminder')).right,
                  lessThanOrEqualTo(width),
                );
              }
            },
          );
        }
      }
    }
  });
}
