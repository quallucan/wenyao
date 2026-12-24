"""Protocol-neutral call boundary. Never propagate raw provider diagnostics."""

import asyncio
import json
from collections.abc import AsyncIterator
from contextlib import aclosing, asynccontextmanager
from dataclasses import dataclass
from typing import Literal
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

from pydantic import Field, ValidationError

from app.api.schemas.common import Route, Task, Usage
from app.api.schemas.preferences import Diagnostic, Profile
from app.core.clock import SystemClock
from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.core.types import DTO, N, Name, U
from app.llm.limits import upstream_error

MAX_FRAME = 2 * 1024 * 1024
EMPTY_USAGE = Usage(prompt_tokens=None, completion_tokens=None)
DiagnosticResult = Diagnostic


class Message(DTO):
    role: Literal["user", "assistant"]
    content: str
    images: list[dict[str, str]] = Field(default_factory=list, repr=False)


class ChatRequest(DTO):
    route: Route
    profile: Profile
    system: str
    messages: list[Message]
    request_id: U
    task_type: Task
    chunk_id: U | None = None
    deadline_ms: N | None = None
    stream: bool = True
    thinking_enabled: bool = False


@dataclass(frozen=True, slots=True)
class ChatChunk:
    seq: int
    text: str
    usage: Usage | None = None
    finish: Literal["stop", "length", "filter", "error"] | None = None


@dataclass(frozen=True, slots=True)
class ChatResult:
    text: str
    usage: Usage
    finish: Literal["stop"] = "stop"


class ModelDiscoveryResult(DTO):
    models: list[Name]
    supported: bool = True
    limits: dict[str, tuple[int | None, int | None]] = Field(default_factory=dict)


CONTEXT_KEYS = (
    "context_window",
    "context_length",
    "max_context_length",
    "inputTokenLimit",
    "input_token_limit",
    "max_input_tokens",
    "max_model_len",
    "n_ctx",
    "top_provider.context_length",
    "limits.context",
    "meta.n_ctx_train",
)
OUTPUT_KEYS = (
    "max_output_tokens",
    "max_completion_tokens",
    "outputTokenLimit",
    "output_token_limit",
    "max_tokens",
    "top_provider.max_completion_tokens",
    "limits.output",
)


def model_limits(item):
    def first(keys, low, high):
        for key in keys:
            value = item
            for part in key.split("."):
                value = value.get(part) if isinstance(value, dict) else None
            if type(value) is int and low <= value <= high:
                return value
        return None

    window = first(CONTEXT_KEYS, 1024, 10_000_000)
    output = first(OUTPUT_KEYS, 1, 1_000_000)
    if window and output and output >= window:
        output = None
    return window, output


def protocol():
    return AppError(E.E_LLM_PROTOCOL_ERROR)


def decode(data):
    try:
        root = json.loads(data, parse_constant=reject_constant)
        if not isinstance(root, dict):
            raise protocol()
        return root
    except (ValueError, RecursionError):
        raise protocol() from None


def reject_constant(value):
    raise protocol()


async def events(chunks) -> AsyncIterator[tuple[str, str]]:
    """Buffer only incomplete lines, decoding complete UTF-8 sequences strictly."""
    buffer = bytearray()
    lines = []
    name = ""
    size = 0
    first = True
    async for chunk in chunks:
        start = 0
        while start < len(chunk):
            end = chunk.find(b"\n", start)
            next_pos = len(chunk) if end < 0 else end + 1
            size += next_pos - start
            if size > MAX_FRAME:
                raise protocol()
            buffer.extend(chunk[start:next_pos])
            start = next_pos
            if end < 0:
                break
            try:
                line = buffer[:-1].decode("utf-8-sig" if first else "utf-8").removesuffix("\r")
            except UnicodeError:
                raise protocol() from None
            first = False
            buffer.clear()
            if not line:
                if name == "error" or (lines and name not in ("ping", "heartbeat")):
                    yield name, "\n".join(lines)
                name = ""
                lines = []
                size = 0
            else:
                field, _, value = line.partition(":")
                if field == "data":
                    lines.append(value.removeprefix(" "))
                elif field == "event":
                    name = value.removeprefix(" ")
    if buffer or lines or name == "error":
        raise protocol()


async def read_body(response, limit=MAX_FRAME):
    raw = bytearray()
    async for chunk in response.aiter_bytes():
        if len(raw) + len(chunk) > limit:
            raise protocol()
        raw.extend(chunk)
    try:
        text = raw.decode("utf-8")
        if response.status_code in (400, 422) and not text.lstrip().startswith("{"):
            # A few compatible servers use a plain-text capability rejection.
            return {"error": {"message": text}}
        return decode(text)
    except UnicodeError:
        raise protocol() from None


