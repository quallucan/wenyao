import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:flutter_test/flutter_test.dart';

List<Map<String, Object?>> _samples() {
  final design = File('../docs/design/02-backend-design.md').readAsStringSync();
  final section = design.indexOf('### 3.6');
  final start = design.indexOf('```jsonl', section) + 8;
  final end = design.indexOf('```', start);
  return design
      .substring(start, end)
      .trim()
      .split('\n')
      .map((line) => (jsonDecode(line) as Map).cast<String, Object?>())
      .toList();
}

void _roundTrip<T>(T value, Json Function(T) encode, T Function(Json) decode) {
  expect(decode(encode(value)), value);
}

void main() {
  final samples = _samples();
  Json response(Map<String, Object?> sample) => jsonMap(sample['response']);
  Json body(Map<String, Object?> sample) => jsonMap(sample['body']);

  test('all 37 frozen HTTP samples are present exactly once', () {
    expect(samples.length, 37);
    expect(samples.map((s) => s['n']), List.generate(37, (i) => i + 1));
  });

  for (final sample in samples) {
    final n = sample['n']! as int;
    test('sample $n DTO round trip', () {
      switch (n) {
        case 1:
          final dto = Health.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), Health.fromJson);
          expect(dto.toJson(), response(sample));
        case 2:
          final dto = Info.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), Info.fromJson);
          expect(dto.toJson(), response(sample));
        case 3 || 7:
          _roundTrip(
            AcceptedResponse.fromJson(response(sample)),
            (v) => v.toJson(),
            AcceptedResponse.fromJson,
          );
        case 4:
          final dto = Catalog.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), Catalog.fromJson);
          expect(dto.items.single.code, 'de');
        case 5:
          final request = WordRequest.fromJson(body(sample));
          _roundTrip(request, (v) => v.toJson(), WordRequest.fromJson);
          final done = DoneResponse.fromJson(response(sample));
          _roundTrip(done, (v) => v.toJson(), DoneResponse.fromJson);
          expect(done.toJson(), response(sample));
        case 6:
          final request = TextRequest.fromJson(body(sample));
          _roundTrip(request, (v) => v.toJson(), TextRequest.fromJson);
          final done = DoneResponse.fromJson(response(sample));
          _roundTrip(done, (v) => v.toJson(), DoneResponse.fromJson);
          expect(done.finalText, '【英语】 自旋守恒。');
        case 8:
          final dto = DocumentOverview.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), DocumentOverview.fromJson);
          expect(dto.toJson(), response(sample));
          expect(LocalFileRequest(r'C:\Papers\a.txt').toJson(), {
            'local_path': r'C:\Papers\a.txt',
          });
        case 9:
          final dto = PageResponse.fromJson(
            response(sample),
            DocumentSummary.fromJson,
            (v) => v.toJson(),
          );
          _roundTrip(
            dto,
            (v) => v.toJson(),
            (j) => PageResponse.fromJson(
              j,
              DocumentSummary.fromJson,
              (v) => v.toJson(),
            ),
          );
          expect(dto.toJson(), response(sample));
        case 10:
          final dto = DocumentDetail.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), DocumentDetail.fromJson);
          expect(dto.toJson(), response(sample));
        case 11:
          _roundTrip(
            DocumentStartRequest.fromJson(body(sample)),
            (v) => v.toJson(),
            DocumentStartRequest.fromJson,
          );
          _roundTrip(
            DocumentControlResponse.fromJson(response(sample)),
            (v) => v.toJson(),
            DocumentControlResponse.fromJson,
          );
        case 12:
          expect(jsonMap(sample['query'])['run_id'], isNotNull);
          expect(jsonMap(sample['headers'])['Last-Event-ID'], endsWith(':1'));
        case 13 || 15:
          _roundTrip(
            DocumentControlResponse.fromJson(response(sample)),
            (v) => v.toJson(),
            DocumentControlResponse.fromJson,
          );
        case 14:
          _roundTrip(
            DocumentResumeRequest.fromJson(body(sample)),
            (v) => v.toJson(),
            DocumentResumeRequest.fromJson,
          );
          _roundTrip(
            DocumentControlResponse.fromJson(response(sample)),
            (v) => v.toJson(),
            DocumentControlResponse.fromJson,
          );
        case 16:
          _roundTrip(
            DocumentRetryRequest.fromJson(body(sample)),
            (v) => v.toJson(),
            DocumentRetryRequest.fromJson,
          );
          _roundTrip(
            DocumentControlResponse.fromJson(response(sample)),
            (v) => v.toJson(),
            DocumentControlResponse.fromJson,
          );
        case 17:
          final dto = DocumentExportRequest.fromJson(body(sample));
          _roundTrip(dto, (v) => v.toJson(), DocumentExportRequest.fromJson);
          expect(dto.format, ExportFormat.pdf);
          expect(sample['binary'], 'application/pdf');
        case 18 || 22 || 32 || 36:
          expect(sample['response'], isNull);
        case 19:
          final items = dtoList(sample['response'], ProviderDto.fromJson);
          for (final item in items) {
            _roundTrip(item, (v) => v.toJson(), ProviderDto.fromJson);
            expect(item.toJson(), jsonList(sample['response']).single);
            expect(item.toJson().containsKey('api_key'), isFalse);
          }
        case 20 || 21:
          final request = ProviderWrite.fromJson(body(sample));
          _roundTrip(request, (v) => v.toJson(), ProviderWrite.fromJson);
          expect(request.toJson(), body(sample));
          final dto = ProviderDto.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), ProviderDto.fromJson);
          expect(dto.toJson(), response(sample));
        case 23:
          _roundTrip(
            ProviderTestRequest.fromJson(body(sample)),
            (v) => v.toJson(),
            ProviderTestRequest.fromJson,
          );
          final dto = DiagnosticResponse.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), DiagnosticResponse.fromJson);
          expect(dto.toJson(), response(sample));
        case 24:
          final dto = ModelsResponse.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), ModelsResponse.fromJson);
          expect(dto.toJson(), response(sample));
        case 25:
          final dto = SettingsDto.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), SettingsDto.fromJson);
          expect(dto.toJson(), response(sample));
        case 26:
          _roundTrip(
            SettingsPatch.fromJson(body(sample)),
            (v) => v.toJson(),
            SettingsPatch.fromJson,
          );
          final dto = SettingsDto.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), SettingsDto.fromJson);
          expect(dto.docConcurrency, 3);
        case 27:
          final dto = SettingsBundle.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), SettingsBundle.fromJson);
          expect(dto.toJson(), response(sample));
        case 28:
          _roundTrip(
            SettingsBundle.fromJson(body(sample)),
            (v) => v.toJson(),
            SettingsBundle.fromJson,
          );
          _roundTrip(
            SettingsDto.fromJson(response(sample)),
            (v) => v.toJson(),
            SettingsDto.fromJson,
          );
        case 29:
          final items = dtoList(sample['response'], GlossaryDto.fromJson);
          for (final item in items) {
            _roundTrip(item, (v) => v.toJson(), GlossaryDto.fromJson);
            expect(item.toJson(), jsonList(sample['response']).single);
          }
        case 30 || 31:
          _roundTrip(
            GlossaryWrite.fromJson(body(sample)),
            (v) => v.toJson(),
            GlossaryWrite.fromJson,
          );
          final dto = GlossaryDto.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), GlossaryDto.fromJson);
          expect(dto.toJson(), response(sample));
        case 33:
          final dto = PageResponse.fromJson(
            response(sample),
            HistoryItem.fromJson,
            (v) => v.toJson(),
          );
          _roundTrip(
            dto,
            (v) => v.toJson(),
            (j) => PageResponse.fromJson(
              j,
              HistoryItem.fromJson,
              (v) => v.toJson(),
            ),
          );
          expect(dto.toJson(), response(sample));
        case 34 || 35:
          final dto = HistoryItem.fromJson(response(sample));
          _roundTrip(dto, (v) => v.toJson(), HistoryItem.fromJson);
          expect(dto.toJson(), response(sample));
        case 37:
          expect(jsonMap(sample['response'])['deleted'], 1);
          expect(
            HistoryFilter.fromJson({'task_type': 'word', 'is_pinned': false})
                .toQuery(),
            {'task_type': 'word', 'is_pinned': 'false'},
          );
      }
    });
  }

  test(
    'ProviderWrite distinguishes omission, null, value, and header replacement',
    () {
      const base = ProviderWrite(
        name: 'Lab',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://lab.example',
      );
      expect(base.toJson().containsKey('api_key'), isFalse);
      expect(base.toJson().containsKey('headers'), isFalse);
      const clear = ProviderWrite(
        name: 'Lab',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://lab.example',
        apiKey: null,
        headers: <String, String>{},
      );
      expect(clear.toJson()['api_key'], isNull);
      expect(clear.toJson()['headers'], isEmpty);
      const replace = ProviderWrite(
        name: 'Lab',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://lab.example',
        apiKey: 'new-secret',
        headers: {'X-Lab': 'secret'},
      );
      expect(replace.toJson()['api_key'], 'new-secret');
      expect(ProviderWrite.fromJson(replace.toJson()), replace);
    },
  );

  test('all 40 errors plus unknown and all 11 warnings round trip', () {
    final codes = ApiErrorCode.values
        .where((c) => c != ApiErrorCode.unknown)
        .toList();
    expect(codes.length, 40);
    for (final code in [...codes, ApiErrorCode.unknown]) {
      final dto = ApiErrorDto(
        code: code,
        rawCode: code == ApiErrorCode.unknown ? 'E_FUTURE' : null,
        message: 'safe',
        retryable: false,
        requestId: '00000000-0000-4000-8000-000000000001',
      );
      _roundTrip(dto, (v) => v.toJson(), ApiErrorDto.fromJson);
    }
    expect(WarningCode.values.length, 11);
    for (final code in WarningCode.values) {
      final dto = WarningDto(code, 'safe', retryAfterMs: 0, chunkIndex: 2);
      _roundTrip(dto, (v) => v.toJson(), WarningDto.fromJson);
    }
  });

  test('recursive SettingsPatch rejects unknown keys and invalid null', () {
    final patch = SettingsPatch.fromJson({
      'ui': {'scale_percent': 125},
      'routes': {'word': null},
    });
    final merged = const SettingsDto().apply(patch);
    expect(merged.ui.scalePercent, 125);
    expect(merged.routes.word, isNull);
    expect(() => SettingsPatch.fromJson({}), throwsFormatException);
    expect(
      () => SettingsPatch.fromJson({
        'ui': {'theme': null},
      }),
      throwsFormatException,
    );
    expect(
      () => Health.fromJson({
        ...Health.fromJson(response(samples[0])).toJson(),
        'extra': 1,
      }),
      throwsFormatException,
    );
  });
}
