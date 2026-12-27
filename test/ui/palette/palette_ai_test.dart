import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ui/pages/diary/artwork_entry_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ink_lab/ai/ai.dart';
import 'package:ink_lab/app_scope.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/data/data.dart';
import 'package:ink_lab/ui/pages/palette/palette_base_picker_sheet.dart';
import 'package:ink_lab/ui/pages/palette/palette_suggestion_row.dart';

import '../../ai/ai_test_support.dart';
import '../../ai/fake_on_device_platform.dart';
import '../../support/l10n.dart';
import 'palette_test_support.dart';

const String _key = 'sk-or-v1-abcdef0123456789abcdef0123456789';

/// Pumps the palette page with an AI scope configured as requested.
Future<AppScope> pumpAi(
  WidgetTester tester, {
  required bool enabled,
  required bool withKey,
  http.Client? client,
  String textModel = 'model-a',
  OnDeviceAiPlatform? onDevice,
  Future<void> Function(AppScope)? setup,
}) async {
  final secrets = InMemorySecretStore(
    withKey ? <String, String>{openRouterApiKeyName: _key} : null,
  );
  final repo = StoredAiSettingsRepository(InMemoryKeyValueStore());
  await repo.replace(
    AiSettings(
      enabled: enabled,
      provider: AiProvider.openRouter,
      textModel: textModel,
    ),
  );
  final service = AiService(
    aiSettings: repo,
    secrets: secrets,
    onDevice: onDevice,
    clientFactory: () =>
        client ?? MockClient((_) async => completionResponse('{}')),
  );
  return pumpPalette(
    tester,
    secrets: secrets,
    aiSettings: repo,
    aiService: service,
    setup: setup,
  );
}

Finder get _aiButton =>
    find.byKey(const ValueKey<String>('palette-suggest-ai'));

/// A transport that echoes back the first candidate code from the prompt.
MockClient _echoCandidateClient({
  String role = 'Shadow',
  String reason = 'deep',
  List<String>? models,
  int count = 1,
}) => MockClient((request) async {
  final body = jsonDecode(request.body) as Map<String, dynamic>;
  models?.add(body['model'] as String);
  final messages = body['messages'] as List;
  final prompt = (messages.last as Map)['content'] as String;
  final codes = prompt
      .split('AVAILABLE_COLORS=')
      .last
      .split(',')
      .take(count)
      .map((entry) => entry.split('#').first);
  return completionResponse(
    paletteJson([
      for (final code in codes) {'code': code, 'role': role, 'reason': reason},
    ]),
  );
});

/// Pumps the palette page with the on-device provider and no key at all.
Future<AppScope> pumpOnDevice(
  WidgetTester tester, {
  required FakeOnDevicePlatform platform,
  bool enabled = true,
}) async {
  final secrets = InMemorySecretStore();
  final repo = StoredAiSettingsRepository(InMemoryKeyValueStore());
  await repo.replace(
    AiSettings(enabled: enabled, provider: AiProvider.onDevice),
  );
  final service = AiService(
    aiSettings: repo,
    secrets: secrets,
    clientFactory: () => throw StateError('on-device must not use HTTP'),
    onDevice: platform,
  );
  return pumpPalette(
    tester,
    secrets: secrets,
    aiSettings: repo,
    aiService: service,
  );
}

