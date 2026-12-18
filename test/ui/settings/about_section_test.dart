import 'package:flutter/foundation.dart' show LicenseEntry, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/app_licenses.dart';
import 'package:ink_lab/core/app_version.dart';
import 'package:ink_lab/core/error_log.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/settings/about_section.dart';
import 'package:ink_lab/ui/theme/app_theme.dart';

import '../../support/fake_share_sink.dart';
import '../../support/l10n.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

ErrorLog _log() => ErrorLog(
  storage: MemoryErrorLogStorage(),
  appVersion: appVersion,
  platform: 'android (Linux 5.10)',
);

Future<void> _pump(
  WidgetTester tester, {
  ErrorLog? errorLog,
  ReviewPrompt? reviewPrompt,
  Future<bool> Function(Uri uri)? launchEmail,
  FakeShareSink? shareSink,
  void Function(BuildContext context)? showLicences,
  Locale locale = const Locale('en'),
  double width = 390,
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = Size(width, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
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
          child: AboutSection(
            errorLog: errorLog,
            reviewPrompt: reviewPrompt,
            launchEmail: launchEmail,
            shareSink: shareSink,
            showLicences: showLicences,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// A store with nothing behind it: only here so the rating row shows.
class _NoStore implements StoreReviewer {
  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<void> requestReview() async {}

  @override
  Future<void> openStoreListing() async {}
}

ReviewPrompt _prompt() => ReviewPrompt(
  settings: StoredAppSettingsRepository(
    InMemoryKeyValueStore(),
    initial: AppSettingsState(onboardingCompleted: true),
  ),
  reviewer: _NoStore(),
  appVersion: appVersion,
  hasOwnData: () => false,
);

void main() {
  setUpAll(loadAppFonts);

  group('licences', () {
    testWidgets('the row opens Flutter licence page with the app details', (
      WidgetTester tester,
    ) async {
      await _pump(tester);
      expect(find.text(l10n.settingsLicences), findsOneWidget);

      await tester.tap(_key('settings-licences'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(LicensePage), findsOneWidget);
      expect(find.text('Ink Lab'), findsWidgets);
      expect(find.text(appVersion), findsWidgets);
      expect(find.text(l10n.settingsLicencesLegalese), findsOneWidget);
    });

    testWidgets('a custom opener replaces the page', (
      WidgetTester tester,
    ) async {
      int opened = 0;
      await _pump(tester, showLicences: (_) => opened++);
      await tester.tap(_key('settings-licences'));
      await tester.pump();
      expect(opened, 1);
      expect(find.byType(LicensePage), findsNothing);
    });

    test('the bundled fonts register one licence each, read from assets',
        () async {
      LicenseRegistry.reset();
      final List<String> requested = <String>[];
      final int before = await LicenseRegistry.licenses.length;
      registerBundledLicences(
        loadString: (String asset) async {
          requested.add(asset);
          return 'Licence text of $asset';
        },
      );
      final List<LicenseEntry> entries = await LicenseRegistry.licenses.toList();

      expect(entries.length, before + 7);
      expect(
        requested,
        containsAll(<String>[
          'assets/fonts/LICENSE-OFL.md',
          'assets/fonts/OFL-Archivo.txt',
          'assets/fonts/OFL-JetBrainsMono.txt',
          'assets/licenses/zxing-cpp-LICENSE.txt',
          'assets/licenses/zint-LICENSE.txt',
          'assets/licenses/zueci-LICENSE.txt',
          'assets/licenses/stb-LICENSE.txt',
        ]),
      );
      final Iterable<LicenseEntry> fonts = entries.where(
        (LicenseEntry e) =>
            e.packages.contains('Inter') ||
            e.packages.contains('Archivo') ||
            e.packages.contains('JetBrains Mono'),
      );
      expect(fonts, hasLength(3));
    });

    test('a licence file that cannot be read is skipped', () async {
      LicenseRegistry.reset();
      final int before = await LicenseRegistry.licenses.length;
      registerBundledLicences(
        loadString: (String asset) async => throw StateError('missing'),
        licences: bundledFontLicences.take(1).toList(),
      );
      expect(await LicenseRegistry.licenses.length, before);
    });
  });

  group('feedback', () {
    testWidgets('opens a mailto with the version, platform and system only', (
      WidgetTester tester,
    ) async {
      final List<Uri> launched = <Uri>[];
      await _pump(
        tester,
        launchEmail: (Uri uri) async {
          launched.add(uri);
          return true;
        },
      );
      await tester.tap(_key('settings-feedback'));
      await tester.pumpAndSettle();

      expect(launched, hasLength(1));
      final Uri uri = launched.single;
      expect(uri.scheme, 'mailto');
      expect(uri.path, 'inklab@mainshai.com');
      expect(uri.queryParameters['subject'], 'Ink Lab $appVersion feedback');
      final String body = uri.queryParameters['body']!;
      expect(body, contains('App version: $appVersion'));
      expect(body, contains('Platform: '));
      expect(body, contains('System version: '));
      // Three technical lines and nothing else but the empty space to write.
      expect(
        body.split('\n').where((String l) => l.trim().isNotEmpty),
        hasLength(4),
      );
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('no mail app: the address is copied and a snackbar says so', (
      WidgetTester tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map<dynamic, dynamic>)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _pump(tester, launchEmail: (Uri uri) async => false);

      await tester.tap(_key('settings-feedback'));
      await tester.pumpAndSettle();

      expect(copied, 'inklab@mainshai.com');
      expect(
        find.text(l10n.settingsFeedbackNoMail('inklab@mainshai.com')),
        findsOneWidget,
      );
    });

    testWidgets('a launcher that throws falls back the same way', (
      WidgetTester tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map<dynamic, dynamic>)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _pump(
        tester,
        launchEmail: (Uri uri) async => throw PlatformException(code: 'x'),
      );
      await tester.tap(_key('settings-feedback'));
      await tester.pumpAndSettle();
      expect(copied, 'inklab@mainshai.com');
      expect(
        find.text(l10n.settingsFeedbackNoMail('inklab@mainshai.com')),
        findsOneWidget,
      );
    });
  });

  group('error log rows', () {
    testWidgets('are absent without a log and with an empty log', (
      WidgetTester tester,
    ) async {
      await _pump(tester);
      expect(_key('settings-error-log-share'), findsNothing);
      expect(_key('settings-error-log-clear'), findsNothing);

      await _pump(tester, errorLog: _log());
      expect(_key('settings-error-log-share'), findsNothing);
      expect(_key('settings-error-log-clear'), findsNothing);
      expect(find.text(l10n.settingsErrorLogShare), findsNothing);
    });

    testWidgets('appear when an error is recorded and go when it is cleared', (
      WidgetTester tester,
    ) async {
      final ErrorLog log = _log();
      await _pump(tester, errorLog: log);
      expect(_key('settings-error-log-share'), findsNothing);

      await log.record(StateError('boom'), StackTrace.empty);
      await tester.pumpAndSettle();
      expect(_key('settings-error-log-share'), findsOneWidget);
      expect(_key('settings-error-log-clear'), findsOneWidget);
      expect(find.text(l10n.settingsErrorLogShare), findsOneWidget);
      expect(find.text(l10n.settingsErrorLogClear), findsOneWidget);

      await tester.tap(_key('settings-error-log-clear'));
      await tester.pumpAndSettle();
      expect(_key('settings-error-log-share'), findsNothing);
      expect(_key('settings-error-log-clear'), findsNothing);
      expect(find.text(l10n.settingsErrorLogCleared), findsOneWidget);
      expect(await log.read(), isEmpty);
    });

    testWidgets('are there at start when the log already holds text', (
      WidgetTester tester,
    ) async {
      final MemoryErrorLogStorage storage = MemoryErrorLogStorage()
        ..current = 'older entry\n';
      final ErrorLog log = ErrorLog(
        storage: storage,
        appVersion: appVersion,
        platform: 'android',
      );
      await log.refresh();
      await _pump(tester, errorLog: log);
      expect(_key('settings-error-log-share'), findsOneWidget);
    });

    testWidgets('sharing hands the whole log to the share sheet as a file', (
      WidgetTester tester,
    ) async {
      final ErrorLog log = _log();
      final FakeShareSink sink = FakeShareSink();
      await _pump(tester, errorLog: log, shareSink: sink);
      await log.record(StateError('shared boom'), StackTrace.empty);
      await tester.pumpAndSettle();

      await tester.tap(_key('settings-error-log-share'));
      await tester.pumpAndSettle();

      expect(sink.sharedTexts, hasLength(1));
      expect(sink.sharedTexts.single.name, 'ink-lab-error-log.txt');
      expect(sink.sharedTexts.single.text, contains('Bad state: shared boom'));
      expect(sink.subjects.single, 'Ink Lab $appVersion error log');
      // Sharing does not clear it.
      expect(_key('settings-error-log-share'), findsOneWidget);
    });

    testWidgets('a share sheet that fails shows a message', (
      WidgetTester tester,
    ) async {
      final ErrorLog log = _log();
      await _pump(tester, errorLog: log, shareSink: FakeShareSink(fail: true));
      await log.record(StateError('x'), StackTrace.empty);
      await tester.pumpAndSettle();

      await tester.tap(_key('settings-error-log-share'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.settingsErrorLogShareFailed), findsOneWidget);
    });
  });

  group('layout', () {
    for (final Brightness brightness in Brightness.values) {
      for (final double width in <double>[360, 412]) {
        for (final double scale in <double>[1.0, 1.3]) {
          testWidgets(
            'every row fits at ${width.toInt()} dp x$scale ${brightness.name} '
            'in all six languages',
            (WidgetTester tester) async {
              for (final Locale locale in AppLocalizations.supportedLocales) {
                final ErrorLog log = _log();
                await _pump(
                  tester,
                  errorLog: log,
                  reviewPrompt: _prompt(),
                  locale: locale,
                  width: width,
                  textScale: scale,
                  brightness: brightness,
                );
                await log.record(StateError('x'), StackTrace.empty);
                await tester.pumpAndSettle();
                final AppLocalizations t = lookupAppLocalizations(locale);
                expect(find.text(t.settingsLicences), findsOneWidget);
                expect(find.text(t.settingsSendFeedback), findsOneWidget);
                expect(find.text(t.settingsRateApp), findsOneWidget);
                expect(find.text(t.settingsRateAppSubtitle), findsOneWidget);
                expect(find.text(t.settingsErrorLogShare), findsOneWidget);
                expect(find.text(t.settingsErrorLogClear), findsOneWidget);
                expect(
                  tester.takeException(),
                  isNull,
                  reason: '${locale.languageCode} $width x$scale',
                );
                // Nothing runs off the card on the right.
                for (final String key in <String>[
                  'settings-licences',
                  'settings-feedback',
                  'settings-rate',
                  'settings-error-log-share',
                  'settings-error-log-clear',
                ]) {
                  expect(tester.getRect(_key(key)).right, lessThanOrEqualTo(width));
                }
              }
            },
          );
        }
      }
    }
  });
}
