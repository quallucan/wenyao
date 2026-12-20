from enum import StrEnum

from pydantic import MISSING

from .types import DTO, N, NonEmpty, U


class ErrorCode(StrEnum):
    E_AUTH_SESSION_INVALID = "E_AUTH_SESSION_INVALID"
    E_AUTH_BEARER_INVALID = "E_AUTH_BEARER_INVALID"
    E_AUTH_FORBIDDEN = "E_AUTH_FORBIDDEN"
    E_AUTH_API_KEY_MISSING = "E_AUTH_API_KEY_MISSING"
    E_AUTH_API_KEY_INVALID = "E_AUTH_API_KEY_INVALID"
    E_AUTH_STORE_UNAVAILABLE = "E_AUTH_STORE_UNAVAILABLE"
    E_NETWORK_TIMEOUT = "E_NETWORK_TIMEOUT"
    E_NETWORK_PROXY_ERROR = "E_NETWORK_PROXY_ERROR"
    E_NETWORK_UNREACHABLE = "E_NETWORK_UNREACHABLE"
    E_LLM_RATE_LIMITED = "E_LLM_RATE_LIMITED"
    E_LLM_QUOTA_EXHAUSTED = "E_LLM_QUOTA_EXHAUSTED"
    E_LLM_CONTEXT_OVERFLOW = "E_LLM_CONTEXT_OVERFLOW"
    E_LLM_CONTENT_FILTERED = "E_LLM_CONTENT_FILTERED"
    E_LLM_UPSTREAM_5XX = "E_LLM_UPSTREAM_5XX"
    E_LLM_PROTOCOL_ERROR = "E_LLM_PROTOCOL_ERROR"
    E_LLM_REQUEST_REJECTED = "E_LLM_REQUEST_REJECTED"
    E_DOC_UNSUPPORTED_FORMAT = "E_DOC_UNSUPPORTED_FORMAT"
    E_DOC_FILE_TOO_LARGE = "E_DOC_FILE_TOO_LARGE"
    E_DOC_ENCRYPTED_PDF = "E_DOC_ENCRYPTED_PDF"
    E_DOC_NO_TEXT_LAYER = "E_DOC_NO_TEXT_LAYER"
    E_DOC_PARSE_FAILED = "E_DOC_PARSE_FAILED"
    E_DOC_PARSE_TIMEOUT = "E_DOC_PARSE_TIMEOUT"
    E_EXPORT_TYPST_FAILED = "E_EXPORT_TYPST_FAILED"
    E_EXPORT_TIMEOUT = "E_EXPORT_TIMEOUT"
    E_EXPORT_FONT_MISSING = "E_EXPORT_FONT_MISSING"
    E_EXPORT_IO_DENIED = "E_EXPORT_IO_DENIED"
    E_VALIDATION_EMPTY_INPUT = "E_VALIDATION_EMPTY_INPUT"
    E_VALIDATION_SCHEMA_ERROR = "E_VALIDATION_SCHEMA_ERROR"
    E_VALIDATION_BODY_TOO_LARGE = "E_VALIDATION_BODY_TOO_LARGE"
    E_VALIDATION_MEDIA_TYPE = "E_VALIDATION_MEDIA_TYPE"
    E_VALIDATION_ACCEPT = "E_VALIDATION_ACCEPT"
    E_SYSTEM_NOT_FOUND = "E_SYSTEM_NOT_FOUND"
    E_SYSTEM_METHOD = "E_SYSTEM_METHOD"
    E_SYSTEM_CONFLICT = "E_SYSTEM_CONFLICT"
    E_SYSTEM_CURSOR_EXPIRED = "E_SYSTEM_CURSOR_EXPIRED"
    E_SYSTEM_CANCELLED = "E_SYSTEM_CANCELLED"
    E_SYSTEM_PAUSED = "E_SYSTEM_PAUSED"
    E_SYSTEM_DB_LOCKED = "E_SYSTEM_DB_LOCKED"
    E_SYSTEM_UNAVAILABLE = "E_SYSTEM_UNAVAILABLE"
    E_SYSTEM_INTERNAL_ERROR = "E_SYSTEM_INTERNAL_ERROR"