void main() {
  testWidgets('online AI shows the custom marker notices for both routes', (
    tester,
  ) async {
    MarkerBrand.debugOfferCustom = true;
    addTearDown(() => MarkerBrand.debugOfferCustom = null);
    final platform = FakeOnDevicePlatform();
    final models = <String>[];
    await pumpAi(
      tester,
      enabled: true,
      withKey: true,
      onDevice: platform,
      client: _echoCandidateClient(models: models),
      setup: (scope) async {
        scope.markers.customMarkers = customPaletteSource();
        await scope.settings.setOwnedMarkerCodes({
          'custom:$customFixtureCode',
          'custom:$customCompanionCode',
        });
        await scope.settings.setScope(BrandScope.mixedBrands);
      },
    );

    await chooseBase(tester, 'B08', brand: MarkerBrand.ohuhuOahu);
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();
    expect(find.text(l10n.paletteCustomNotSent), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('palette-ai-badge')),
      findsOneWidget,
    );
    expect(models, ['model-a']);

    await chooseBase(tester, customFixtureCode, brand: MarkerBrand.custom);
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();
    expect(find.text(l10n.paletteCustomLocal), findsOneWidget);
    expect(find.text(l10n.paletteCustomNotSent), findsNothing);
    expect(find.textContaining('AI unavailable'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('palette-ai-badge')),
      findsNothing,
    );
    expect(rowCodes(tester), isNotEmpty);
    expect(models, ['model-a']);
    expect(platform.statusCalls, 0);
    expect(platform.prompts, isEmpty);
  });

  testWidgets(
    'mixed AI request carries brands and undo restores the prior AI state',
    (tester) async {
      final prompts = <String>[];
      final scope = await pumpAi(
        tester,
        enabled: true,
        withKey: true,
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final last =
              (body['messages'] as List<dynamic>).last as Map<String, dynamic>;
          final prompt = last['content'] as String;
          prompts.add(prompt);
          final codes = prompt
              .split('AVAILABLE_COLORS=')
              .last
              .split(',')
              .take(3)
              .map((c) => c.split('#').first);
          return completionResponse(
            paletteJson([
              for (final c in codes)
                {'code': c, 'role': 'Shadow', 'reason': 'Depth'},
            ]),
          );
        }),
      );
      await scope.settings.setOwnedMarkerCodes({'decotime:91', 'decotime:92'});
      await scope.settings.setScope(BrandScope.mixedBrands);
      await tester.pumpAndSettle();
      await chooseBase(tester, 'B08', brand: MarkerBrand.ohuhuOahu);
      final before = [
        for (final r in tester.widgetList<PaletteSuggestionRow>(
          find.byType(PaletteSuggestionRow),
        ))
          r.suggestion.toJson(),
      ];
      await tester.tap(_aiButton);
      await tester.pumpAndSettle();
      expect(prompts.single, contains('DECOTIME:'));
      expect(prompts.single, contains('BASE_CODE=OHUHU_OAHU:B08'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('palette-ai-badge')),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.paletteUndoButton));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('palette-ai-badge')),
        findsNothing,
      );
      expect([
        for (final r in tester.widgetList<PaletteSuggestionRow>(
          find.byType(PaletteSuggestionRow),
        ))
          r.suggestion.toJson(),
      ], before);
      await tester.tap(_aiButton);
      await tester.pumpAndSettle();
      final badge = tester
          .widget<Text>(find.byKey(const ValueKey<String>('palette-ai-badge')))
          .data;
      await tester.tap(
        find.byKey(const ValueKey<String>('palette-regenerate')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.paletteUndoButton));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('palette-ai-badge')),
            )
            .data,
        badge,
      );
    },
  );
  testWidgets(
    'a change of collection drops the AI answer that was on its way',
    (WidgetTester tester) async {
      final Completer<http.Response> answer = Completer<http.Response>();
      final scope = await pumpAi(
        tester,
        enabled: true,
        withKey: true,
        client: MockClient((_) => answer.future),
      );
      await chooseBase(tester, 'B08');
      // A marker the user owns that is not in the palette: a valid answer.
      await openBaseSheet(tester);
      final List<MarkerColor> owned = tester
          .widget<PaletteBasePickerSheet>(find.byType(PaletteBasePickerSheet))
          .markers;
      await closeSheet(tester);
      final String code = owned
          .map((c) => c.newCode)
          .firstWhere((c) => c != 'B08' && !rowCodes(tester).contains(c));
      await tester.tap(_aiButton);
      await tester.pump();
      expect(find.text(l10n.paletteSuggestAiLoading), findsOneWidget);

      // The collection changes while the model is thinking.
      await scope.settings.setOwnedMarkerCodes({'decotime:91'});
      await tester.pumpAndSettle();
      expect(find.text(l10n.paletteSuggestAiLoading), findsNothing);
      final List<String> rebuilt = rowCodes(tester);

      // The answer was asked of the old collection: it is not applied.
      answer.complete(
        completionResponse(
          paletteJson([
            {'code': code, 'role': 'Shadow', 'reason': 'deep'},
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(rowCodes(tester), rebuilt);
      expect(
        find.byKey(const ValueKey<String>('palette-ai-badge')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('palette-changed')),
        findsNothing,
      );
    },
  );

  testWidgets('AI off: opening the palette never reaches the on-device model', (
    WidgetTester tester,
  ) async {
    final FakeOnDevicePlatform platform = FakeOnDevicePlatform();
    await pumpOnDevice(tester, platform: platform, enabled: false);
    await tester.pumpAndSettle();

    expect(_aiButton, findsNothing);
    expect(platform.statusCalls, 0);
    expect(platform.downloads, 0);
    expect(platform.prompts, isEmpty);
  });

  testWidgets('settings edits other than on/off or provider do not re-probe', (
    WidgetTester tester,
  ) async {
    final FakeOnDevicePlatform platform = FakeOnDevicePlatform();
    final AppScope scope = await pumpOnDevice(tester, platform: platform);
    await tester.pumpAndSettle();
    final int initial = platform.statusCalls;
    expect(initial, greaterThan(0));

    await scope.aiSettings.replace(
      scope.aiSettings.value.copyWith(temperature: 0.2),
    );
    await tester.pumpAndSettle();
    expect(platform.statusCalls, initial);

    await scope.aiSettings.replace(
      scope.aiSettings.value.copyWith(provider: AiProvider.local),
    );
    await tester.pumpAndSettle();
    await scope.aiSettings.replace(
      scope.aiSettings.value.copyWith(provider: AiProvider.onDevice),
    );
    await tester.pumpAndSettle();
    expect(platform.statusCalls, greaterThan(initial));
  });

  testWidgets('on-device: the button needs a ready model, not a key', (
    WidgetTester tester,
  ) async {
    await pumpOnDevice(
      tester,
      platform: FakeOnDevicePlatform(
        currentStatus: OnDeviceStatus.downloadable,
      ),
    );

    expect(_aiButton, findsNothing);
  });

  testWidgets('on-device: suggesting tags the result AI · on-device', (
    WidgetTester tester,
  ) async {
    await pumpOnDevice(
      tester,
      platform: FakeOnDevicePlatform(
        responder: (prompt) {
          // The on-device prompt lists "CODE | name | #hex" lines and asks for
          // "exactly N items": answer with N of them, a full palette.
          final lines = prompt.split('\n');
          final size = int.parse(
            RegExp(r'exactly (\d+) items').firstMatch(prompt)!.group(1)!,
          );
          final codes = lines
              .skip(lines.indexWhere((l) => l.startsWith('COLORS')) + 1)
              .takeWhile((l) => !l.startsWith('FORMAT'))
              .take(size)
              .map((l) => l.split(' | ').first);
          return paletteJson([
            for (final code in codes)
              {'code': code, 'role': 'Shadow', 'reason': 'deep'},
          ]);
        },
      ),
    );

    await chooseBase(tester, 'B08');
    expect(_aiButton, findsOneWidget);
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();

    final badge = tester.widget<Text>(
      find.byKey(const ValueKey<String>('palette-ai-badge')),
    );
    expect(badge.data, 'AI · on-device');
  });

  testWidgets('the AI button is hidden while the AI is disabled', (
    WidgetTester tester,
  ) async {
    await pumpAi(tester, enabled: false, withKey: true);

    expect(_aiButton, findsNothing);
  });

  testWidgets('the AI button is hidden without a key', (
    WidgetTester tester,
  ) async {
    await pumpAi(tester, enabled: true, withKey: false);

    expect(_aiButton, findsNothing);
  });

  testWidgets('the AI button is shown when enabled with a key', (
    WidgetTester tester,
  ) async {
    await pumpAi(tester, enabled: true, withKey: true);

    expect(_aiButton, findsOneWidget);
  });

  testWidgets('suggesting with AI marks the result as AI', (
    WidgetTester tester,
  ) async {
    await pumpAi(
      tester,
      enabled: true,
      withKey: true,
      client: _echoCandidateClient(),
    );

    await chooseBase(tester, 'B08');
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('palette-ai-badge')),
      findsOneWidget,
    );
    expect(find.textContaining('Combinations ('), findsOneWidget);
    final markerIds = [
      'ohuhu_oahu:B08',
      for (final code in rowCodes(tester)) 'ohuhu_oahu:$code',
    ];
    await tapResultItem(tester, 'palette-diary');
    expect(
      tester
          .widget<ArtworkEntryPage>(find.byType(ArtworkEntryPage))
          .initialMarkerIds,
      markerIds,
    );
    await closeSheet(tester);
    expect(
      find.byKey(const ValueKey<String>('palette-ai-badge')),
      findsOneWidget,
    );
  });

  testWidgets('an AI failure falls back to the local result with its message', (
    WidgetTester tester,
  ) async {
    await pumpAi(
      tester,
      enabled: true,
      withKey: true,
      client: MockClient((_) async => errorResponse('no', 401)),
    );

    await chooseBase(tester, 'B08');
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('palette-ai-badge')),
      findsNothing,
    );
    expect(find.textContaining('AI unavailable'), findsOneWidget);
    expect(find.textContaining('Combinations ('), findsOneWidget);
  });

  testWidgets('each suggestion reads the current model, not the one at init', (
    WidgetTester tester,
  ) async {
    final models = <String>[];
    final scope = await pumpAi(
      tester,
      enabled: true,
      withKey: true,
      client: _echoCandidateClient(models: models),
    );

    await chooseBase(tester, 'B08');
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();
    expect(models, ['model-a']);

    // The user changes the model in Settings while this page stays alive.
    await scope.aiSettings.setTextModel('model-b');
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();

    expect(models, ['model-a', 'model-b']);
    expect(find.textContaining('model-b'), findsOneWidget);
  });

  testWidgets('the AI tag shows the short model name and goes on regenerate', (
    WidgetTester tester,
  ) async {
    await pumpAi(
      tester,
      enabled: true,
      withKey: true,
      textModel: 'google/gemini-2.5-flash-lite:free',
      client: _echoCandidateClient(count: 4),
    );

    await chooseBase(tester, 'B08');
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();

    final badge = find.byKey(const ValueKey<String>('palette-ai-badge'));
    expect(badge, findsOneWidget);
    expect(tester.widget<Text>(badge).data, 'AI · gemini-2.5-flash-lite');

    await tester.tap(find.byKey(const ValueKey<String>('palette-regenerate')));
    await tester.pumpAndSettle();

    expect(badge, findsNothing);
  });

  testWidgets('a short AI answer is completed and the tag says so', (
    WidgetTester tester,
  ) async {
    await pumpAi(
      tester,
      enabled: true,
      withKey: true,
      client: _echoCandidateClient(),
    );

    await chooseBase(tester, 'B08');
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();

    final badge = find.byKey(const ValueKey<String>('palette-ai-badge'));
    expect(
      tester.widget<Text>(badge).data,
      'AI + colour theory · model-a · 1/4',
    );
    expect(find.textContaining('AI unavailable'), findsNothing);
  });

  testWidgets('a row shows the model role and a reason without its prefix', (
    WidgetTester tester,
  ) async {
    await pumpAi(
      tester,
      enabled: true,
      withKey: true,
      client: _echoCandidateClient(
        role: 'highlight',
        reason: 'Highlight: A darker, more saturated tone',
      ),
    );

    await chooseBase(tester, 'B08');
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();

    expect(find.text('HIGHLIGHT'), findsOneWidget);
    expect(find.text('A darker, more saturated tone'), findsOneWidget);
    expect(find.textContaining('Highlight:'), findsNothing);
    // The old role-from-reason guess ("darker" means shadow) is not used.
    // The rows that complete the answer keep their own roles.
    final Finder row = find.ancestor(
      of: find.text('A darker, more saturated tone'),
      matching: find.byType(PaletteSuggestionRow),
    );
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text('SHADOW')),
      findsNothing,
    );
  });

  testWidgets('long reasons wrap to three lines and expand on tap', (
    WidgetTester tester,
  ) async {
    final reason = List.filled(40, 'soft').join(' ');
    await pumpAi(
      tester,
      enabled: true,
      withKey: true,
      client: _echoCandidateClient(reason: reason),
    );

    await chooseBase(tester, 'B08');
    await tester.tap(_aiButton);
    await tester.pumpAndSettle();

    final why = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('palette-row-why-'),
    );
    // The model's own row comes first; colour theory completes the rest.
    expect(tester.widget<Text>(why.first).maxLines, 3);
    await tester.tap(why.first);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(why.first).maxLines, isNull);
    await tester.tap(why.first);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(why.first).maxLines, 3);
  });
}
