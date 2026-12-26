import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final arch in ['x64', 'arm64']) {
    test('Info accepts macOS $arch system information', () {
      final info = Info.fromJson({
        'mode': 'sidecar',
        'platform': 'macos',
        'arch': arch,
        'detectors': ['llm_auto'],
        'export_engines': ['markdown', 'typst'],
        'formats': ['markdown', 'pdf'],
        'max_upload_bytes': 104857600,
      });
      expect(info.platform, 'macos');
      expect(info.arch, arch);
      expect(Info.fromJson(info.toJson()), info);
    });
  }

  test('local runtime DTOs accept Metal on Apple Silicon', () {
    final status = LocalRuntimeStatus.fromJson({
      'runtime_available': true,
      'runtime_variant': 'metal',
      'llama_version': 'b0000',
      'cpu_physical_cores': 12,
      'cpu_logical_cores': 12,
      'total_ram_mb': 32768,
      'available_ram_mb': 16384,
      'devices': [
        {
          'device_id': 'MTL0',
          'backend': 'metal',
          'name': 'Apple M-series GPU',
          'total_vram_mb': 16384,
          'free_vram_mb': 12288,
          'is_discrete': false,
        },
      ],
      'recommended_device_id': 'MTL0',
      'status': 'ready',
      'loaded_provider_id': 'local-metal',
      'loaded_model_id': 'qwen',
      'loaded_model_name': 'Qwen',
      'active_device': 'MTL0',
      'active_backend': 'metal',
      'active_ctx_size': 8192,
      'pid': 1234,
      'error_message': null,
    });
    expect(status.runtimeVariant, 'metal');
    expect(status.activeBackend, 'metal');
    expect(status.devices.single.deviceId, 'MTL0');
    expect(status.devices.single.backend, 'metal');
    expect(LocalRuntimeStatus.fromJson(status.toJson()), status);
  });
}
