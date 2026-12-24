import re
import unicodedata
from typing import Annotated, Literal

from pydantic import MISSING, Field, SecretStr, create_model, field_validator, model_validator

from app.core.errors import invalid
from app.core.types import DTO, N, Name, Time, U
from app.platform.network import normalize

from .common import Concurrency, Mode, PageIn, PdfParserMode, Route, Strictness, Style, Warning

Adapter = Literal[
    "openai_compatible", "anthropic", "gemini", "mistral_ocr", "mineru_ocr", "llama_cpp_local"
]
LocalDeviceMode = Literal["auto", "gpu", "cpu"]
Url = Annotated[str, Field(min_length=1, max_length=2048)]
Protected = {
    "host",
    "authorization",
    "cookie",
    "proxy-authorization",
    "content-length",
    "transfer-encoding",
    "x-api-key",
    "x-goog-api-key",
    "connection",
    "upgrade",
    "te",
    "trailer",
    "expect",
}
HeaderName = Annotated[
    str, Field(min_length=1, max_length=128, pattern=r"^[!#$%&'*+.^_`|~0-9a-zA-Z-]+$")
]
Secret = Annotated[SecretStr, Field(min_length=1, max_length=4096)]


class Proxy(DTO):
    mode: Literal["direct", "system", "manual"] = "direct"
    url: Url | None = None

    @model_validator(mode="after")
    def validate_proxy(self):
        if (self.mode == "manual") != (self.url is not None):
            raise ValueError("proxy URL mismatch")
        if self.url:
            object.__setattr__(self, "url", normalize(self.url, proxy=True))
        return self


class Profile(DTO):
    model_id: Name
    context_window: int = Field(ge=1024, le=10000000)
    temperature: float = Field(0.15, ge=0, le=2)
    top_p: float = Field(1, gt=0, le=1)
    max_tokens: int = Field(4096, ge=1, le=1000000)
    timeout_seconds: int = Field(90, ge=5, le=600)
    supports_stream: bool = True
    stream_enabled: bool = True
    include_usage: bool = False

    @model_validator(mode="after")
    def check_tokens(self):
        if self.max_tokens >= self.context_window:
            raise ValueError("insufficient context")
        return self


class LocalEngineConfig(DTO):
    model_path: Annotated[str, Field(min_length=1, max_length=2048)]
    mmproj_path: Annotated[str, Field(min_length=1, max_length=2048)] | None = None
    device_mode: LocalDeviceMode = "auto"
    device_id: Name | None = None
    n_gpu_layers: int = Field(-1, ge=-1, le=999)
    ctx_size: int = Field(8192, ge=1024, le=131072)
    threads: int | None = Field(default=None, ge=1, le=256)
    idle_unload_minutes: int = Field(15, ge=0, le=1440)


class ProviderBase(DTO):
    name: Name
    adapter_type: Adapter
    base_url: Url
    is_local: bool = False
    enabled: bool = True
    proxy: Proxy | None = None
    models: list[Profile] = Field(default_factory=list, max_length=256)

    @model_validator(mode="after")
    def check(self):
        if self.adapter_type == "llama_cpp_local" and not self.is_local:
            raise ValueError("local engine requires a local provider")
        if len({p.model_id for p in self.models}) != len(self.models):
            raise ValueError("duplicate model")
        if self.is_local and self.proxy and self.proxy.mode != "direct":
            raise ValueError("local proxy")
        object.__setattr__(self, "base_url", normalize(self.base_url, local=self.is_local))
        return self


class ProviderWrite(ProviderBase):
    local_engine: LocalEngineConfig | None | MISSING = MISSING
    api_key: Secret | None | MISSING = MISSING
    headers: Annotated[dict[HeaderName, Secret], Field(max_length=16)] | MISSING = MISSING

    @model_validator(mode="after")
    def check_engine(self):
        if (self.adapter_type == "llama_cpp_local") != isinstance(
            self.local_engine, LocalEngineConfig
        ):
            raise ValueError("local_engine does not match adapter_type")
        return self

    @model_validator(mode="after")
    def check_secrets(self):
        headers = {} if self.headers is MISSING else self.headers
        names = {name.lower() for name in headers}
        if names & Protected or len(names) != len(headers):
            raise ValueError("invalid header")
        for secret in [*headers.values(), self.api_key]:
            if isinstance(secret, SecretStr) and re.search(
                r"[\r\n\x00]", secret.get_secret_value()
            ):
                raise ValueError("invalid secret")
        return self


class BundleProvider(ProviderBase):
    provider_id: U


class Provider(BundleProvider):
    local_engine: LocalEngineConfig | None | MISSING = MISSING
    has_api_key: bool
    key_last4: Annotated[str, Field(min_length=4, max_length=4)] | None
    header_names: list[Name]
    created_at: Time


class Test(DTO):
    model_id: Name


class Diagnostic(DTO):
    ok: Literal[True]
    model_id: Name
    latency_ms: N
    ttft_ms: N | None
    stream: bool


