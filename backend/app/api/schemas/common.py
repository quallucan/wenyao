from typing import Annotated, Literal

from pydantic import MISSING, Field, model_validator

from app.core.errors import AppError, ErrorCode, ErrorDetails, QuotaScope, WarningCode
from app.core.types import DTO, N, Name, NonEmpty, U

Mode = Literal["academic_research", "general", "custom"]
Strictness = Literal["strict", "balanced"]
Task = Literal["word", "text", "document"]
Format = Literal["pdf", "docx", "markdown", "txt", "latex"]
PdfParserMode = Literal["local_text", "vlm", "ocr"]
BlockState = Literal[
    "pending", "running", "waiting", "completed", "preserved", "failed", "cancelled"
]
Concurrency = Annotated[int, Field(ge=1, le=5)]
Percent = Annotated[float, Field(ge=0, le=100)]
Count = Annotated[int, Field(ge=1, le=10000)]
GlossaryIds = Annotated[list[U], Field(max_length=16)]


class PageIn(DTO):
    offset: N = 0
    limit: int = Field(20, ge=1, le=100)


class Page[T](DTO):
    items: list[T]
    total: N
    offset: N
    limit: int = Field(ge=1, le=100)


class Health(DTO):
    status: Literal["ready", "degraded"]
    api_version: Literal["v1"]
    app_version: Name
    db: Literal["ok", "locked"]
    typst_available: bool


class Info(DTO):
    mode: Literal["sidecar", "remote"]
    platform: Literal["windows", "linux", "macos"]
    arch: Literal["x64"]
    detectors: list[Name]
    export_engines: list[Name]
    formats: list[Format]
    pdf_parsers: list[PdfParserMode] = Field(default_factory=lambda: ["local_text", "vlm", "ocr"])
    max_upload_bytes: N


class Language(DTO):
    code: Name
    name_zh: Name
    name_en: Name
    keywords: list[Name]
    pinned: bool


class Catalog(DTO):
    version: Name
    items: list[Language]


class Route(DTO):
    provider_id: U
    model_id: Name


class Accepted(DTO):
    accepted: Literal[True]


class Style(DTO):
    paper: Literal["a4", "letter"] = "a4"
    font_pt: float = Field(11, ge=8, le=16)
    margin_mm: float = Field(22, ge=10, le=40)


class Common(DTO):
    source_language: Name = "auto"
    target_language: Name = "auto"
    translation_mode: Mode | None = None
    glossary_ids: GlossaryIds = Field(default_factory=list)
    provider_id: U | None = None
    model_id: Name | None = None
    stream: bool = True
    thinking_enabled: bool = False

    @model_validator(mode="after")
    def check(self):
        if bool(self.provider_id) != bool(self.model_id) or len(set(self.glossary_ids)) != len(
            self.glossary_ids
        ):
            raise ValueError("invalid references")
        if hasattr(self, "query") and not self.query.strip():
            raise AppError(ErrorCode.E_VALIDATION_EMPTY_INPUT)
        return self


class Word(Common):
    query: str = Field(min_length=1, max_length=256, pattern=r"^[^\r\n\x0b\x0c\x85\u2028\u2029]+$")


class Text(Common):
    query: str = Field(min_length=1, max_length=100000)


class Usage(DTO):
    prompt_tokens: N | None
    completion_tokens: N | None


class Warning(DTO):
    code: WarningCode = Field(strict=False)
    message: NonEmpty
    retry_after_ms: N | None | MISSING = MISSING
    chunk_index: N | MISSING = MISSING

    @model_validator(mode="after")
    def check_wait(self):
        if self.code == WarningCode.RATE_LIMIT_WAIT and self.retry_after_ms in (None, MISSING):
            raise ValueError("retry_after_ms required")
        return self


class Error(DTO):
    code: ErrorCode = Field(strict=False)
    message: NonEmpty
    retryable: bool
    retry_after_ms: N | None
    quota_scope: Annotated[QuotaScope, Field(strict=False)] | None
    request_id: U
    details: ErrorDetails

    @classmethod
    def from_exception(cls, exc: AppError, request_id: str):
        return cls(
            request_id=request_id,
            code=exc.code,
            message=exc.message,
            retryable=exc.retryable,
            retry_after_ms=exc.retry_after_ms,
            quota_scope=exc.quota_scope,
            details=exc.details,
        )


class Meta(DTO):
    request_id: U
    task_type: Task
    provider_id: U
    model_id: NonEmpty
    resolved_target_language: NonEmpty
    source_language_hint: NonEmpty | None
    translation_mode: Mode


class Delta(DTO):
    text: NonEmpty
    chunk_index: N | MISSING = MISSING
    seq: N


class ChunkStatus(DTO):
    doc_id: U
    chunk_id: U
    chunk_index: N
    status: BlockState
    progress_percent: Percent
    completed_chunks: N
    total_chunks: Count


class Done(DTO):
    request_id: U
    final_text: str
    detected_language_label: NonEmpty | None
    usage: Usage
    latency_ms: N
    history_id: U | None
    warnings: list[Warning]
