import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:flutter/material.dart';

enum FeedbackTier { inline, banner, modal, recovery, chunk }

final class ErrorFeedback {
  const ErrorFeedback({
    required this.message,
    required this.tier,
    required this.action,
  });
  final String message;
  final FeedbackTier tier;
  final String action;
}

abstract final class ErrorFeedbackMapper {
  static ErrorFeedback fromWarning(WarningCode code) => switch (code) {
    WarningCode.FORMAT_FENCE_STRIPPED => _w(
      '外层代码围栏已清洗。',
      FeedbackTier.inline,
      '仅记录诊断',
    ),
    WarningCode.FORMAT_DEVIATION => _w(
      '输出格式偏移，已完整保留原文。',
      FeedbackTier.banner,
      '查看完整 Markdown',
    ),
    WarningCode.LANGUAGE_UNCERTAIN => _w(
      '源语言判定存疑，末尾说明已保留。',
      FeedbackTier.banner,
      '人工核对语言',
    ),
    WarningCode.DETECTOR_FALLBACK => _w(
      '检测器不可用或低置信，已回模型自判。',
      FeedbackTier.banner,
      '检查检测器设置',
    ),
    WarningCode.TARGET_CONFLICT => _w(
      '已按按钮选择的语言翻译，冲突尾注未作为目标。',
      FeedbackTier.banner,
      '检查目标语言',
    ),
    WarningCode.RATE_LIMIT_WAIT => _w(
      'Provider 限流，正在显示等待时间。',
      FeedbackTier.banner,
      '可暂停或取消',
    ),
    WarningCode.MODEL_LIST_UNAVAILABLE => _w(
      '模型列表不可用，可手动添加 Profile。',
      FeedbackTier.banner,
      '手动录入模型',
    ),
    WarningCode.PLACEHOLDER_RETRY => _w(
      '当前块正在自动修复保护标记一次。',
      FeedbackTier.chunk,
      '等待本次修复',
    ),
    WarningCode.ORIGINAL_PRESERVED => _w(
      '公式或结构校验未通过，已保留原文。',
      FeedbackTier.chunk,
      '人工单块重译',
    ),
    WarningCode.HISTORY_UNAVAILABLE => _w(
      '结果完整保留，但未写入历史。',
      FeedbackTier.banner,
      '检查历史设置',
    ),
    WarningCode.PARSE_UNCERTAIN => _w(
      '源页解析存在疑点，请人工核对。',
      FeedbackTier.chunk,
      '核对关联章节',
    ),
  };

