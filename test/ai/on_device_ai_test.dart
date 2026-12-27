import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_lab/ai/ai.dart';
import 'package:ink_lab/core/models.dart';
import 'package:ink_lab/core/palette_advisor.dart' show PaletteAdvisorRequest;
import 'package:ink_lab/data/data.dart';

import 'ai_test_support.dart';
import 'fake_on_device_platform.dart';

const MethodChannel _methods = MethodChannel('ink_lab/on_device_ai');
const EventChannel _events = EventChannel('ink_lab/on_device_ai/download');

PaletteAdvisorRequest _request({
  List<MarkerColor>? colors,
  MarkerColor? base,
  int paletteSize = 3,
  Set<String> driedColorIds = const {},
}) => PaletteAdvisorRequest(
  availableColors: colors ?? collection,
  baseColor: base,
  paletteSize: paletteSize,
  mode: PaletteMode.recommended,
  brand: MarkerBrand.ohuhuOahu,
  activeSetIds: collectionSetIds,
  driedColorIds: driedColorIds,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(_methods, null);
    messenger.setMockStreamHandler(_events, null);
  });

  group('MethodChannelOnDeviceAi', () {
    test('status maps every wire value, unknown ones to unavailable', () async {
      final MethodChannelOnDeviceAi platform = MethodChannelOnDeviceAi();
      for (final MapEntry<String, OnDeviceStatus> entry
          in <String, OnDeviceStatus>{
            'unavailable': OnDeviceStatus.unavailable,
            'notEnabled': OnDeviceStatus.notEnabled,
            'downloadable': OnDeviceStatus.downloadable,
            'downloading': OnDeviceStatus.downloading,
            'available': OnDeviceStatus.available,
            'something-new': OnDeviceStatus.unavailable,
          }.entries) {
        messenger.setMockMethodCallHandler(_methods, (MethodCall call) async {
          expect(call.method, 'status');
          return entry.key;
        });
        expect(await platform.status(), entry.value, reason: entry.key);
      }
    });

    test('notEnabled is not supported and stays out of the UI', () {
      expect(OnDeviceStatus.notEnabled.supported, isFalse);
      expect(OnDeviceStatus.unavailable.supported, isFalse);
      expect(OnDeviceStatus.available.supported, isTrue);
      expect(OnDeviceStatus.parse('notenabled'), OnDeviceStatus.unavailable);
      expect(OnDeviceStatus.parse(null), OnDeviceStatus.unavailable);
    });

    test(
      'status never throws: errors and a missing plugin are unavailable',
      () async {
        final MethodChannelOnDeviceAi platform = MethodChannelOnDeviceAi();
        // No handler at all: MissingPluginException.
        expect(await platform.status(), OnDeviceStatus.unavailable);

        messenger.setMockMethodCallHandler(_methods, (MethodCall call) async {
          throw PlatformException(code: 'boom');
        });
        expect(await platform.status(), OnDeviceStatus.unavailable);
      },
    );

    test('generate sends the prompt and returns the text', () async {
      String? received;
      messenger.setMockMethodCallHandler(_methods, (MethodCall call) async {
        expect(call.method, 'generate');
        received = call.arguments as String;
        return '{"palette":[]}';
      });

      final String text = await MethodChannelOnDeviceAi().generate('hello');

      expect(received, 'hello');
      expect(text, '{"palette":[]}');
    });

    test('cancelDownload sends only cancelDownload and never throws', () async {
      final List<String> calls = <String>[];
      messenger.setMockMethodCallHandler(_methods, (MethodCall call) async {
        calls.add(call.method);
        return null;
      });
      await MethodChannelOnDeviceAi().cancelDownload();
      expect(calls, <String>['cancelDownload']);

      messenger.setMockMethodCallHandler(_methods, (MethodCall call) async {
        throw PlatformException(code: 'boom');
      });
      await MethodChannelOnDeviceAi().cancelDownload();
    });

    test('generate maps native error codes to typed failures', () async {
      for (final MapEntry<String, OnDeviceGenerateFailure> entry
          in <String, OnDeviceGenerateFailure>{
            'timeout': OnDeviceGenerateFailure.timeout,
            'unavailable': OnDeviceGenerateFailure.unavailable,
            'cancelled': OnDeviceGenerateFailure.cancelled,
            'generate_failed': OnDeviceGenerateFailure.failed,
            'weird': OnDeviceGenerateFailure.failed,
          }.entries) {
        messenger.setMockMethodCallHandler(_methods, (MethodCall call) async {
          throw PlatformException(code: entry.key, message: 'secret prompt');
        });
        await expectLater(
          MethodChannelOnDeviceAi().generate('p'),
          throwsA(
            isA<OnDeviceAiException>().having(
              (OnDeviceAiException e) => e.failure,
              'failure',
              entry.value,
            ),
          ),
          reason: entry.key,
        );
      }
    });

    test('generate gives up when the native side never answers', () async {
      final List<String> calls = <String>[];
      messenger.setMockMethodCallHandler(_methods, (MethodCall call) async {
        calls.add(call.method);
        if (call.method == 'generate') {
          // Never answers.
          return Completer<Object?>().future;
        }
        return null;
      });

      final MethodChannelOnDeviceAi platform = MethodChannelOnDeviceAi(
        backstopGrace: const Duration(milliseconds: 20),
      );
      await expectLater(
        platform.generate('p', timeout: const Duration(milliseconds: 20)),
        throwsA(
          isA<OnDeviceAiException>().having(
            (OnDeviceAiException e) => e.failure,
            'failure',
            OnDeviceGenerateFailure.timeout,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      // A late answer is cancelled natively, so it cannot pile up.
      expect(calls, containsAllInOrder(<String>['generate', 'cancel']));
    });

    test('download streams progress and completes', () async {
      messenger.setMockMethodCallHandler(_methods, (MethodCall call) async {
        expect(call.method, 'download');
        return 'started';
      });
      messenger.setMockStreamHandler(
        _events,
        MockStreamHandler.inline(
          onListen: (Object? arguments, MockStreamHandlerEventSink sink) {
            sink.success(<String, Object>{'type': 'started'});
            sink.success(<String, Object>{
              'type': 'progress',
              'bytes': 1048576,
            });
            sink.success(<String, Object>{'type': 'completed'});
          },
        ),
      );

      final List<OnDeviceDownloadEvent> events = await MethodChannelOnDeviceAi()
          .download()
          .toList();

      expect(events, hasLength(3));
      expect(events[0], isA<OnDeviceDownloadStarted>());
      expect((events[1] as OnDeviceDownloadProgress).bytes, 1048576);
      expect(events[2], isA<OnDeviceDownloadCompleted>());
    });

    test('download reports a failure when the platform refuses', () async {
      messenger.setMockMethodCallHandler(_methods, (MethodCall call) async {
        throw PlatformException(code: 'unavailable');
      });
      messenger.setMockStreamHandler(
        _events,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );

      final List<OnDeviceDownloadEvent> events = await MethodChannelOnDeviceAi()
          .download()
          .toList();

      expect(events.single, isA<OnDeviceDownloadFailed>());
    });
  });

  group('UnsupportedOnDeviceAi (web and desktop stub)', () {
    test('always reports unavailable and fails closed', () async {
      const UnsupportedOnDeviceAi platform = UnsupportedOnDeviceAi();
      expect(await platform.status(), OnDeviceStatus.unavailable);
      expect(await platform.download().single, isA<OnDeviceDownloadFailed>());
      await expectLater(
        platform.generate('p'),
        throwsA(isA<OnDeviceAiException>()),
      );
    });

    test('is chosen off Android and iOS', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(defaultOnDeviceAiPlatform(), isA<UnsupportedOnDeviceAi>());
    });

    for (final TargetPlatform platform in <TargetPlatform>[
      TargetPlatform.android,
      TargetPlatform.iOS,
    ]) {
      test('the channel is chosen on ${platform.name}', () {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        expect(defaultOnDeviceAiPlatform(), isA<MethodChannelOnDeviceAi>());
      });
    }
  });

  group('PlatformOnDevicePaletteAdvisor', () {
    PlatformOnDevicePaletteAdvisor advisorOver(
      FakeOnDevicePlatform platform, {
      Duration timeout = const Duration(milliseconds: 50),
    }) => PlatformOnDevicePaletteAdvisor(platform: platform, timeout: timeout);

    test(
      'returns validated, normalised suggestions tagged on-device',
      () async {
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
          output: paletteJson(
            <Map<String, String>>[
              {
                'code': 'b315',
                'role': 'highlights',
                'reason': 'Shadow: bright',
              },
              {'code': 'R101', 'role': 'Shadow', 'reason': 'deep'},
              {
                'code': 'ZZ999',
                'role': 'Accent',
                'reason': 'not in the collection',
              },
            ],
            tips: <String>['  keep it simple  '],
          ),
        );

        final PaletteAdvice advice = await advisorOver(platform)
            .advise(_request());

        final PaletteAdviceSuccess success = advice as PaletteAdviceSuccess;
        expect(success.suggestions.map((s) => s.color.newCode), <String>[
          'B315',
          'R101',
        ]);
        expect(success.suggestions.first.role, 'Highlight');
        expect(success.suggestions.first.reason, 'bright');
        expect(success.modelUsed, onDeviceModelId);
        expect(success.usedFallback, isFalse);
        expect(success.tips, <String>['keep it simple']);
        expect(platform.prompts, hasLength(1));
      },
    );

    test(
      'only codes of the active collection survive and the base is excluded',
      () async {
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
          output: paletteJson(<Map<String, String>>[
            {'code': 'B315', 'role': 'Base', 'reason': 'the base itself'},
            {'code': 'G202', 'role': 'Accent', 'reason': 'fresh'},
          ]),
        );

        final PaletteAdviceSuccess success = await advisorOver(
          platform,
        ).advise(_request(base: collection.first)) as PaletteAdviceSuccess;

        expect(success.suggestions.map((s) => s.color.newCode), <String>[
          'G202',
        ]);
      },
    );

    test(
      'a base the user does not own is refused, like the local engine',
      () async {
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
          output: paletteJson(<Map<String, String>>[
            {'code': 'R101', 'role': 'Accent', 'reason': 'warm'},
          ]),
        );

        final PaletteAdvice advice = await advisorOver(platform)
            .advise(_request(base: markerOutsideCollection()));

        expect(
          (advice as PaletteAdviceFailure).reason,
          PaletteFailureReason.invalidBaseColor,
        );
        // The model is never asked with a base the user does not own.
        expect(platform.prompts, isEmpty);
      },
    );

    test('a base that ran dry has its own reason', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        output: paletteJson(<Map<String, String>>[
          {'code': 'R101', 'role': 'Accent', 'reason': 'warm'},
        ]),
      );
      final MarkerColor base = collection.first;

      final PaletteAdvice advice = await advisorOver(platform).advise(
        _request(
          colors: collection
              .where((MarkerColor c) => c.colorId != base.colorId)
              .toList(),
          base: base,
          driedColorIds: <String>{base.colorId},
        ),
      );

      expect(
        (advice as PaletteAdviceFailure).reason,
        PaletteFailureReason.baseDried,
      );
      // The model is never asked with a base that does not paint.
      expect(platform.prompts, isEmpty);
    });

    test('a reply with no valid code is a typed failure', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        output: paletteJson(<Map<String, String>>[
          {'code': 'ZZ999', 'role': 'Accent', 'reason': 'x'},
        ]),
      );

      final PaletteAdvice advice = await advisorOver(platform)
          .advise(_request());

      expect(
        (advice as PaletteAdviceFailure).reason,
        PaletteFailureReason.noValidSuggestions,
      );
    });

    test('malformed output is a typed failure, not a throw', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        output: 'Sure! Here are some lovely colours for you.',
      );

      final PaletteAdvice advice = await advisorOver(platform)
          .advise(_request());

      expect(
        (advice as PaletteAdviceFailure).reason,
        PaletteFailureReason.invalidJson,
      );
    });

    test('a model that never answers times out', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(hang: true);

      final PaletteAdvice advice = await advisorOver(platform)
          .advise(_request());

      expect(
        (advice as PaletteAdviceFailure).reason,
        PaletteFailureReason.timeout,
      );
    });

    test('a missing model is reported without generating', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        currentStatus: OnDeviceStatus.downloadable,
      );

      final PaletteAdvice advice = await advisorOver(platform)
          .advise(_request());

      expect(
        (advice as PaletteAdviceFailure).reason,
        PaletteFailureReason.onDeviceUnavailable,
      );
      expect(platform.prompts, isEmpty);
      expect(await advisorOver(platform).isAvailable(), isFalse);
    });

    test('keeps the candidate list small for the on-device context', () async {
      final List<MarkerColor> many = <MarkerColor>[
        for (int i = 1; i <= 120; i++)
          marker(
            'B${(100 + i)}',
            (i * 2000 + 0x100000).toRadixString(16).padLeft(6, '0'),
          ),
      ];
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        output: paletteJson(<Map<String, String>>[
          {'code': 'B101', 'role': 'Accent', 'reason': 'x'},
        ]),
      );

      await advisorOver(platform).advise(_request(colors: many));

      final List<String> lines = platform.prompts.single.split('\n');
      final int start = lines.indexWhere((String l) => l.startsWith('COLORS'));
      final List<String> listed = lines
          .skip(start + 1)
          .takeWhile((String l) => !l.startsWith('FORMAT'))
          .toList();
      expect(listed.length, lessThanOrEqualTo(40));
      expect(listed, isNotEmpty);
    });
  });

  group('AiService with the on-device provider', () {
    Future<AiService> serviceOver(
      FakeOnDevicePlatform platform, {
      bool enabled = true,
      AiProvider provider = AiProvider.onDevice,
    }) async {
      final StoredAiSettingsRepository repo = StoredAiSettingsRepository(
        InMemoryKeyValueStore(),
      );
      await repo.replace(AiSettings(enabled: enabled, provider: provider));
      return AiService(
        aiSettings: repo,
        // No key anywhere and no HTTP: anything that touches either fails.
        secrets: InMemorySecretStore(),
        clientFactory: () => throw StateError('on-device must not use HTTP'),
        onDevice: platform,
      );
    }

    test('is available only when the model is downloaded', () async {
      expect(
        await (await serviceOver(
          FakeOnDevicePlatform(currentStatus: OnDeviceStatus.available),
        )).isAiAvailable(),
        isTrue,
      );
      for (final OnDeviceStatus status in <OnDeviceStatus>[
        OnDeviceStatus.unavailable,
        OnDeviceStatus.downloadable,
        OnDeviceStatus.downloading,
      ]) {
        expect(
          await (await serviceOver(FakeOnDevicePlatform(currentStatus: status)))
              .isAiAvailable(),
          isFalse,
          reason: status.name,
        );
      }
      expect(
        await (await serviceOver(
          FakeOnDevicePlatform(),
          enabled: false,
        )).isAiAvailable(),
        isFalse,
      );
    });

    test('answers from the model without a key or a network', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        output: paletteJson(<Map<String, String>>[
          {'code': 'R101', 'role': 'Accent', 'reason': 'warm'},
        ]),
      );

      final PaletteAdvisor advisor = await (await serviceOver(platform))
          .buildAdvisor();
      final PaletteAdvice advice = await advisor.advise(
        _request(base: collection.first),
      );

      final PaletteAdviceSuccess success = advice as PaletteAdviceSuccess;
      expect(success.modelUsed, onDeviceModelId);
      // One valid colour is kept first; colour theory completes the palette.
      expect(success.suggestions.first.color.newCode, 'R101');
      expect(success.aiCount, 1);
      expect(success.isPartial, isTrue);
    });

    test('malformed output falls back to the local engine', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        output: 'not json at all',
      );

      final PaletteAdvisor advisor = await (await serviceOver(platform))
          .buildAdvisor();
      final PaletteAdvice advice = await advisor.advise(
        _request(base: collection.first),
      );

      final PaletteAdviceSuccess success = advice as PaletteAdviceSuccess;
      expect(success.usedFallback, isTrue);
      expect(success.modelUsed, isEmpty);
      expect(success.suggestions, isNotEmpty);
    });

    test('a platform failure falls back to the local engine', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        failure: OnDeviceGenerateFailure.failed,
      );

      final PaletteAdvisor advisor = await (await serviceOver(platform))
          .buildAdvisor();
      final PaletteAdvice advice = await advisor.advise(
        _request(base: collection.first),
      );

      expect((advice as PaletteAdviceSuccess).usedFallback, isTrue);
    });

    test('without a ready model the local advisor is used and nothing is generated', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        currentStatus: OnDeviceStatus.downloadable,
      );

      final PaletteAdvisor advisor = await (await serviceOver(platform))
          .buildAdvisor();
      final PaletteAdvice advice = await advisor.advise(
        _request(base: collection.first),
      );

      expect(advice, isA<PaletteAdviceSuccess>());
      expect((advice as PaletteAdviceSuccess).modelUsed, isEmpty);
      expect(platform.prompts, isEmpty);
    });
  });

  group('AiSettingsController on-device state', () {
    Future<AiSettingsController> controllerOver(
      FakeOnDevicePlatform platform, {
      bool enabled = true,
      bool downloadAlreadyRunning = false,
      List<Duration> settleDelays = const <Duration>[
        Duration.zero,
        Duration.zero,
        Duration.zero,
        Duration.zero,
        Duration.zero,
      ],
    }) async {
      final StoredAiSettingsRepository repo = StoredAiSettingsRepository(
        InMemoryKeyValueStore(),
      );
      // The platform is only asked while the AI is on.
      if (enabled) await repo.setEnabled(true);
      final InMemorySecretStore secrets = InMemorySecretStore();
      final AiService service = AiService(
        aiSettings: repo,
        secrets: secrets,
        clientFactory: () => throw StateError('no HTTP'),
        onDevice: platform,
      );
      addTearDown(service.dispose);
      if (downloadAlreadyRunning) service.onDeviceDownload.start();
      return AiSettingsController(
        settings: repo,
        secrets: secrets,
        service: service,
        onDeviceSettleDelays: settleDelays,
      );
    }

    test('hides the provider while unavailable', () async {
      final AiSettingsController controller = await controllerOver(
        FakeOnDevicePlatform(currentStatus: OnDeviceStatus.unavailable),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.onDeviceSupported, isFalse);
    });

    test('shows the provider and downloads the model with progress', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        currentStatus: OnDeviceStatus.downloadable,
        downloadEvents: const <OnDeviceDownloadEvent>[
          OnDeviceDownloadStarted(),
          OnDeviceDownloadProgress(2 * 1024 * 1024),
          OnDeviceDownloadCompleted(),
        ],
      );
      final AiSettingsController controller = await controllerOver(platform);
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.onDeviceSupported, isTrue);
      expect(controller.onDeviceStatus, OnDeviceStatus.downloadable);

      await controller.downloadOnDevice();

      expect(platform.downloads, 1);
      expect(controller.onDeviceBytes, 2 * 1024 * 1024);
      expect(controller.onDeviceStatus, OnDeviceStatus.available);
      expect(controller.onDeviceDownloadFailed, isFalse);
    });

    test(
      'a failed download is reported and the model stays downloadable',
      () async {
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
          currentStatus: OnDeviceStatus.downloadable,
          downloadEvents: const <OnDeviceDownloadEvent>[
            OnDeviceDownloadStarted(),
            OnDeviceDownloadFailed('network'),
          ],
        );
        final AiSettingsController controller = await controllerOver(platform);
        addTearDown(controller.dispose);
        await controller.initialize();

        await controller.downloadOnDevice();

        expect(controller.onDeviceDownloadFailed, isTrue);
        expect(controller.onDeviceStatus, OnDeviceStatus.downloadable);
      },
    );

    for (final bool reattached in <bool>[false, true]) {
      test(
        'settles after completion${reattached ? ' when reattached' : ''}',
        () async {
          final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
            currentStatus: OnDeviceStatus.downloadable,
            downloadEvents: const <OnDeviceDownloadEvent>[
              OnDeviceDownloadCompleted(),
            ],
            statusesAfterDownload: <OnDeviceStatus>[
              OnDeviceStatus.downloadable,
              OnDeviceStatus.downloading,
              OnDeviceStatus.available,
            ],
          );
          final AiSettingsController controller = await controllerOver(
            platform,
            downloadAlreadyRunning: reattached,
          );
          addTearDown(controller.dispose);
          await controller.initialize();
          final List<OnDeviceStatus> observed = <OnDeviceStatus>[];
          controller.addListener(() => observed.add(controller.onDeviceStatus));

          if (reattached) {
            await pumpEventQueue();
          } else {
            await controller.downloadOnDevice();
          }

          expect(controller.onDeviceStatus, OnDeviceStatus.available);
          expect(observed, isNot(contains(OnDeviceStatus.downloadable)));
          expect(platform.statusCalls, reattached ? 3 : 4);
          expect(platform.downloads, 1);
          expect(controller.onDeviceDownloadFailed, isFalse);
        },
      );
    }

    for (final OnDeviceStatus residual in <OnDeviceStatus>[
      OnDeviceStatus.unavailable,
      OnDeviceStatus.downloadable,
      OnDeviceStatus.downloading,
    ]) {
      test(
        'keeps the provider preparing after residual ${residual.name}',
        () async {
          final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
            currentStatus: OnDeviceStatus.downloadable,
            downloadEvents: const <OnDeviceDownloadEvent>[
              OnDeviceDownloadCompleted(),
            ],
            statusesAfterDownload: <OnDeviceStatus>[
              OnDeviceStatus.downloading,
              OnDeviceStatus.downloadable,
              residual,
              OnDeviceStatus.available,
            ],
          );
          final AiSettingsController controller = await controllerOver(
            platform,
            settleDelays: const <Duration>[Duration.zero, Duration.zero],
          );
          addTearDown(controller.dispose);
          await controller.initialize();
          final int before = platform.statusCalls;

          await controller.downloadOnDevice();

          expect(
            platform.statusCalls - before,
            3,
          ); // Immediate read + two retries.
          expect(controller.onDeviceStatus, OnDeviceStatus.downloading);
          expect(controller.onDeviceSupported, isTrue);
          expect(controller.onDeviceSettling, isFalse);
          expect(controller.onDeviceDownloadFailed, isFalse);
          expect(platform.downloads, 1);
        },
      );
    }

    test('transient unavailable then available settles to available', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        currentStatus: OnDeviceStatus.downloadable,
        downloadEvents: const <OnDeviceDownloadEvent>[
          OnDeviceDownloadCompleted(),
        ],
        statusesAfterDownload: <OnDeviceStatus>[
          OnDeviceStatus.unavailable,
          OnDeviceStatus.available,
        ],
      );
      final AiSettingsController controller = await controllerOver(platform);
      addTearDown(controller.dispose);
      await controller.initialize();
      final int before = platform.statusCalls;

      await controller.downloadOnDevice();

      expect(platform.statusCalls - before, 2);
      expect(controller.onDeviceStatus, OnDeviceStatus.available);
      expect(platform.downloads, 1);
    });

    testWidgets('refresh during settle keeps unavailable preparing', (
      tester,
    ) async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        currentStatus: OnDeviceStatus.downloadable,
        downloadEvents: const <OnDeviceDownloadEvent>[
          OnDeviceDownloadCompleted(),
        ],
        statusesAfterDownload: <OnDeviceStatus>[
          OnDeviceStatus.downloadable,
          OnDeviceStatus.unavailable,
          OnDeviceStatus.available,
        ],
      );
      final AiSettingsController controller = await controllerOver(
        platform,
        settleDelays: const <Duration>[Duration(seconds: 1)],
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      final Future<void> download = controller.downloadOnDevice();
      await tester.pump();
      expect(controller.onDeviceSettling, isTrue);

      await controller.refreshOnDevice();
      expect(controller.onDeviceStatus, OnDeviceStatus.downloading);
      expect(controller.onDeviceSupported, isTrue);
      await controller.downloadOnDevice();
      expect(platform.downloads, 1);

      await tester.pump(const Duration(seconds: 1));
      await download;
      expect(controller.onDeviceStatus, OnDeviceStatus.available);
      expect(controller.onDeviceSettling, isFalse);
    });

    test(
      'ignores another download before the completion waiter resumes',
      () async {
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
          currentStatus: OnDeviceStatus.downloadable,
          downloadEvents: const <OnDeviceDownloadEvent>[
            OnDeviceDownloadCompleted(),
          ],
        );
        final AiSettingsController controller = await controllerOver(platform);
        addTearDown(controller.dispose);
        await controller.initialize();
        bool triedAgain = false;
        controller.addListener(() {
          if (!controller.onDeviceDownloadRunning && !triedAgain) {
            triedAgain = true;
            unawaited(controller.downloadOnDevice());
          }
        });

        await controller.downloadOnDevice();

        expect(triedAgain, isTrue);
        expect(platform.downloads, 1);
        expect(controller.onDeviceStatus, OnDeviceStatus.available);
      },
    );

    testWidgets('AI off during settling stops all later status reads', (
      tester,
    ) async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        currentStatus: OnDeviceStatus.downloadable,
        downloadEvents: const <OnDeviceDownloadEvent>[
          OnDeviceDownloadCompleted(),
        ],
        statusesAfterDownload: <OnDeviceStatus>[
          OnDeviceStatus.downloadable,
          OnDeviceStatus.downloading,
          OnDeviceStatus.available,
        ],
      );
      final AiSettingsController controller = await controllerOver(
        platform,
        settleDelays: const <Duration>[
          Duration(seconds: 1),
          Duration(seconds: 2),
        ],
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      final Future<void> download = controller.downloadOnDevice();
      await tester.pump();
      expect(controller.onDeviceStatus, OnDeviceStatus.downloading);
      expect(controller.onDeviceDownloadRunning, isFalse);
      final int beforeOff = platform.statusCalls;

      await controller.setEnabled(false);
      await tester.pump();
      expect(controller.onDeviceStatus, OnDeviceStatus.unavailable);
      await tester.pump(const Duration(seconds: 20));
      await download;

      expect(controller.onDeviceStatus, OnDeviceStatus.unavailable);
      expect(platform.statusCalls, beforeOff);
      expect(platform.downloads, 1);
    });

    testWidgets('disposing during settling stops all later status reads', (
      tester,
    ) async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        currentStatus: OnDeviceStatus.downloadable,
        downloadEvents: const <OnDeviceDownloadEvent>[
          OnDeviceDownloadCompleted(),
        ],
        statusAfterDownload: OnDeviceStatus.downloadable,
      );
      final AiSettingsController controller = await controllerOver(
        platform,
        settleDelays: const <Duration>[Duration(seconds: 1)],
      );
      await controller.initialize();
      final Future<void> download = controller.downloadOnDevice();
      await tester.pump();
      expect(controller.onDeviceStatus, OnDeviceStatus.downloading);
      final int beforeDispose = platform.statusCalls;

      controller.dispose();
      await tester.pump(const Duration(seconds: 20));
      await download;
      await controller.refreshOnDevice();

      expect(platform.statusCalls, beforeDispose);
      expect(platform.downloads, 1);
    });

    for (final OnDeviceStatus status in <OnDeviceStatus>[
      OnDeviceStatus.downloading,
      OnDeviceStatus.available,
    ]) {
      test('failed download trusts OS ${status.name} with one read', () async {
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
          currentStatus: status,
          downloadEvents: const <OnDeviceDownloadEvent>[
            OnDeviceDownloadFailed('AICore download failed'),
          ],
        );
        final AiSettingsController controller = await controllerOver(platform);
        addTearDown(controller.dispose);
        await controller.initialize();
        final int before = platform.statusCalls;

        await controller.downloadOnDevice();

        expect(platform.statusCalls - before, 1);
        expect(controller.onDeviceStatus, status);
        expect(controller.onDeviceDownloadFailed, isTrue);
        expect(platform.downloads, 1);
      });
    }

    test(
      'AI off: initialize makes no call and reports it unavailable',
      () async {
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform();
        final AiSettingsController controller = await controllerOver(
          platform,
          enabled: false,
        );
        addTearDown(controller.dispose);

        await controller.initialize();
        await controller.refreshOnDevice();
        await controller.downloadOnDevice();

        expect(platform.statusCalls, 0);
        expect(platform.downloads, 0);
        expect(controller.onDeviceStatus, OnDeviceStatus.unavailable);
        expect(controller.onDeviceSupported, isFalse);
      },
    );

    test(
      'turning the AI on checks the phone, off forgets the answer',
      () async {
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform();
        final StoredAiSettingsRepository repo = StoredAiSettingsRepository(
          InMemoryKeyValueStore(),
        );
        final AiSettingsController controller = AiSettingsController(
          settings: repo,
          secrets: InMemorySecretStore(),
          service: AiService(
            aiSettings: repo,
            secrets: InMemorySecretStore(),
            clientFactory: () => throw StateError('no HTTP'),
            onDevice: platform,
          ),
        );
        addTearDown(controller.dispose);
        await controller.initialize();
        expect(platform.statusCalls, 0);

        await controller.setEnabled(true);
        await pumpEventQueue();
        expect(platform.statusCalls, 1);
        expect(controller.onDeviceStatus, OnDeviceStatus.available);

        await controller.setEnabled(false);
        await pumpEventQueue();
        expect(controller.onDeviceStatus, OnDeviceStatus.unavailable);
        expect(controller.onDeviceSupported, isFalse);
        await controller.refreshOnDevice();
        expect(platform.statusCalls, 1);
      },
    );

    test(
      'a status that lands after the AI was turned off is ignored',
      () async {
        final Completer<OnDeviceStatus> gate = Completer<OnDeviceStatus>();
        final _SlowStatusPlatform platform = _SlowStatusPlatform(gate.future);
        final StoredAiSettingsRepository repo = StoredAiSettingsRepository(
          InMemoryKeyValueStore(),
        );
        await repo.setEnabled(true);
        final AiSettingsController controller = AiSettingsController(
          settings: repo,
          secrets: InMemorySecretStore(),
          service: AiService(
            aiSettings: repo,
            secrets: InMemorySecretStore(),
            clientFactory: () => throw StateError('no HTTP'),
            onDevice: platform,
          ),
        );
        addTearDown(controller.dispose);

        final Future<void> init = controller.initialize();
        await pumpEventQueue();
        expect(platform.statusCalls, 1);

        await controller.setEnabled(false);
        await pumpEventQueue();
        gate.complete(OnDeviceStatus.available);
        await init;

        expect(controller.onDeviceStatus, OnDeviceStatus.unavailable);
        expect(controller.onDeviceSupported, isFalse);
      },
    );
  });

  group('OnDeviceDownloadTracker diagnostics', () {
    test('keeps the failure on idle cancel and clears it on start', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
        downloadEvents: const <OnDeviceDownloadEvent>[
          OnDeviceDownloadFailed('AICore needs Wi-Fi'),
        ],
      );
      final OnDeviceDownloadTracker tracker = OnDeviceDownloadTracker(platform);
      addTearDown(tracker.dispose);

      tracker.start();
      await tracker.done;
      expect(tracker.failed, isTrue);
      expect(tracker.lastError, 'AICore needs Wi-Fi');

      tracker.start();
      expect(tracker.lastError, isNull);
      expect(tracker.failed, isFalse);
      await tracker.done;
      expect(tracker.lastError, 'AICore needs Wi-Fi');

      tracker.cancel(); // Even after the failed stream has ended.
      expect(tracker.lastError, 'AICore needs Wi-Fi');
      expect(tracker.failed, isTrue);
      expect(platform.cancelDownloads, 0);
    });

    test(
      'tracks completion, clearing it only on start or active cancel',
      () async {
        final StreamController<OnDeviceDownloadEvent> live =
            StreamController<OnDeviceDownloadEvent>();
        addTearDown(live.close);
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform(
          downloadEvents: <OnDeviceDownloadEvent>[],
        )..downloadController = live;
        final OnDeviceDownloadTracker tracker = OnDeviceDownloadTracker(
          platform,
        );
        addTearDown(tracker.dispose);
        expect(tracker.completed, isFalse);
        tracker.start();
        live.add(const OnDeviceDownloadCompleted());
        await pumpEventQueue();
        expect(tracker.completed, isTrue);
        tracker.cancel();
        expect(tracker.completed, isFalse);

        platform.downloadController = null;
        platform.downloadEvents.add(const OnDeviceDownloadCompleted());
        tracker.start();
        expect(tracker.completed, isFalse);
        await tracker.done;
        expect(tracker.completed, isTrue);
        tracker.cancel();
        expect(tracker.completed, isTrue);
        expect(platform.cancelDownloads, 1);

        tracker.start();
        expect(tracker.completed, isFalse);
        await tracker.done;
      },
    );

    test(
      'keeps a stream error description and clears it when cancelling',
      () async {
        final StreamController<OnDeviceDownloadEvent> live =
            StreamController<OnDeviceDownloadEvent>();
        addTearDown(live.close);
        final FakeOnDevicePlatform platform = FakeOnDevicePlatform()
          ..downloadController = live;
        final OnDeviceDownloadTracker tracker = OnDeviceDownloadTracker(
          platform,
        );
        addTearDown(tracker.dispose);
        tracker.start();
        live.addError(StateError('AICore disconnected'));
        await tracker.done;
        expect(tracker.failed, isTrue);
        expect(tracker.lastError, contains('AICore disconnected'));

        final StreamController<OnDeviceDownloadEvent> retry =
            StreamController<OnDeviceDownloadEvent>();
        addTearDown(retry.close);
        platform.downloadController = retry;
        tracker.start();
        expect(tracker.lastError, isNull);
        await pumpEventQueue();
        expect(retry.hasListener, isTrue);
        tracker.cancel();
        await tracker.done;
        expect(tracker.lastError, isNull);
        expect(tracker.active, isFalse);
        expect(platform.cancelDownloads, 1);
      },
    );
  });

  group('AiService gates the platform on the AI switch', () {
    test('onDevicePossible follows the platform, not the status', () async {
      AiService over(OnDeviceAiPlatform? platform) => AiService(
        aiSettings: StoredAiSettingsRepository(InMemoryKeyValueStore()),
        secrets: InMemorySecretStore(),
        clientFactory: () => throw StateError('no HTTP'),
        onDevice: platform,
      );
      final FakeOnDevicePlatform fake = FakeOnDevicePlatform(
        currentStatus: OnDeviceStatus.unavailable,
      );

      expect(over(fake).onDevicePossible, isTrue);
      expect(over(const UnsupportedOnDeviceAi()).onDevicePossible, isFalse);
      expect(fake.statusCalls, 0);
    });

    test('status, download and generate never reach it while off', () async {
      final FakeOnDevicePlatform platform = FakeOnDevicePlatform();
      final StoredAiSettingsRepository repo = StoredAiSettingsRepository(
        InMemoryKeyValueStore(),
      );
      await repo.replace(AiSettings(provider: AiProvider.onDevice));
      final AiService service = AiService(
        aiSettings: repo,
        secrets: InMemorySecretStore(),
        clientFactory: () => throw StateError('no HTTP'),
        onDevice: platform,
      );

      expect(await service.onDeviceStatus(), OnDeviceStatus.unavailable);
      expect(await service.isAiAvailable(), isFalse);
      final List<OnDeviceDownloadEvent> events = await service
          .downloadOnDeviceModel()
          .toList();
      expect(events.single, isA<OnDeviceDownloadFailed>());
      service.onDeviceDownload.start();
      await service.onDeviceDownload.done;
      final PaletteAdvisor advisor = await service.buildAdvisor();
      await advisor.advise(_request(base: collection.first));

      expect(platform.statusCalls, 0);
      expect(platform.downloads, 0);
      expect(platform.prompts, isEmpty);

      await repo.setEnabled(true);
      expect(await service.onDeviceStatus(), OnDeviceStatus.available);
      expect(platform.statusCalls, 1);
    });
  });
}

/// A platform whose status answers only when the test lets it.
final class _SlowStatusPlatform implements OnDeviceAiPlatform {
  _SlowStatusPlatform(this._status);

  final Future<OnDeviceStatus> _status;
  int statusCalls = 0;

  @override
  Future<OnDeviceStatus> status() {
    statusCalls++;
    return _status;
  }

  @override
  Stream<OnDeviceDownloadEvent> download() => const Stream.empty();

  @override
  Future<void> cancelDownload() async {}

  @override
  Future<String> generate(
    String prompt, {
    Duration timeout = defaultOnDeviceTimeout,
  }) => Future<String>.error(
    const OnDeviceAiException(OnDeviceGenerateFailure.unavailable),
  );
}
