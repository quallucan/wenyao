import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/privacy/route_privacy.dart';
import 'package:ai_translator/core/widgets/privacy_route_badge.dart';
import 'package:flutter/material.dart' hide Route;

final class QuotaExhaustedDialog extends StatelessWidget {
  const QuotaExhaustedDialog({
    super.key,
    required this.error,
    required this.currentRoute,
    this.fallbackRoute,
    this.fallbackPrivacy,
    this.attemptedRoutes = const {},
  });
  final ApiErrorDto error;
  final Route currentRoute;
  final Route? fallbackRoute;
  final RoutePrivacy? fallbackPrivacy;
  final Set<String> attemptedRoutes;

  static Future<Route?> show(
    BuildContext context, {
    required ApiErrorDto error,
    required Route currentRoute,
    Route? fallbackRoute,
    RoutePrivacy? fallbackPrivacy,
    Set<String> attemptedRoutes = const {},
  }) => showDialog<Route>(
    context: context,
    builder: (dialogContext) => QuotaExhaustedDialog(
      error: error,
      currentRoute: currentRoute,
      fallbackRoute: fallbackRoute,
      fallbackPrivacy: fallbackPrivacy,
      attemptedRoutes: attemptedRoutes,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final fallbackKey = fallbackRoute == null
        ? null
        : '${fallbackRoute!.providerId}/${fallbackRoute!.modelId}';
    final attempted =
        fallbackKey != null && attemptedRoutes.contains(fallbackKey);
    return AlertDialog(
      icon: const Icon(Icons.account_balance_wallet_outlined),
      title: const Text('模型额度已耗尽'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('额度范围：${error.quotaScope?.name ?? 'unknown'}'),
              const SizedBox(height: 12),
              Text('当前模型：${currentRoute.providerId} / ${currentRoute.modelId}'),
              if (fallbackRoute != null) ...[
                const SizedBox(height: 12),
                Text(
                  '备用模型：${fallbackRoute!.providerId} / ${fallbackRoute!.modelId}',
                ),
                if (fallbackPrivacy != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: PrivacyRouteBadge(route: fallbackPrivacy!),
                  ),
                if (attempted)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('已尝试过该备用路由，禁止循环回退。'),
                  ),
              ] else
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('未配置备用模型。'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('前往设置'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消任务/关闭'),
        ),
        FilledButton(
          onPressed: fallbackRoute == null || attempted
              ? null
              : () => Navigator.of(context).pop(fallbackRoute),
          child: const Text('确认使用备用模型'),
        ),
      ],
    );
  }
}