  static ErrorFeedback fromError(ApiErrorCode code) => switch (code) {
    ApiErrorCode.E_AUTH_SESSION_INVALID => _e(
      '本地会话已失效。',
      FeedbackTier.recovery,
      '重新握手后再显式重试',
    ),
    ApiErrorCode.E_AUTH_BEARER_INVALID => _e(
      '远程 Bearer 缺失或失效。',
      FeedbackTier.modal,
      '前往设置重新录入',
    ),
    ApiErrorCode.E_AUTH_FORBIDDEN => _e(
      '当前模式、路径或出站策略禁止此操作。',
      FeedbackTier.banner,
      '检查路径与连接模式',
    ),
    ApiErrorCode.E_AUTH_API_KEY_MISSING => _e(
      '当前 Provider 缺少 API Key。',
      FeedbackTier.modal,
      '定位 Provider 凭证',
    ),
    ApiErrorCode.E_AUTH_API_KEY_INVALID => _e(
      'API Key 无效或模型无权限。',
      FeedbackTier.modal,
      '重新保存并测试',
    ),
    ApiErrorCode.E_AUTH_STORE_UNAVAILABLE => _e(
      '系统凭证库不可用。',
      FeedbackTier.recovery,
      '解锁后重试，不回退明文',
    ),
    ApiErrorCode.E_NETWORK_TIMEOUT => _e(
      '连接、首字或读取超时。',
      FeedbackTier.banner,
      '保留部分输出并显式重试',
    ),
    ApiErrorCode.E_NETWORK_PROXY_ERROR => _e(
      '代理握手或隧道失败。',
      FeedbackTier.banner,
      '检查代理，不偷偷直连',
    ),
    ApiErrorCode.E_NETWORK_UNREACHABLE => _e(
      '目标 DNS、TLS 或连接不可达。',
      FeedbackTier.banner,
      '检查 Provider 主机',
    ),
    ApiErrorCode.E_LLM_RATE_LIMITED => _e(
      '短期窗口仍受限或等待预算已用尽。',
      FeedbackTier.banner,
      '等待后显式重试或取消',
    ),
    ApiErrorCode.E_LLM_QUOTA_EXHAUSTED => _e(
      '当前模型周期或账户额度耗尽。',
      FeedbackTier.modal,
      '仅经确认使用备用模型',
    ),
    ApiErrorCode.E_LLM_CONTEXT_OVERFLOW => _e(
      '输入或输出超出模型上下文预算。',
      FeedbackTier.modal,
      '缩短输入或调整 Profile',
    ),
    ApiErrorCode.E_LLM_CONTENT_FILTERED => _e(
      '上游内容策略拦截。',
      FeedbackTier.inline,
      '查看安全说明',
    ),
    ApiErrorCode.E_LLM_UPSTREAM_5XX => _e(
      '上游服务错误或 overloaded。',
      FeedbackTier.banner,
      '稍后显式重试',
    ),
    ApiErrorCode.E_LLM_PROTOCOL_ERROR => _e(
      '模型流畸形或缺完成标志，结果不完整。',
      FeedbackTier.banner,
      '检查原始输出与诊断',
    ),
    ApiErrorCode.E_LLM_REQUEST_REJECTED => _e(
      '模型名、参数或能力不匹配。',
      FeedbackTier.modal,
      '修正 Profile 与路由',
    ),
    ApiErrorCode.E_DOC_UNSUPPORTED_FORMAT => _e(
      '文档格式未开放或文件签名不匹配。',
      FeedbackTier.inline,
      '查看 Info 支持格式',
    ),
    ApiErrorCode.E_DOC_FILE_TOO_LARGE => _e(
      '文档超过上传或解析限制。',
      FeedbackTier.inline,
      '压缩或拆分文档',
    ),
    ApiErrorCode.E_DOC_ENCRYPTED_PDF => _e(
      'PDF 加密或禁止提取。',
      FeedbackTier.inline,
      '合法解除密码后重导',
    ),
    ApiErrorCode.E_DOC_NO_TEXT_LAYER => _e(
      '未检测到文本层，可能为扫描件。',
      FeedbackTier.inline,
      '外部 OCR 后导入',
    ),
    ApiErrorCode.E_DOC_PARSE_FAILED => _e(
      '文档损坏、编码不可靠或解析失败。',
      FeedbackTier.inline,
      '修复文件或另存 UTF-8',
    ),
    ApiErrorCode.E_DOC_PARSE_TIMEOUT => _e(
      '文档解析超时。',
      FeedbackTier.inline,
      '显式重试或拆分文件',
    ),
    ApiErrorCode.E_EXPORT_TYPST_FAILED => _e(
      'Typst 排版失败。',
      FeedbackTier.modal,
      '改导出 Markdown',
    ),
    ApiErrorCode.E_EXPORT_TIMEOUT => _e(
      '导出超时，临时文件已清理。',
      FeedbackTier.modal,
      '重试 PDF 或改 Markdown',
    ),
    ApiErrorCode.E_EXPORT_FONT_MISSING => _e(
      '导出缺少字体或字形。',
      FeedbackTier.modal,
      '修复字体或改 Markdown',
    ),
    ApiErrorCode.E_EXPORT_IO_DENIED => _e(
      '导出位置不可写。',
      FeedbackTier.inline,
      '重新选择保存位置',
    ),
    ApiErrorCode.E_VALIDATION_EMPTY_INPUT => _e(
      '输入或必填字段为空。',
      FeedbackTier.inline,
      '补全字段后重试',
    ),
    ApiErrorCode.E_VALIDATION_SCHEMA_ERROR => _e(
      '字段、范围、路由或游标校验失败。',
      FeedbackTier.inline,
      '按定位修正配置',
    ),
    ApiErrorCode.E_VALIDATION_BODY_TOO_LARGE => _e(
      '普通 JSON 请求过大。',
      FeedbackTier.inline,
      '缩小输入或使用文档导入',
    ),
    ApiErrorCode.E_VALIDATION_MEDIA_TYPE => _e(
      '请求媒体类型不受支持。',
      FeedbackTier.modal,
      '修正 JSON 或 multipart 类型',
    ),
    ApiErrorCode.E_VALIDATION_ACCEPT => _e(
      '服务端不接受所选响应格式。',
      FeedbackTier.modal,
      '检查 Accept 与导出格式',
    ),
    ApiErrorCode.E_SYSTEM_NOT_FOUND => _e(
      '请求的资源不存在。',
      FeedbackTier.inline,
      '刷新列表并移除失效引用',
    ),
    ApiErrorCode.E_SYSTEM_METHOD => _e(
      '客户端方法或版本不匹配。',
      FeedbackTier.banner,
      '停止操作并升级客户端',
    ),
    ApiErrorCode.E_SYSTEM_CONFLICT => _e(
      '运行代次、引用或任务状态冲突。',
      FeedbackTier.modal,
      '读取最新详情后决定',
    ),
    ApiErrorCode.E_SYSTEM_CURSOR_EXPIRED => _e(
      '事件游标已过期。',
      FeedbackTier.banner,
      '自动读取 Detail 快照恢复',
    ),
    ApiErrorCode.E_SYSTEM_CANCELLED => _e(
      '任务已取消，已保留可用快照。',
      FeedbackTier.chunk,
      '查看已完成内容',
    ),
    ApiErrorCode.E_SYSTEM_PAUSED => _e(
      '任务已落盘暂停。',
      FeedbackTier.chunk,
      '由用户显式恢复',
    ),
    ApiErrorCode.E_SYSTEM_DB_LOCKED => _e(
      '数据库暂时锁定。',
      FeedbackTier.recovery,
      '稍后重试，不重复写入',
    ),
    ApiErrorCode.E_SYSTEM_UNAVAILABLE => _e(
      '服务正在关闭、迁移或队列已满。',
      FeedbackTier.recovery,
      '保留草稿并显式重连',
    ),
    ApiErrorCode.E_SYSTEM_INTERNAL_ERROR => _e(
      '服务内部错误，操作未确认成功。',
      FeedbackTier.recovery,
      '复制请求 ID 与脱敏诊断',
    ),
    ApiErrorCode.unknown => _e(
      '收到未知版本错误，已停止自动动作。',
      FeedbackTier.modal,
      '查看安全消息与请求 ID',
    ),
  };

  static ErrorFeedback _w(String message, FeedbackTier tier, String action) =>
      ErrorFeedback(message: message, tier: tier, action: action);
  static ErrorFeedback _e(String message, FeedbackTier tier, String action) =>
      ErrorFeedback(message: message, tier: tier, action: action);
}

final class ErrorFeedbackBanner extends StatelessWidget {
  const ErrorFeedbackBanner({
    super.key,
    required this.feedback,
    this.requestId,
    this.onAction,
  });
  final ErrorFeedback feedback;
  final String? requestId;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final error =
        feedback.tier == FeedbackTier.recovery ||
        feedback.tier == FeedbackTier.modal;
    return Semantics(
      liveRegion: true,
      child: Card(
        color: error ? Theme.of(context).colorScheme.errorContainer : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(error ? Icons.error_outline : Icons.info_outline),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Text(
                  '${feedback.message}${requestId == null ? '' : '\n请求 ID：$requestId'}',
                ),
              ),
              if (onAction != null)
                TextButton(onPressed: onAction, child: Text(feedback.action)),
            ],
          ),
        ),
      ),
    );
  }
}
