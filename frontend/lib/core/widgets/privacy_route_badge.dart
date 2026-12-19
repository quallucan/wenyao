import 'package:ai_translator/core/privacy/route_privacy.dart';
import 'package:ai_translator/core/theme/color_tokens.dart';
import 'package:flutter/material.dart';

final class PrivacyRouteBadge extends StatelessWidget {
  const PrivacyRouteBadge({super.key, required this.route});
  final RoutePrivacy route;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<ColorTokens>()!;
    final (foreground, background, icon) = switch (route.fact) {
      RouteFact.localOffline => (
        colors.privacyLocalFg,
        colors.privacyLocalBg,
        Icons.computer,
      ),
      RouteFact.cloudExternal => (
        colors.privacyCloudFg,
        colors.privacyCloudBg,
        Icons.cloud_outlined,
      ),
      RouteFact.remoteBackend => (
        colors.privacyRemoteFg,
        colors.privacyRemoteBg,
        Icons.dns_outlined,
      ),
    };
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        Chip(
          avatar: Icon(icon, size: 17, color: foreground),
          label: Text(route.label, style: TextStyle(color: foreground)),
          backgroundColor: background,
          side: BorderSide.none,
          visualDensity: VisualDensity.compact,
        ),
        if (route.externalDetector)
          Chip(
            avatar: const Icon(Icons.travel_explore, size: 17),
            label: const Text('外部语种检测'),
            visualDensity: VisualDensity.compact,
          ),
      ],
    );
  }
}