DEFAULTS = {
    ErrorCode.E_AUTH_SESSION_INVALID: (401, False, "本地会话令牌缺失、非法或过期"),
    ErrorCode.E_AUTH_BEARER_INVALID: (401, False, "远程令牌缺失或失效"),
    ErrorCode.E_AUTH_FORBIDDEN: (403, False, "对端、来源、模式、路径或出站策略禁止"),
    ErrorCode.E_AUTH_API_KEY_MISSING: (403, False, "路由要求凭证但未配置"),
    ErrorCode.E_AUTH_API_KEY_INVALID: (403, False, "上游返回鉴权失败或模型权限不足"),
    ErrorCode.E_AUTH_STORE_UNAVAILABLE: (503, True, "OS凭证库锁定或不可访问"),
    ErrorCode.E_NETWORK_TIMEOUT: (504, True, "连接、首字、读取或总时间超限"),
    ErrorCode.E_NETWORK_PROXY_ERROR: (502, True, "代理握手或隧道失败"),
    ErrorCode.E_NETWORK_UNREACHABLE: (502, True, "DNS、TLS或目标连接失败"),
    ErrorCode.E_LLM_RATE_LIMITED: (429, True, "短期窗口仍受限，自动等待关闭或次数已满"),
    ErrorCode.E_LLM_QUOTA_EXHAUSTED: (429, False, "已确认周、计费周期或账户额度耗尽"),
    ErrorCode.E_LLM_CONTEXT_OVERFLOW: (422, False, "输入预算不足、孤立元素过长或输出截断"),
    ErrorCode.E_LLM_CONTENT_FILTERED: (422, False, "供应商明确拦截，附安全可读原因"),
    ErrorCode.E_LLM_UPSTREAM_5XX: (502, True, "上游服务错误或过载"),
    ErrorCode.E_LLM_PROTOCOL_ERROR: (502, True, "缺失完成标志、畸形流或空结果"),
    ErrorCode.E_LLM_REQUEST_REJECTED: (422, False, "上游模型、请求参数或能力不匹配"),
    ErrorCode.E_DOC_UNSUPPORTED_FORMAT: (415, False, "格式未开放或签名不匹配"),
    ErrorCode.E_DOC_FILE_TOO_LARGE: (413, False, "上传、解压、页数或块数超限"),
    ErrorCode.E_DOC_ENCRYPTED_PDF: (422, False, "需密码或不允许提取"),
    ErrorCode.E_DOC_NO_TEXT_LAYER: (422, False, "全文无可提取文本，提示外部OCR"),
    ErrorCode.E_DOC_PARSE_FAILED: (422, False, "文件损坏、编码不可靠或无法构建IR"),
    ErrorCode.E_DOC_PARSE_TIMEOUT: (504, True, "解析子进程超时"),
    ErrorCode.E_EXPORT_TYPST_FAILED: (500, False, "全源码降级后仍编译失败"),
    ErrorCode.E_EXPORT_TIMEOUT: (504, True, "导出超过总时限"),
    ErrorCode.E_EXPORT_FONT_MISSING: (500, False, "必需字体缺失或缺字无法回退"),
    ErrorCode.E_EXPORT_IO_DENIED: (403, False, "导出工作区不可写"),
    ErrorCode.E_VALIDATION_EMPTY_INPUT: (422, False, "空白输入或空词条"),
    ErrorCode.E_VALIDATION_SCHEMA_ERROR: (422, False, "字段、游标语法、模型关联或导入校验失败"),
    ErrorCode.E_VALIDATION_BODY_TOO_LARGE: (413, False, "非文档请求过大"),
    ErrorCode.E_VALIDATION_MEDIA_TYPE: (415, False, "不支持的请求媒体类型"),
    ErrorCode.E_VALIDATION_ACCEPT: (406, False, "不接受所选响应格式"),
    ErrorCode.E_SYSTEM_NOT_FOUND: (404, False, "路径、任务或所属资源不存在"),
    ErrorCode.E_SYSTEM_METHOD: (405, False, "方法未开放"),
    ErrorCode.E_SYSTEM_CONFLICT: (409, False, "重复ID、引用冲突、错误运行代次或非法状态"),
    ErrorCode.E_SYSTEM_CURSOR_EXPIRED: (410, False, "事件窗口淘汰或进程重启，重新读取详情"),
    ErrorCode.E_SYSTEM_CANCELLED: (409, False, "主动取消，原流终结"),
    ErrorCode.E_SYSTEM_PAUSED: (409, False, "已落盘暂停，原流终结，可显式续译"),
    ErrorCode.E_SYSTEM_DB_LOCKED: (503, True, "写锁等待超过时限"),
    ErrorCode.E_SYSTEM_UNAVAILABLE: (503, True, "正在关闭、迁移或执行队列满"),
    ErrorCode.E_SYSTEM_INTERNAL_ERROR: (500, False, "数据库I/O、完整性或未分类内部错误"),
}


class WarningCode(StrEnum):
    FORMAT_FENCE_STRIPPED = "FORMAT_FENCE_STRIPPED"
    FORMAT_DEVIATION = "FORMAT_DEVIATION"
    LANGUAGE_UNCERTAIN = "LANGUAGE_UNCERTAIN"
    DETECTOR_FALLBACK = "DETECTOR_FALLBACK"
    TARGET_CONFLICT = "TARGET_CONFLICT"
    RATE_LIMIT_WAIT = "RATE_LIMIT_WAIT"
    MODEL_LIST_UNAVAILABLE = "MODEL_LIST_UNAVAILABLE"
    PLACEHOLDER_RETRY = "PLACEHOLDER_RETRY"
    ORIGINAL_PRESERVED = "ORIGINAL_PRESERVED"
    HISTORY_UNAVAILABLE = "HISTORY_UNAVAILABLE"
    PARSE_UNCERTAIN = "PARSE_UNCERTAIN"


class QuotaScope(StrEnum):
    window = "window"
    weekly = "weekly"
    billing = "billing"
    account = "account"
    unknown = "unknown"


class ErrorDetails(DTO):
    field: NonEmpty | MISSING = MISSING
    line: N | MISSING = MISSING
    chunk_id: U | MISSING = MISSING
    provider_id: U | MISSING = MISSING
    upstream_status: N | MISSING = MISSING
    fallback_provider_id: U | MISSING = MISSING
    fallback_model_id: NonEmpty | MISSING = MISSING


class AppError(Exception):
    def __init__(
        self,
        code: ErrorCode,
        *,
        details: ErrorDetails | None = None,
        retry_after_ms: int | None = None,
        quota_scope: QuotaScope | None = None,
    ):
        self.code = code
        self.status, self.retryable, self.message = DEFAULTS[code]
        self.details = details or ErrorDetails()
        self.retry_after_ms = retry_after_ms
        if code == ErrorCode.E_LLM_RATE_LIMITED:
            quota_scope = QuotaScope.window
        elif code == ErrorCode.E_LLM_QUOTA_EXHAUSTED:
            quota_scope = quota_scope or QuotaScope.unknown
        self.quota_scope = quota_scope
        super().__init__(code.value)


def invalid(field: str | None = None, *, line: int | None = None):
    return AppError(
        ErrorCode.E_VALIDATION_SCHEMA_ERROR,
        details=ErrorDetails(field=field or MISSING, line=line if line is not None else MISSING),
    )
