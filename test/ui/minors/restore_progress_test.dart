import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/ui/pages/settings/backup_file_io.dart';
import 'package:ink_lab/ui/pages/settings/backup_section.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';
import 'package:ink_lab/ui/widgets/ink_button.dart';

import '../../support/fake_backup_file_io.dart';
import '../../support/l10n.dart';

/// A picker that stays open until [choose] is completed.
class _OpenPicker extends FakeBackupFileIo {
  final Completer<BackupFilePick?> choose = Completer<BackupFilePick?>();

  @override
  Future<BackupFilePick?> pickBackup() {
    picks++;
    return choose.future;
  }
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

InkButton _button(WidgetTester tester, String key) =>
    tester.widget<InkButton>(_key(key));

Future<_OpenPicker> _openPicker(WidgetTester tester) async {
  final _OpenPicker io = _OpenPicker();
  final AppScope scope = AppScope.inMemory(
    markers: MarkerRepository(
      loadAsset: (String path) => File(path).readAsStringSync(),
    ),
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: testLocalizationsDelegates,
      supportedLocales: testSupportedLocales,
      theme: AppTheme.light(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Builder(
            builder: (BuildContext context) =>
                BackupSection(scope: AppScope.of(context), fileIo: io),
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(scope);
  await tester.pumpAndSettle();
  await tester.tap(_key('settings-backup-file-restore'));
  await tester.pump();
  return io;
}

void main() {
  testWidgets('nothing says it is restoring while the file is being chosen', (
    WidgetTester tester,
  ) async {
    final _OpenPicker io = await _openPicker(tester);

    expect(find.text(l10n.settingsBackupFileRestoring), findsNothing);
    expect(_button(tester, 'settings-backup-file-restore').loading, isFalse);
    // Still one thing at a time.
    expect(_button(tester, 'settings-backup-file-restore').onPressed, isNull);
    expect(_button(tester, 'settings-backup-file-save').onPressed, isNull);

    io.choose.complete(null);
    await tester.pumpAndSettle();
    expect(
      _button(tester, 'settings-backup-file-restore').onPressed,
      isNotNull,
    );
  });

  testWidgets('it says so once a file is chosen', (WidgetTester tester) async {
    final _OpenPicker io = await _openPicker(tester);
    final Completer<Uint8List> read = Completer<Uint8List>();
    io.choose.complete(
      BackupFilePick(name: 'a.zip', length: 4, read: () => read.future),
    );
    await tester.pump();

    expect(find.text(l10n.settingsBackupFileRestoring), findsOneWidget);
    expect(_button(tester, 'settings-backup-file-restore').loading, isTrue);

    read.complete(Uint8List.fromList(<int>[1, 2, 3, 4]));
    await tester.pumpAndSettle();
    expect(find.text(l10n.settingsBackupFileRestoring), findsNothing);
  });
}
