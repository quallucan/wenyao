from typing import Annotated, Literal

from pydantic import MISSING, Field, field_validator, model_validator

from app.core.errors import ErrorCode
from app.core.types import DTO, N, Name, Time, U

from .common import (
    BlockState,
    Concurrency,
    Count,
    Error,
    Format,
    GlossaryIds,
    Mode,
    PageIn,
    PdfParserMode,
    Percent,
    Route,
    Style,
    Warning,
)

JobState = Literal[
    "ready", "running", "waiting", "pausing", "paused", "cancelled", "failed", "completed"
]


class DocumentQuery(PageIn):
    status: JobState | MISSING = MISSING

    @field_validator("offset", "limit", mode="before")
    @classmethod
    def decimal(cls, value):
        return (
            int(value)
            if isinstance(value, str) and value.isascii() and value.isdecimal()
            else value
        )


class StreamQuery(DTO):
    run_id: U | MISSING = MISSING


class Section(DTO):
    title: str
    level: int = Field(ge=1, le=6)
    first_chunk: N
    children: list["Section"]


class Stats(DTO):
    math_inline: N
    math_block: N
    code: N
    other: N


class Summary(DTO):
    doc_id: U
    file_name: str = Field(min_length=1, max_length=255)
    file_format: Format
    status: JobState
    total_chunks: Count
    completed_chunks: N
    progress_percent: Percent
    target_language: Name
    detected_language_label: str | None
    run_id: U | None
    created_at: Time
    updated_at: Time


PageNumber = Annotated[int, Field(ge=1, le=2000)]


class FigureCaptionView(DTO):
    label: str
    page: PageNumber
    chunk_index: N
    source_markdown: str
    translated_markdown: str | None
    status: BlockState


class DocumentPageView(DTO):
    page: PageNumber
    translated_markdown: str
    figures: list[FigureCaptionView]
    cross_page_from_prev: bool = False
    cross_page_to_next: bool = False


class Overview(Summary):
    page_count: PageNumber | None = None
    has_source_pdf: bool = False
    sections: list[Section]
    protection: Stats
    warnings: list[Warning]


class Chunk(DTO):
    chunk_id: U
    chunk_index: N
    section_path: list[str]
    source_markdown: str
    translated_markdown: str | None
    status: BlockState
    retry_count: N
    error_code: Annotated[ErrorCode, Field(strict=False)] | None


class Detail(Overview):
    pages: list[DocumentPageView] = Field(default_factory=list)
    chunks: list[Chunk]
    snapshot: str
    last_event_id: str | None
    error: Error | None


class LocalFile(DTO):
    local_path: str = Field(min_length=1, max_length=32767)
    pdf_parser: PdfParserMode | None = None
    parser_route: Route | None = None


class UploadOptions(DTO):
    pdf_parser: PdfParserMode | MISSING = MISSING
    parser_provider_id: U | MISSING = MISSING
    parser_model_id: Name | MISSING = MISSING

    @model_validator(mode="after")
    def complete_route(self):
        if (self.parser_provider_id is MISSING) != (self.parser_model_id is MISSING):
            raise ValueError("incomplete parser route")
        return self

    @property
    def parser_route(self):
        if self.parser_provider_id is not MISSING:
            return Route(provider_id=self.parser_provider_id, model_id=self.parser_model_id)
        return None


class Start(DTO):
    thinking_enabled: bool = False
    full_context: bool = True
    target_language: Name = "auto"
    source_language: Name = "auto"
    translation_mode: Mode | None = None
    model_override: Route | None = None
    glossary_ids: GlossaryIds = Field(default_factory=list)
    concurrency: Concurrency | None = None

    @model_validator(mode="after")
    def distinct(self):
        if len(set(self.glossary_ids)) != len(self.glossary_ids):
            raise ValueError("duplicate glossary")
        return self


class Resume(DTO):
    thinking_enabled: bool = False
    model_override: Route | None = None
    concurrency: Concurrency | None = None


class Retry(DTO):
    thinking_enabled: bool = False
    model_override: Route | None = None
    extra_prompt: Annotated[str, Field(min_length=1, max_length=2000)] | None = None


class Control(DTO):
    doc_id: U
    run_id: U
    status: JobState


class Export(DTO):
    format: Literal["markdown", "pdf"]
    include_language_tag: bool | None = None
    include_frontmatter: bool = False
    style: Style | None = None

    @model_validator(mode="after")
    def check(self):
        if (
            self.format == "markdown"
            and self.style
            or self.format == "pdf"
            and self.include_frontmatter
        ):
            raise ValueError("invalid export options")
        return self
