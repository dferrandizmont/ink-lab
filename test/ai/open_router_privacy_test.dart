import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ink_lab/ai/ai.dart';
import 'package:ink_lab/core/marker_repository.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_advisor.dart' as core;
import 'package:ink_lab/core/palette_generator.dart';
import 'package:ink_lab/data/data.dart';

import 'ai_test_support.dart';
import 'fake_on_device_platform.dart';

const _ownHex = '0a1b2d';
const _privateValues = [
  customFixtureCode,
  customFixtureName,
  customFixtureHex,
  customCompanionCode,
  customCompanionName,
  customCompanionHex,
  _ownHex,
];

void main() {
  final markers = MarkerRepository(
    loadAsset: (path) => File(path).readAsStringSync(),
  );
  final base = collection.first;
  final ohuhu = collection[1].withOwnHex(_ownHex);
  final deco = marker(
    '05',
    'aa2222',
  ).copyWith(brandId: MarkerBrand.decoTime.id);
  final decoBase = marker('07', '888888').copyWith(brandId: deco.brandId);
  late List<MarkerColor> custom;
  late MarkerColor customBase;
  late Scene scene;
  late FakeOnDevicePlatform platform;
  late List<String> bodies;
  late List<String> urls;
  late List<Map<String, String>> headers;

  setUpAll(() async {
    MarkerBrand.debugOfferCustom = true;
    markers.customMarkers = customPaletteSource();
    custom = await markers.loadColors(MarkerBrand.custom);
    customBase = custom.singleWhere(
      (color) => color.newCode == customFixtureCode,
    );
    scene = (await markers.loadScenes()).find('forestScene')!;
  });
  tearDownAll(() => MarkerBrand.debugOfferCustom = null);

  setUp(() {
    platform = FakeOnDevicePlatform();
    bodies = [];
    urls = [];
    headers = [];
  });

  core.PaletteAdvisorRequest request({
    MarkerBrand brand = MarkerBrand.ohuhuOahu,
    required List<MarkerColor> bundled,
    MarkerColor? baseColor,
    int size = 2,
  }) => core.PaletteAdvisorRequest(
    brand: brand,
    scope: BrandScope.mixedBrands,
    baseColor: baseColor,
    scenario: baseColor == null ? scene : null,
    paletteSize: size,
    availableColors: [...bundled, ...custom],
    activeSetIds: collectionSetIds,
    ownedMarkerCodes: {
      'decotime:05',
      'decotime:07',
      for (final color in custom) color.colorId,
    },
  );

  Future<PaletteAdvice> advise(
    core.PaletteAdvisorRequest request, {
    bool fail = false,
    AiProvider provider = AiProvider.openRouter,
    List<Map<String, String>> reply = const [],
    List<String> fallbacks = const [],
    Future<http.Response> Function(http.Request)? respond,
  }) async {
    final settings = StoredAiSettingsRepository(InMemoryKeyValueStore());
    await settings.replace(
      AiSettings(
        enabled: true,
        provider: provider,
        textModel: 'model-a',
        textFallbacks: fallbacks,
        autoFallback: true,
      ),
    );
    final service = AiService(
      aiSettings: settings,
      secrets: InMemorySecretStore({openRouterApiKeyName: 'fixture-key'}),
      onDevice: platform,
      clientFactory: () => MockClient((httpRequest) async {
        bodies.add(httpRequest.body);
        urls.add(httpRequest.url.toString());
        headers.add(Map<String, String>.of(httpRequest.headers));
        if (respond != null) return respond(httpRequest);
        return fail
            ? errorResponse('rejected', 401)
            : completionResponse(paletteJson(reply));
      }),
    );
    addTearDown(service.dispose);
    final result = await (await service.buildAdvisor()).advise(request);
    if (provider == AiProvider.openRouter) {
      expect(platform.statusCalls, 0);
      expect(platform.prompts, isEmpty);
      expect(platform.downloads, 0);
    }
    return result;
  }

  const customReply = [
    {'code': 'CUSTOM:$customFixtureCode', 'reason': 'Private brand code'},
    {'code': customFixtureCode, 'reason': 'Private bare code'},
    {'code': customFixtureName, 'reason': 'Private name'},
    {'code': '#$customFixtureHex', 'reason': 'Private hex'},
  ];

  void expectNoPrivateValues() {
    final List<String> recorded = <String>[
      ...bodies,
      ...urls,
      for (final Map<String, String> requestHeaders in headers)
        ...requestHeaders.entries.map(
          (entry) => '${entry.key}: ${entry.value}',
        ),
    ];
    for (final String raw in recorded) {
      for (final String privateValue in [..._privateValues, 'custom']) {
        expect(
          raw.toLowerCase(),
          isNot(contains(privateValue.toLowerCase())),
          reason: 'Private fixture appeared in recorded request metadata: $raw',
        );
      }
    }
  }

  void expectRemoteBody({required bool mixed, int size = 2}) {
    final raw = bodies.single;
    expectNoPrivateValues();
    final brand = mixed ? 'Ohuhu + DecoTime' : 'DecoTime';
    final schemaCode = mixed ? 'BRAND:B315' : 'B315';
    final mixedRule = mixed
        ? ', written exactly as listed, BRAND:CODE (two brands may share a code)'
        : '';
    final system =
        'You are a marker palette assistant for BRAND=$brand.\n'
        'Return ONLY valid minified JSON with this schema:\n'
        '{"palette":[{"code":"$schemaCode","role":"Shadow","reason":"..."}],"tips":["..."]}\n'
        'Rules: use only codes in AVAILABLE_COLORS$mixedRule; code must be marker code only (no #HEX); '
        'if BASE_CODE is not NONE, exclude BASE_CODE; max PALETTE_SIZE items; unique codes; '
        'short reasons/tips; no prose; no markdown; no analysis.';
    final user =
        'BRAND_ID=${mixed ? 'mixed' : 'decotime'}|BRAND_LABEL=$brand'
        '|MODE=Recommended|SCENARIO=None|BASE_CODE=${mixed ? 'OHUHU_OAHU:B315' : '07'}'
        '|BASE_NAME=${mixed ? 'Name B315' : 'Name 07'}|BASE_LOCKED=true|PALETTE_SIZE=$size'
        '|GOAL=Generate balanced suggestions for this scene.|IMAGE_ATTACHED=false|IMAGE_SOURCE=N/A'
        '|AVAILABLE_COLORS=${mixed ? 'OHUHU_OAHU:R101#FF0000,DECOTIME:05#AA2222' : '05#AA2222'}';
    expect(jsonDecode(raw), {
      'model': 'model-a',
      'temperature': 0.7,
      'max_tokens': 1200,
      'response_format': {'type': 'json_object'},
      'messages': [
        {'role': 'system', 'content': system},
        {'role': 'user', 'content': user},
      ],
    });
  }

  test(
    'private fixture values do not occur in any bundled catalogue',
    () async {
      for (final brand in MarkerBrand.bundled) {
        final asset = File(brand.assetPath).readAsStringSync().toLowerCase();
        for (final privateValue in _privateValues) {
          expect(
            asset,
            isNot(contains(privateValue.toLowerCase())),
            reason: brand.label,
          );
        }
      }
    },
  );

  test(
    'mixed collection sends bundled brands and validates against them',
    () async {
      final result = await advise(
        request(bundled: [base, ohuhu, deco], baseColor: base),
        reply: [
          ...customReply,
          {'code': 'OHUHU_OAHU:R101'},
          {'code': 'DECOTIME:05'},
        ],
      ) as PaletteAdviceSuccess;

      expectRemoteBody(mixed: true);
      expect(result.privacyNotice, PalettePrivacyNotice.customNotSent);
      expect(result.aiCount, 2);
      expect(result.suggestions.map((s) => s.color), [ohuhu, deco]);
      expect(result.suggestions.first.color.hex, _ownHex);
    },
  );

  test(
    'response_format retry sends no private values in either request',
    () async {
      final result = await advise(
        request(bundled: [base, ohuhu, deco], baseColor: base),
        respond: (http.Request request) async =>
            request.body.contains('response_format')
            ? errorResponse('response_format is not supported', 400)
            : completionResponse(
                paletteJson([
                  {'code': 'OHUHU_OAHU:R101'},
                ]),
              ),
      );

      expect(result, isA<PaletteAdviceSuccess>());
      expect(bodies, hasLength(2));
      expect(bodies.first, contains('response_format'));
      expect(bodies.last, isNot(contains('response_format')));
      expectNoPrivateValues();
    },
  );

  test(
    'autoFallback after custom-only codes keeps both requests private-safe',
    () async {
      final result = await advise(
        request(bundled: [base, ohuhu, deco], baseColor: base),
        fallbacks: ['model-b'],
        respond: (http.Request request) async {
          final Map<String, dynamic> body =
              jsonDecode(request.body) as Map<String, dynamic>;
          if (body['model'] == 'model-a') {
            return completionResponse(
              paletteJson([
                {'code': customFixtureCode},
                {'code': customCompanionCode},
              ]),
            );
          }
          return completionResponse(
            paletteJson([
              {'code': 'OHUHU_OAHU:R101'},
            ]),
          );
        },
      ) as PaletteAdviceSuccess;

      expect(result.usedFallback, isTrue);
      expect(bodies, hasLength(2));
      expectNoPrivateValues();
    },
  );

  test(
    'active Custom with one bundled brand uses its single-brand wire',
    () async {
      final result = await advise(
        request(
          brand: MarkerBrand.custom,
          bundled: [decoBase, deco],
          baseColor: decoBase,
          size: 1,
        ),
        reply: [
          ...customReply,
          {'code': '05'},
        ],
      ) as PaletteAdviceSuccess;

      expectRemoteBody(mixed: false, size: 1);
      expect(result.privacyNotice, PalettePrivacyNotice.customNotSent);
      expect(result.aiCount, 1);
      expect(result.suggestions.single.color, deco);
    },
  );

  for (final entry in {
    'a custom-only scene': () =>
        request(brand: MarkerBrand.custom, bundled: []),
    'a custom base with safe companions': () =>
        request(bundled: [base, ohuhu], baseColor: customBase),
    'a bundled base with only custom companions': () =>
        request(bundled: [base], baseColor: base),
  }.entries) {
    test(
      '${entry.key} runs locally without HTTP or an unavailable tip',
      () async {
        final original = entry.value();
        final result = await advise(original) as PaletteAdviceSuccess;

        expect(bodies, isEmpty);
        expect(result.privacyNotice, PalettePrivacyNotice.customLocal);
        expect(result.modelUsed, isEmpty);
        expect(result.tips, isEmpty);
        final local = const PaletteGenerator().advise(
          original,
        ) as core.PaletteAdviceSuccess;
        expect(result.suggestions, local.suggestions);
        expect(
          result.suggestions.any(
            (s) => s.color.brandId == MarkerBrand.custom.id,
          ),
          isTrue,
        );
      },
    );
  }

  test('remote failure keeps the mixed notice and falls back on the full collection', () async {
    final original = request(bundled: [base, ohuhu, deco], baseColor: base);
    final result = await advise(original, fail: true) as PaletteAdviceSuccess;

    expectRemoteBody(mixed: true);
    expect(result.privacyNotice, PalettePrivacyNotice.customNotSent);
    expect(result.tips.single, contains('AI unavailable'));
    final local =
        const PaletteGenerator().advise(original) as core.PaletteAdviceSuccess;
    expect(result.suggestions, local.suggestions);
  });

  test('the selected on-device provider can use custom markers', () async {
    platform.output = paletteJson([
      {'code': customCompanionCode},
    ]);
    final result = await advise(
      request(
        brand: MarkerBrand.custom,
        bundled: [],
        baseColor: customBase,
        size: 1,
      ),
      provider: AiProvider.onDevice,
    ) as PaletteAdviceSuccess;

    expect(bodies, isEmpty);
    expect(platform.statusCalls, greaterThan(0));
    expect(platform.prompts.single, contains(customCompanionCode));
    expect(result.privacyNotice, isNull);
    expect(result.modelUsed, isNotEmpty);
    expect(result.suggestions.single.color.newCode, customCompanionCode);
  });
}
