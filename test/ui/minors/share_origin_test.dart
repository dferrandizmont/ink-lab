import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/ui/pages/settings/backup_section.dart';
import 'package:ink_lab/ui/share/share_sink.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/fake_backup_file_io.dart';
import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';
import 'chart_card_support.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final bool sheet in <bool>[false, true]) {
    testWidgets('the share popover of the chart points at its button: '
        '${sheet ? 'one sheet' : 'detailed'}', (WidgetTester tester) async {
      final FakeShareSink sink = FakeShareSink();
      await pumpCollection(tester, sink, width: 1024, height: 1366);
      await tapOn(tester, byName('collection-chart'));
      if (sheet) {
        await tapOn(tester, find.text(l10n.collectionChartOneSheet));
      }
      await tester.ensureVisible(byName('collection-chart-share'));
      await tester.pumpAndSettle();
      final Rect button = tester.getRect(byName('collection-chart-share'));
      await tester.tap(byName('collection-chart-share'));
      await tester.pump();
      await until(tester, () => sink.origins.isNotEmpty);
      expect(sink.origins.single, button);
    });
  }

  testWidgets('the share popover of the backup points at its button', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 1366);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final FakeBackupFileIo io = FakeBackupFileIo();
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
    final Finder save = byName('settings-backup-file-save');
    final Rect button = tester.getRect(save);
    await tester.tap(save);
    await until(tester, () => io.sharedBytes != null);
    expect(io.origins.single, button);
  });

  testWidgets('the origin stays inside the window', (
    WidgetTester tester,
  ) async {
    // The window of the test engine is 800 x 600 logical pixels.
    const Rect fallback = Rect.fromLTWH(400, 599, 1, 1);

    expect(systemShareOrigin(), fallback);
    expect(
      systemShareOrigin(const Rect.fromLTWH(10, 20, 100, 48)),
      const Rect.fromLTWH(10, 20, 100, 48),
    );
    // Partly scrolled away: the visible part. All of it: the fallback.
    expect(
      systemShareOrigin(const Rect.fromLTWH(10, 580, 100, 48)),
      const Rect.fromLTRB(10, 580, 110, 600),
    );
    expect(systemShareOrigin(const Rect.fromLTWH(10, 1200, 100, 48)), fallback);
  });

  test('the fake sink records what it was given', () async {
    final FakeShareSink sink = FakeShareSink();
    await sink.shareFile(
      Uint8List(0),
      name: 'a',
      mimeType: 'application/pdf',
      origin: const Rect.fromLTWH(1, 2, 3, 4),
    );
    expect(sink.origins.single, const Rect.fromLTWH(1, 2, 3, 4));
  });
}
