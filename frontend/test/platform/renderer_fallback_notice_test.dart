import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/platform/graphics/renderer_fallback_notice.dart';
import 'package:ai_translator/platform/secrets/client_secret_store.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

const _compatibilityNotice =
    '检测到当前图形硬件加速不可用，界面已自动切换兼容渲染模式以防黑屏；请检查显卡驱动或重启系统后恢复。';

class _MockApiClient extends Mock implements ApiClient {}

class _MemorySecretStore implements ClientSecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String reference) async => values[reference];

  @override
  Future<void> write(String reference, String secret) async =>
      values[reference] = secret;

  @override
  Future<void> delete(String reference) async => values.remove(reference);
}

Future<ProviderContainer> _readyRemoteContainer(
  Map<String, String> environment,
) async {
  final temp = Directory.systemTemp.createTempSync('renderer-notice-');
  addTearDown(() => temp.deleteSync(recursive: true));
  final store = ClientBootstrapStore(File('${temp.path}/client.json'));
  await store.save(
    const ClientBootstrap(
      mode: BackendModePreference.remote,
      remoteUrl: 'https://lab.example',
      credentialReference: 'remote:lab',
    ),
  );
  final secrets = _MemorySecretStore()..values['remote:lab'] = 'bearer';
  final api = _MockApiClient();
  when(() => api.health()).thenAnswer((_) async => testHealth);
  when(() => api.systemInfo()).thenAnswer((_) async => testInfo);
  when(() => api.settings()).thenAnswer((_) async => const SettingsDto());
  when(() => api.listProviders()).thenAnswer((_) async => []);
  when(() => api.languageCatalog()).thenAnswer((_) async => testCatalog);
  when(() => api.listDocuments(limit: 100)).thenAnswer(
    (_) async => PageResponse<DocumentSummary>(
      items: const [],
      total: 0,
      offset: 0,
      limit: 100,
      itemToJson: (value) => value.toJson(),
    ),
  );
  when(() => api.close()).thenAnswer((_) async {});
  final dependencies = SessionDependencies(
    bootstrapStore: store,
    secretStore: secrets,
    supervisorFactory: (_, _) => throw StateError('remote must not spawn'),
    clientFactory: ({required context}) => api,
    environment: environment,
  );
  final container = ProviderContainer(
    overrides: [
      sessionControllerProvider.overrideWith(
        () => SessionController(dependencies: dependencies),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.notifier).bootstrap();
  await Future<void>.delayed(Duration.zero);
  expect(container.read(sessionControllerProvider).status, SessionStatus.ready);
  return container;
}

void main() {
  group('rendererFallbackNotice', () {
    test('formats NVIDIA kernel and userspace mismatch details', () {
      expect(
        rendererFallbackNotice(const {
          'WENYAO_RENDERER_FALLBACK': 'nvidia_driver_mismatch',
          'WENYAO_RENDERER_DETAIL':
              'kernel=620.73.04,userspace=620.85.02',
        }),
        '检测到 NVIDIA 驱动内核与用户态版本不一致（内核 620.73.04 / 系统库 620.85.02），界面已自动切换软件渲染以防黑屏；重启系统后将恢复硬件加速。',
      );
    });

    test('omits empty NVIDIA details', () {
      const expected =
          '检测到 NVIDIA 驱动内核与用户态版本不一致，界面已自动切换软件渲染以防黑屏；重启系统后将恢复硬件加速。';
      expect(
        rendererFallbackNotice(const {
          'WENYAO_RENDERER_FALLBACK': 'nvidia_driver_mismatch',
        }),
        expected,
      );
      expect(
        rendererFallbackNotice(const {
          'WENYAO_RENDERER_FALLBACK': 'nvidia_driver_mismatch',
          'WENYAO_RENDERER_DETAIL': '  ',
        }),
        expected,
      );
    });

    for (final reason in const [
      'gl_probe_failed',
      'd3d11_hardware_unavailable',
      'angle_init_failed',
      'first_frame_timeout',
    ]) {
      test('reports compatibility rendering for $reason', () {
        expect(
          rendererFallbackNotice({'WENYAO_RENDERER_FALLBACK': reason}),
          _compatibilityNotice,
        );
      });
    }

    test('reports explicit forced software rendering', () {
      expect(
        rendererFallbackNotice(const {
          'WENYAO_RENDERER_FALLBACK': 'forced_software',
        }),
        '当前已通过 WENYAO_RENDERER=software 启用软件渲染模式。',
      );
    });

    test('returns null for absent, empty, or unknown environments', () {
      expect(rendererFallbackNotice(const {}), isNull);
      expect(
        rendererFallbackNotice(const {'WENYAO_RENDERER_FALLBACK': ''}),
        isNull,
      );
      expect(
        rendererFallbackNotice(const {
          'WENYAO_RENDERER_FALLBACK': 'unknown_reason',
        }),
        isNull,
      );
    });
  });

  test('macOS enables automatic graphics switching', () {
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    expect(
      plist,
      contains(
        RegExp(
          r'<key>NSSupportsAutomaticGraphicsSwitching</key>\s*<true\s*/>',
        ),
      ),
    );
  });

  test('SessionController surfaces one fallback notice and omits it when absent', () async {
    final withFallback = await _readyRemoteContainer(const {
      'WENYAO_RENDERER_FALLBACK': 'nvidia_driver_mismatch',
      'WENYAO_RENDERER_DETAIL': 'kernel=620.73.04,userspace=620.85.02',
    });
    final expected = rendererFallbackNotice(const {
      'WENYAO_RENDERER_FALLBACK': 'nvidia_driver_mismatch',
      'WENYAO_RENDERER_DETAIL': 'kernel=620.73.04,userspace=620.85.02',
    });
    expect(expected, isNotNull);
    expect(
      withFallback
          .read(sessionControllerProvider)
          .notices
          .where((notice) => notice == expected),
      hasLength(1),
    );

    await withFallback.read(sessionControllerProvider.notifier).bootstrap();
    await Future<void>.delayed(Duration.zero);
    expect(
      withFallback
          .read(sessionControllerProvider)
          .notices
          .where((notice) => notice == expected),
      hasLength(1),
    );

    final withoutFallback = await _readyRemoteContainer(const {});
    expect(withoutFallback.read(sessionControllerProvider).notices, isEmpty);
  });

  testWidgets('fallback notice renders without blocking ready workspace content', (
    tester,
  ) async {
    final container = (await tester.runAsync(
      () => _readyRemoteContainer(const {
        'WENYAO_RENDERER_FALLBACK': 'forced_software',
      }),
    ))!;
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    const expected = '当前已通过 WENYAO_RENDERER=software 启用软件渲染模式。';
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              final session = ref.watch(sessionControllerProvider);
              return Scaffold(
                body: Column(
                  children: [
                    const Expanded(
                      child: Center(child: Text('workspace-ready')),
                    ),
                    if (session.notices.isNotEmpty)
                      Material(
                        child: Wrap(
                          children: [
                            for (final notice in session.notices)
                              Text('• $notice'),
                          ],
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('workspace-ready'), findsOneWidget);
    expect(find.text('• $expected'), findsOneWidget);
  });
}