def combine(usage, prompt=None, completion=None):
    return Usage(
        prompt_tokens=usage.prompt_tokens if prompt is None else prompt,
        completion_tokens=usage.completion_tokens if completion is None else completion,
    )


def text_value(value):
    if not isinstance(value, str):
        raise protocol()
    value.encode("utf-8")
    return value


def finish(reason, stops, lengths, filters):
    if reason is None:
        return False
    if reason in lengths:
        raise AppError(E.E_LLM_CONTEXT_OVERFLOW)
    if reason in filters:
        raise AppError(E.E_LLM_CONTENT_FILTERED)
    if reason not in stops:
        raise protocol()
    return True


class StreamState:
    def __init__(self):
        self.usage = EMPTY_USAGE
        self.stopped = False
        self.terminal = False
        self.blocks = {}


class BaseLLMAdapter:
    model_key = "data"
    id_key = "id"
    cursor_key = "after"
    path = ""

    def __init__(self, provider, credentials, lease, clock=None):
        self.provider = provider
        self.credentials = credentials
        self.lease = lease
        self.clock = clock or SystemClock()
        if not provider.is_local and not credentials.api_key:
            raise AppError(E.E_AUTH_API_KEY_MISSING)

    def headers(self):
        return self.credentials.headers.copy()

    def payload(self, request, stream):
        raise NotImplementedError

    def endpoint(self, request, stream):
        return self.path

    def consume(self, state, event, data):
        raise NotImplementedError

    def complete(self, state, body):
        raise NotImplementedError

    def adapt_rejection(self, model_id, payload, diagnostic, retried):
        """Return the rejected option after caching a safe fallback, or None."""
        return

    def failure(self, status, data, headers):
        return upstream_error(status, data, headers, self.provider.provider_id, self.clock)

    @asynccontextmanager
    async def _post(self, request, stream):
        url = self.provider.base_url + self.endpoint(request, stream)
        seconds = request.profile.timeout_seconds
        retried = set()
        while True:
            payload = self.payload(request, stream)
            async with self.lease.request(
                "POST", url, seconds, headers=self.headers(), json=payload
            ) as response:
                if response.is_success:
                    yield response
                    return
                try:
                    data = await read_body(response)
                except AppError:
                    data = {}
                failure = self.failure(response.status_code, data, response.headers)
                # Capability negotiation only before a successful response, once per
                # option. Never replay a stream, quota failure or unrelated rejection.
                if (
                    response.status_code not in (400, 422)
                    or failure.code != E.E_LLM_REQUEST_REJECTED
                ):
                    raise failure
                error = data.get("error", data)
                if isinstance(error, dict):
                    # Ignore echoed payload fields; only inspect validation diagnostics.
                    error = " ".join(
                        json.dumps(value) if isinstance(value, list) else str(value)
                        for key in ("param", "message", "code", "detail", "details")
                        if (value := error.get(key)) is not None
                    )
                diagnostic = str(error).lower()
                option = self.adapt_rejection(
                    request.profile.model_id, payload, diagnostic, retried
                )
                if not option or option in retried:
                    raise failure
                retried.add(option)

    def deadline(self, request):
        total = 3 * request.profile.timeout_seconds
        if request.deadline_ms is not None:
            total = min(total, request.deadline_ms / 1000 - self.clock.monotonic())
        return total

    async def stream_chat(self, request: ChatRequest) -> AsyncIterator[ChatChunk]:
        state = StreamState()
        seq = 0
        visible = False
        try:
            async with (
                asyncio.timeout(self.deadline(request)),
                self._post(request, True) as response,
            ):
                async for event, data in events(response.aiter_bytes()):
                    if data == "[DONE]" and event != "error":
                        if self.provider.adapter_type not in (
                            "openai_compatible",
                            "llama_cpp_local",
                        ):
                            raise protocol()
                        state.terminal = True
                        break
                    frame = decode(data)
                    if (
                        event == "error"
                        or frame.get("error") is not None
                        or frame.get("type") == "error"
                    ):
                        raise self.failure(200, frame, response.headers)
                    text = self.consume(state, event, frame)
                    if text:
                        visible = visible or bool(text.strip())
                        seq += 1
                        yield ChatChunk(seq, text_value(text))
                    if state.terminal:
                        break
            if not visible or not (state.terminal or state.stopped):
                raise protocol()
            yield ChatChunk(seq + 1, "", state.usage, "stop")
        except TimeoutError:
            raise AppError(E.E_NETWORK_TIMEOUT) from None
        except (ValidationError, ValueError, TypeError, KeyError, IndexError, AttributeError):
            raise protocol() from None

    async def complete_chat(self, request: ChatRequest) -> ChatResult:
        state = StreamState()
        try:
            async with (
                asyncio.timeout(self.deadline(request)),
                self._post(request, False) as response,
            ):
                data = await read_body(response)
                if data.get("error") is not None:
                    raise self.failure(200, data, response.headers)
                text = text_value(self.complete(state, data))
                if not text.strip():
                    raise protocol()
                return ChatResult(text, state.usage)
        except TimeoutError:
            raise AppError(E.E_NETWORK_TIMEOUT) from None
        except (ValidationError, ValueError, TypeError, KeyError, IndexError, AttributeError):
            raise protocol() from None

    def next_cursor(self, data, models):
        cursor = data.get("nextPageToken") or data.get("next_cursor") or data.get("next")
        if not cursor and data.get("has_more"):
            cursor = data.get("last_id") or (models and models[-1])
        if not cursor:
            return None
        if not isinstance(cursor, str) or len(cursor) > 4096:
            raise protocol()
        if "/" in cursor or ":" in cursor:
            link = urlsplit(cursor)
            base = urlsplit(self.provider.base_url + "/models")
            if link.scheme or link.netloc or cursor.startswith("/"):
                if (link.scheme, link.netloc, link.path) != (base.scheme, base.netloc, base.path):
                    raise AppError(E.E_AUTH_FORBIDDEN)
                cursor = parse_qs(link.query)[self.cursor_key][0]
        return cursor

    async def list_models(self) -> ModelDiscoveryResult:
        names = set()
        limits = {}
        params = {}
        seen = set()
        try:
            for _ in range(20):
                async with self.lease.request(
                    "GET",
                    self.provider.base_url + "/models",
                    90,
                    headers=self.headers(),
                    params=params,
                ) as response:
                    if response.status_code in (404, 405, 501):
                        return ModelDiscoveryResult(models=[], supported=False)
                    try:
                        data = await read_body(response)
                    except AppError:
                        if response.is_success:
                            raise
                        data = {}
                    if not response.is_success or data.get("error") is not None:
                        raise self.failure(response.status_code, data, response.headers)
                    if not isinstance(data[self.model_key], list):
                        raise protocol()
                    page = []
                    for item in data[self.model_key]:
                        name = text_value(item[self.id_key])
                        page.append(name)  # Pagination uses the original provider ID.
                        if self.id_key == "name":
                            name = name.removeprefix("models/")
                        names.add(name)
                        pair = model_limits(item)
                        if pair != (None, None):
                            limits[name] = pair
                    cursor = self.next_cursor(data, page)
                    if cursor is None:
                        break
                    if cursor in seen:
                        raise protocol()
                    seen.add(cursor)
                    params = {self.cursor_key: cursor}
            return ModelDiscoveryResult(models=sorted(names), limits=limits)
        except (ValueError, TypeError, KeyError, IndexError, AttributeError):
            raise protocol() from None

    async def health_check(self, model_id) -> DiagnosticResult:
        profile = next((p for p in self.provider.models if p.model_id == model_id), None)
        if profile is None:
            raise AppError(E.E_VALIDATION_SCHEMA_ERROR)
        stream = profile.stream_enabled and profile.supports_stream
        req = ChatRequest(
            route=Route(provider_id=self.provider.provider_id, model_id=model_id),
            # Reasoning models may spend output tokens before the first visible "OK".
            profile=profile.model_copy(update={"max_tokens": min(512, profile.max_tokens)}),
            system="Reply with OK.",
            messages=[Message(role="user", content="OK")],
            task_type="text",
            request_id=str(uuid4()),
            stream=stream,
            thinking_enabled=False,
        )
        start = self.clock.monotonic()
        ttft = None
        if stream:
            async with aclosing(self.stream_chat(req)) as chunks:
                async for chunk in chunks:
                    if chunk.text and ttft is None:
                        ttft = int((self.clock.monotonic() - start) * 1000)
        else:
            await self.complete_chat(req)
        return DiagnosticResult(
            ok=True,
            model_id=model_id,
            stream=stream,
            ttft_ms=ttft,
            latency_ms=int((self.clock.monotonic() - start) * 1000),
        )
