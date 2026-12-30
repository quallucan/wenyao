String? rendererFallbackNotice(Map<String, String> environment) {
  switch (environment['WENYAO_RENDERER_FALLBACK']) {
    case 'nvidia_driver_mismatch':
      return _nvidiaDriverMismatchNotice(
        environment['WENYAO_RENDERER_DETAIL'],
      );
    case 'gl_probe_failed':
    case 'd3d11_hardware_unavailable':
    case 'angle_init_failed':
    case 'first_frame_timeout':
      return '检测到当前图形硬件加速不可用，界面已自动切换兼容渲染模式以防黑屏；请检查显卡驱动或重启系统后恢复。';
    case 'forced_software':
      return '当前已通过 WENYAO_RENDERER=software 启用软件渲染模式。';
    default:
      return null;
  }
}

String _nvidiaDriverMismatchNotice(String? detail) {
  final formattedDetail = _formatNvidiaDetail(detail);
  final suffix = formattedDetail == null ? '' : '（$formattedDetail）';
  return '检测到 NVIDIA 驱动内核与用户态版本不一致$suffix，界面已自动切换软件渲染以防黑屏；重启系统后将恢复硬件加速。';
}

String? _formatNvidiaDetail(String? detail) {
  if (detail == null || detail.trim().isEmpty) return null;
  String? kernel;
  String? userspace;
  for (final component in detail.split(',')) {
    final separator = component.indexOf('=');
    if (separator < 0) continue;
    final key = component.substring(0, separator).trim();
    final value = component.substring(separator + 1).trim();
    if (value.isEmpty) continue;
    if (key == 'kernel') kernel = value;
    if (key == 'userspace') userspace = value;
  }
  final formatted = <String>[
    if (kernel != null) '内核 $kernel',
    if (userspace != null) '系统库 $userspace',
  ];
  if (formatted.isNotEmpty) return formatted.join(' / ');
  return detail.trim();
}
