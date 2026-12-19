import 'dart:async';

import 'package:flutter/material.dart';

final class RateLimitBanner extends StatefulWidget {
  const RateLimitBanner({
    super.key,
    required this.retryAfterMs,
    this.providerName,
    this.onCancel,
    this.onPause,
  });
  final int retryAfterMs;
  final String? providerName;
  final VoidCallback? onCancel;
  final VoidCallback? onPause;
  @override
  State<RateLimitBanner> createState() => _RateLimitBannerState();
}

final class _RateLimitBannerState extends State<RateLimitBanner> {
  final _stopwatch = Stopwatch()..start();
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _stopwatch.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining =
        Duration(milliseconds: widget.retryAfterMs) - _stopwatch.elapsed;
    final seconds = remaining <= Duration.zero
        ? 0
        : (remaining.inMilliseconds / 1000).ceil();
    return Semantics(
      liveRegion: true,
      child: MaterialBanner(
        leading: const Icon(Icons.schedule),
        content: Text(
          '${widget.providerName ?? '当前 Provider'} 限流等待中：${seconds}s（不会自动重发计费请求）',
        ),
        actions: [
          if (widget.onPause != null)
            TextButton(onPressed: widget.onPause, child: const Text('暂停')),
          if (widget.onCancel != null)
            TextButton(onPressed: widget.onCancel, child: const Text('取消')),
        ],
      ),
    );
  }
}