class ModelItem(DTO):
    model_id: Name
    origin: Literal["remote", "configured", "both"]
    context_window: int | None = Field(default=None, ge=1024, le=10000000)
    max_tokens: int | None = Field(default=None, ge=1, le=1000000)


class Models(DTO):
    items: list[ModelItem]
    warnings: list[Warning]


class Routes(DTO):
    default: Route | None = None
    word: Route | None = None
    text: Route | None = None
    document: Route | None = None
    vlm: Route | None = None
    ocr: Route | None = None
    quota_fallback: Route | None = None


class UI(DTO):
    theme: Literal["system", "light", "dark"] = "system"
    ui_font: Name = "system"
    reading_font: Name = "Noto Serif CJK SC"
    scale_percent: int = Field(100, ge=85, le=150)
    density: Literal["comfortable", "compact"] = "comfortable"
    dual_pane: bool = False


class Settings(DTO):
    routes: Routes = Routes()
    pdf_parser: PdfParserMode = "local_text"
    translation_mode: Mode = "academic_research"
    custom_prompt: str = Field("", max_length=8000)
    strictness: Strictness = "strict"
    doc_concurrency: Concurrency = 2
    chunk_tokens: int = Field(2000, ge=256, le=8192)
    detector_provider: Name = "llm_auto"
    confidence_threshold: float = Field(0.85, ge=0, le=1)
    detector_timeout_ms: int = Field(150, ge=10, le=500)
    proxy: Proxy = Proxy()
    auto_wait: bool = True
    max_retries: int = Field(3, ge=0, le=8)
    ui: UI = UI()
    pdf: Style = Style()
    include_language_tag: bool = True
    history_days: int = Field(90, ge=0, le=3650)
    purge_upload: bool = True


class NonEmptyPatch(DTO):
    @model_validator(mode="after")
    def nonempty(self):
        if not self.model_fields_set:
            raise ValueError("empty patch")
        return self


def partial(model, overrides=None):
    """Preserve constraints and nullability, deferring cross-field checks until merged."""
    fields = {}
    for name, info in model.model_fields.items():
        annotation = (overrides or {}).get(info.annotation, info.rebuild_annotation())
        fields[name] = (annotation | MISSING, MISSING)
    return create_model(
        model.__name__ + "Patch", __base__=NonEmptyPatch if model is Settings else DTO, **fields
    )


RoutePatch = partial(Route)
RoutesPatch = partial(Routes, {Route | None: RoutePatch | None})
SettingsPatch = partial(
    Settings, {Routes: RoutesPatch, UI: partial(UI), Style: partial(Style), Proxy: partial(Proxy)}
)


class Bundle(DTO):
    schema_version: Literal[1]
    settings: Settings
    providers: list[BundleProvider]

    @field_validator("schema_version", mode="before")
    @classmethod
    def version(cls, value):
        if type(value) is not int:
            raise ValueError("invalid version")
        return value

    @model_validator(mode="after")
    def unique(self):
        if len({p.provider_id for p in self.providers}) != len(self.providers):
            raise ValueError("duplicate provider")
        return self


class Term(DTO):
    source: str = Field(min_length=1, max_length=256)
    target: str = Field(min_length=1, max_length=512)
    note: str = Field("", max_length=1024)

    @field_validator("source", "target", "note", mode="before")
    @classmethod
    def trim(cls, v):
        return unicodedata.normalize("NFC", v).strip() if isinstance(v, str) else v


class GlossaryWrite(DTO):
    name: Name
    terms: list[Term] = Field(max_length=10000)

    @model_validator(mode="after")
    def distinct(self):
        seen = set()
        for line, t in enumerate(self.terms, 1):
            if t.source in seen:
                raise invalid("terms", line=line)
            seen.add(t.source)
        return self


class Glossary(GlossaryWrite):
    glossary_id: U
    created_at: Time


class History(DTO):
    history_id: U
    task_type: Literal["word", "text"]
    source_text: str
    target_language: Name
    detected_language: str | None
    result_text: str
    provider_id: U | None
    model_name: Name
    tokens_used: N | None
    is_pinned: bool
    created_at: Time


class Filter(DTO):
    task_type: Literal["word", "text"] | MISSING = MISSING
    q: Annotated[str, Field(min_length=1, max_length=128)] | MISSING = MISSING
    created_from: Time | MISSING = MISSING
    created_before: Time | MISSING = MISSING
    is_pinned: bool | MISSING = MISSING

    @field_validator("is_pinned", "confirm_all", mode="before", check_fields=False)
    @classmethod
    def boolean(cls, value):
        return {"true": True, "false": False}.get(value, value) if isinstance(value, str) else value


class HistoryQuery(Filter, PageIn):
    @field_validator("offset", "limit", mode="before")
    @classmethod
    def decimal(cls, value):
        return int(value) if isinstance(value, str) and re.fullmatch("[0-9]+", value) else value


class DeleteQuery(Filter):
    confirm_all: bool = False


class Pin(DTO):
    is_pinned: bool


class Deleted(DTO):
    deleted: N
