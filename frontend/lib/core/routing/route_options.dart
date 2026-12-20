import 'package:ai_translator/core/contracts/contracts.dart';

bool isPureOcrAdapter(AdapterType adapter) =>
    adapter == AdapterType.mistral_ocr || adapter == AdapterType.mineru_ocr;

final class ProviderModelOption {
  const ProviderModelOption({required this.provider, required this.model});

  final ProviderDto provider;
  final ModelProfile model;

  Route get route =>
      Route(providerId: provider.providerId, modelId: model.modelId);

  bool get isOcrNamed => model.modelId.toLowerCase().contains('ocr');
}

List<ProviderModelOption> routeModelOptions(
  List<ProviderDto> providers, {
  bool includePureOcr = false,
  bool prioritizeOcr = false,
}) {
  final options = [
    for (final provider in providers)
      if (includePureOcr || !isPureOcrAdapter(provider.adapterType))
        for (final model in provider.models)
          ProviderModelOption(provider: provider, model: model),
  ];
  if (!prioritizeOcr) return options;
  return [
    ...options.where((option) => isPureOcrAdapter(option.provider.adapterType)),
    ...options.where(
      (option) =>
          !isPureOcrAdapter(option.provider.adapterType) && option.isOcrNamed,
    ),
    ...options.where(
      (option) =>
          !isPureOcrAdapter(option.provider.adapterType) && !option.isOcrNamed,
    ),
  ];
}
