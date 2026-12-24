import json
import ssl
from contextlib import asynccontextmanager
from uuid import uuid4

import httpcore
import httpx
import pytest
from conftest import FakeClock, offline_resolve

from app.api.schemas.common import Route, Usage
from app.api.schemas.preferences import BundleProvider, Profile, Proxy, Settings
from app.core.config import Config
from app.core.errors import AppError, QuotaScope
from app.core.errors import ErrorCode as E
from app.llm.adapters import ADAPTERS
from app.llm.adapters.base import MAX_FRAME, ChatRequest, Message, events
from app.llm.limits import Limits, retry_after, upstream_error
from app.llm.transport import HttpPool, TunnelStream
from app.platform.secrets import Credentials


class Bytes(httpx.AsyncByteStream):
    def __init__(self, body):
        self.body = body
        self.closed = False

    async def __aiter__(self):
        for b in self.body:
            yield bytes([b])

    async def aclose(self):
        self.closed = True


def sse(*frames):
    data = b": comment\r\n\r\nevent: ping\ndata: ignored\n\n"
    for frame in frames:
        if isinstance(frame, bytes):
            data += frame
        else:
            data += b"data: " + json.dumps(frame, ensure_ascii=False).encode() + b"\r\n\r\n"
    return httpx.Response(200, stream=Bytes(data))


def provider(kind="openai_compatible", base="https://llm.example/v1", *, max_tokens=4096):
    return BundleProvider(
        name="p",
        adapter_type=kind,
        base_url=base,
        provider_id=str(uuid4()),
        models=[
            Profile(model_id="demo", context_window=8192, include_usage=True, max_tokens=max_tokens)
        ],
    )


@asynccontextmanager
async def adapter(
    handler, kind="openai_compatible", proxy=None, base="https://llm.example/v1", *, max_tokens=4096
):
    p = provider(kind, base, max_tokens=max_tokens)
    pool = HttpPool(
        Config(), offline_resolve, transport_factory=lambda _: httpx.MockTransport(handler)
    )
    try:
        async with pool.lease(p, 1, proxy or Proxy()) as lease:
            obj = ADAPTERS[kind](p, Credentials("demo-test"), lease)
            req = ChatRequest(
                route=Route(provider_id=p.provider_id, model_id="demo"),
                profile=p.models[0],
                system="system",
                messages=[Message(role="user", content="input")],
                request_id=str(uuid4()),
                task_type="text",
            )
            yield obj, req
    finally:
        await pool.aclose()


def choice(text, reason=None):
    return {
        "choices": [
            {
                "index": 0,
                "delta": {"content": text, "reasoning_content": "hidden", "tool_calls": []},
                "finish_reason": reason,
            },
            {"index": 1, "delta": {"content": "ignored"}},
        ]
    }


@pytest.mark.parametrize("profile_limit,expected", [(4096, 512), (128, 128)])
async def test_health_check_allows_reasoning_before_ok(profile_limit, expected):
    def handle(request):
        body = json.loads(request.content)
        assert body["stream"] is True and body["max_tokens"] == expected
        assert body["thinking"] == {"type": "disabled"}
        reasoning = {"choices": [{"index": 0, "delta": {"reasoning_content": "hidden "}}]}
        return sse(*([reasoning] * 24), choice("OK", "stop"), b"data: [DONE]\n\n")

    async with adapter(handle, max_tokens=profile_limit) as (obj, request):
        result = await obj.health_check(request.profile.model_id)
        assert result.ok and result.stream and result.ttft_ms is not None
        assert obj.provider.models[0].max_tokens == profile_limit


@pytest.mark.parametrize("enabled", [False, True])
@pytest.mark.parametrize(
    "host,model,effort",
    [
        ("api.openai.com", "demo", True),
        ("api.deepseek.com", "deepseek-flash", False),
        ("other.example", "o3-mini", True),
        ("other.example", "gpt-5.1", True),
        ("other.example", "gpt-6", True),
        ("api.openai.com.example", "demo", False),
    ],
)
async def test_openai_thinking(enabled, host, model, effort):
    async with adapter(None, base=f"https://{host}/v1") as (obj, req):
        profile = req.profile.model_copy(update={"model_id": model})
        req = req.model_copy(update={"profile": profile, "thinking_enabled": enabled})
        body = obj.payload(req, True)
        if effort:
            assert body["reasoning_effort"] == ("medium" if enabled else "none")
            assert "thinking" not in body
        else:
            assert body["thinking"] == {"type": "enabled" if enabled else "disabled"}
            assert "reasoning_effort" not in body


@pytest.mark.parametrize("limit,budget", [(128, 1024), (4096, 2048), (16384, 4096)])
async def test_anthropic_thinking(limit, budget):
    async with adapter(None, "anthropic") as (obj, req):
        normal = obj.payload(req, False)
        assert "thinking" not in normal and {"temperature", "top_p"} <= normal.keys()
        profile = req.profile.model_copy(update={"max_tokens": limit, "context_window": 128000})
        req = req.model_copy(update={"profile": profile, "thinking_enabled": True})
        thinking = obj.payload(req, False)
        assert thinking["thinking"] == {"type": "enabled", "budget_tokens": budget}
        assert thinking["max_tokens"] == max(limit, budget + 1)
        assert not {"temperature", "top_p"} & thinking.keys()


@pytest.mark.parametrize(
    "kind,host,field",
    [
        ("openai_compatible", "llm.example", "thinking"),
        ("openai_compatible", "api.openai.com", "reasoning_effort"),
        ("gemini", "llm.example", "thinkingConfig"),
    ],
)
async def test_thinking_rejected_once_per_model(kind, host, field):
    calls = []

    def handle(request):
        body = json.loads(request.content)
        config = body.get("generationConfig", body)
        calls.append(config)
        if len(calls) == 1:
            assert field in config
            if kind == "gemini":
                assert config[field] == {"thinkingBudget": 0}
            return httpx.Response(400, json={"error": {"message": f"Unknown field {field}"}})
        assert field not in config
        if kind == "gemini":
            return sse(
                {"candidates": [{"content": {"parts": [{"text": "OK"}]}, "finishReason": "STOP"}]}
            )
        return sse(choice("OK", "stop"))

    async with adapter(handle, kind, base=f"https://{host}/v1") as (obj, req):
        enabled = req.model_copy(update={"thinking_enabled": True})
        if kind == "gemini":
            assert field not in obj.payload(enabled, False)["generationConfig"]
        for request in (req, enabled):
            assert [c.text async for c in obj.stream_chat(request)] == ["OK", ""]
        assert obj.lease.no_thinking == {"demo"}
    assert len(calls) == 3


@pytest.mark.parametrize(
    "message,cap",
    [
        ("Invalid max_tokens value, the valid range of max_tokens is [1, 8192]", 8192),
        ("max_tokens must be less than or equal to 3072", 3072),
        ("max_tokens too large", 6000),
    ],
)
async def test_output_limit_and_thinking_negotiated_independently(message, cap):
    calls = []

    def handle(request):
        body = json.loads(request.content)
        calls.append(body["max_tokens"])
        if len(calls) == 1:
            return httpx.Response(400, text=message)
        if "thinking" in body:
            return httpx.Response(400, json={"error": {"param": "thinking.type"}})
        return httpx.Response(200, json={"choices": [{"message": {"content": "OK"}}]})

    async with adapter(handle) as (obj, req):
        profile = req.profile.model_copy(update={"max_tokens": 12000, "context_window": 128000})
        for p in (profile, profile, req.profile):
            assert (await obj.complete_chat(req.model_copy(update={"profile": p}))).text == "OK"
        assert obj.lease.max_output_cap == {"demo": cap}
        assert profile.max_tokens == 12000
    assert calls == [12000, cap, cap, cap, min(4096, cap)]


@pytest.mark.parametrize(
    "message,count",
    [
        ("bad model", 1),
        ("max_tokens must be greater than 1", 1),
        ("max_tokens too large for non-thinking mode", 2),
    ],
)
async def test_rejection_is_bounded(message, count):
    calls = []

    def handle(request):
        calls.append(request)
        return httpx.Response(400, json={"error": {"message": message}})

    async with adapter(handle) as (obj, req):
        with pytest.raises(AppError) as exc:
            await obj.complete_chat(req)
        assert exc.value.code == E.E_LLM_REQUEST_REJECTED
    assert len(calls) == count


@pytest.mark.parametrize(
    "status, error",
    [
        (400, {"error": {"type": "api_error", "message": "unknown parameter"}}),
        (422, {"detail": [{"type": "extra_forbidden", "loc": ["body", "field"]}]}),
        (422, {"error": {"details": [{"loc": ["body", "thinking"]}]}}),
        (422, "Unexpected keyword argument"),
    ],
)
async def test_first_call_negotiates_validation_errors(status, error):
    calls = []

    def handle(request):
        calls.append(json.loads(request.content))
        if len(calls) == 1:
            if isinstance(error, str):
                return httpx.Response(status, text=error)
            return httpx.Response(status, json=error)
        return sse(choice("OK", "stop"))

    async with adapter(handle) as (obj, req):
        assert [c.text async for c in obj.stream_chat(req)] == ["OK", ""]
    assert ["thinking" in body for body in calls] == [True, False]


@pytest.mark.parametrize("failure", [httpx.ConnectTimeout, httpx.RemoteProtocolError])
async def test_only_retry_cold_connection_before_headers(failure):
    calls = []

    def handle(request):
        calls.append(request)
        if len(calls) != 2:
            raise failure("cold")
        return sse(choice("OK", "stop"))

    async with adapter(handle) as (obj, req):
        assert [c.text async for c in obj.stream_chat(req)] == ["OK", ""]
        assert obj.lease.warmed
        with pytest.raises(AppError):
            await obj.complete_chat(req)
    assert len(calls) == 3


async def test_protocol_reset_after_headers_is_never_replayed():
    calls = []

    class Reset(httpx.AsyncByteStream):
        async def __aiter__(self):
            yield b"data: "
            raise httpx.RemoteProtocolError("connection reset")

    def handle(request):
        calls.append(request)
        return httpx.Response(200, stream=Reset())

    async with adapter(handle) as (obj, req):
        with pytest.raises(AppError) as exc:
            await obj.complete_chat(req)
        assert exc.value.code == E.E_LLM_PROTOCOL_ERROR and obj.lease.warmed
    assert len(calls) == 1


async def test_rotate_lease_capabilities_only_for_same_endpoint():
    p = provider()
    pool = HttpPool(
        Config(), offline_resolve, transport_factory=lambda _: httpx.MockTransport(None)
    )
    try:
        async with pool.lease(p, 1, Proxy()) as old:
            old.no_usage.add("demo")
            old.no_thinking.add("demo")
            old.max_output_cap["demo"] = 1200
        async with pool.lease(p, 2, Proxy()) as new:
            assert new.no_usage == new.no_thinking == {"demo"}
            assert new.max_output_cap == {"demo": 1200}
        changed = p.model_copy(update={"base_url": "https://other.example"})
        async with pool.lease(changed, 3, Proxy()) as other:
            assert not (other.no_usage or other.no_thinking or other.max_output_cap)
    finally:
        await pool.aclose()


async def test_openai_sse_capability_and_pinning():
    bodies = []

    def handle(request):
        assert request.url.host == "8.8.8.8" and request.headers["host"] == "llm.example"
        assert request.extensions["sni_hostname"] == "llm.example"
        assert request.headers["authorization"] == "Bearer demo-test"
        assert request.extensions["timeout"] == {"read": 90, "write": 15, "pool": 5, "connect": 15}
        assert request.url.path == "/v1/chat/completions"
        body = json.loads(request.content)
        bodies.append(body)
        if len(bodies) == 1:
            assert body["stream_options"] == {"include_usage": True}
            return httpx.Response(400, json={"error": {"param": "stream_options"}})
        assert "stream_options" not in body
        return sse(
            b'data: {"choices":\r\ndata: []}\r\n\r\n',
            choice("自"),
            choice("旋", "stop"),
            {"choices": [], "usage": {"prompt_tokens": 4, "completion_tokens": 2}},
            b"data: [DONE]\n\n",
        )

    async with adapter(handle) as (obj, request):
        for _ in range(2):
            chunks = [c async for c in obj.stream_chat(request)]
            assert "".join(c.text for c in chunks) == "自旋"
            assert chunks[-1].finish == "stop" and chunks[-1].usage == Usage(
                prompt_tokens=4, completion_tokens=2
            )
    assert len(bodies) == 3


@pytest.mark.parametrize(
    "raw,code",
    [
        (b"data: \xff\n\n", E.E_LLM_PROTOCOL_ERROR),
        (b"data: {\n\n", E.E_LLM_PROTOCOL_ERROR),
        (b"data: [DONE]\n\n", E.E_LLM_PROTOCOL_ERROR),
        (choice("partial"), E.E_LLM_PROTOCOL_ERROR),
        (choice("x", "length"), E.E_LLM_CONTEXT_OVERFLOW),
        (choice("x", "content_filter"), E.E_LLM_CONTENT_FILTERED),
    ],
)
async def test_bad_stream(raw, code):
    async with adapter(lambda _: sse(raw)) as (obj, request):
        with pytest.raises(AppError) as e:
            _ = [c async for c in obj.stream_chat(request)]
        assert e.value.code == code


async def test_frame_limit():
    async def too_large():
        yield b"x" * (MAX_FRAME + 1)

    with pytest.raises(AppError):
        _ = [event async for event in events(too_large())]


async def test_anthropic():
    def handle(request):
        assert (
            request.headers["x-api-key"] == "demo-test"
            and request.headers["anthropic-version"] == "2023-06-01"
        )
        body = json.loads(request.content)
        assert (
            body["system"] == "system"
            and body["max_tokens"] == 4096
            and request.url.path.endswith("/messages")
        )
        return sse(
            {"type": "message_start", "message": {"usage": {"input_tokens": 11}}},
            {"type": "content_block_start", "index": 0, "content_block": {"type": "thinking"}},
            {
                "type": "content_block_delta",
                "index": 0,
                "delta": {"type": "thinking_delta", "thinking": "hidden"},
            },
            {"type": "content_block_start", "index": 1, "content_block": {"type": "text"}},
            {
                "type": "content_block_delta",
                "index": 1,
                "delta": {"type": "text_delta", "text": "可见"},
            },
            {
                "type": "content_block_delta",
                "index": 1,
                "delta": {"type": "signature_delta", "signature": "hidden"},
            },
            {
                "type": "message_delta",
                "delta": {"stop_reason": "end_turn"},
                "usage": {"output_tokens": 4},
            },
            {"type": "message_stop"},
        )

    async with adapter(handle, "anthropic") as (obj, request):
        chunks = [c async for c in obj.stream_chat(request)]
        assert "".join(c.text for c in chunks) == "可见" and chunks[-1].usage == Usage(
            prompt_tokens=11, completion_tokens=4
        )
    async with adapter(
        lambda _: sse(b'event: error\ndata: {"error":{"type":"overloaded_error"}}\n\n'), "anthropic"
    ) as (obj, request):
        with pytest.raises(AppError) as e:
            _ = [c async for c in obj.stream_chat(request)]
        assert e.value.code == E.E_LLM_UPSTREAM_5XX


async def test_gemini():
    def handle(request):
        assert request.headers["x-goog-api-key"] == "demo-test" and request.url.query == b"alt=sse"
        assert request.url.path.endswith("/models/demo:streamGenerateContent")
        assert json.loads(request.content)["systemInstruction"]["parts"] == [{"text": "system"}]
        return sse(
            {
                "candidates": [
                    {
                        "content": {"parts": [{"thought": True, "text": "hidden"}, {"text": "光"}]},
                        "finishReason": "STOP",
                    }
                ]
            },
            {"usageMetadata": {"promptTokenCount": 1, "candidatesTokenCount": 2}},
        )

    async with adapter(handle, "gemini") as (obj, request):
        chunks = [c async for c in obj.stream_chat(request)]
        assert "".join(c.text for c in chunks) == "光" and chunks[-1].usage == Usage(
            prompt_tokens=1, completion_tokens=2
        )
    async with adapter(lambda _: sse({"promptFeedback": {"blockReason": "SAFETY"}}), "gemini") as (
        obj,
        request,
    ):
        with pytest.raises(AppError) as e:
            _ = [c async for c in obj.stream_chat(request)]
        assert e.value.code == E.E_LLM_CONTENT_FILTERED


@pytest.mark.parametrize(
    "kind,data",
    [
        ("openai_compatible", {"choices": [{"message": {"content": "yes"}}]}),
        (
            "anthropic",
            {
                "content": [
                    {"type": "thinking", "thinking": "secret"},
                    {"type": "text", "text": "yes"},
                ]
            },
        ),
        (
            "gemini",
            {"candidates": [{"content": {"parts": [{"text": "yes"}]}, "finishReason": "STOP"}]},
        ),
    ],
)
async def test_complete_and_discover(kind, data):
    def handle(request):
        if request.method == "GET":
            return httpx.Response(
                200,
                json={"models": [{"name": "models/m"}]}
                if kind == "gemini"
                else {"data": [{"id": "m"}]},
            )
        return httpx.Response(200, json=data)

    async with adapter(handle, kind) as (obj, request):
        result = await obj.complete_chat(request)
        assert result.text == "yes" and result.usage.prompt_tokens is None
        assert (await obj.list_models()).models == ["m"]


@pytest.mark.parametrize(
    "kind, metadata, limits",
    [
        ("gemini", {"inputTokenLimit": 1048576, "outputTokenLimit": 8192}, (1048576, 8192)),
        ("openai_compatible", {"max_context_length": 32000}, (32000, None)),
        (
            "openai_compatible",
            {"context_length": 128000, "top_provider": {"max_completion_tokens": 16384}},
            (128000, 16384),
        ),
        ("openai_compatible", {"max_model_len": 8192}, (8192, None)),
        ("openai_compatible", {"limits": {"context": 4096, "output": 4096}}, (4096, None)),
        (
            "openai_compatible",
            {"context_window": "8192", "max_tokens": True, "meta": {"n_ctx_train": 16384}},
            (16384, None),
        ),
        (
            "openai_compatible",
            {"context_length": 1023, "max_tokens": 1000001, "top_provider": []},
            (None, None),
        ),
        ("openai_compatible", {}, (None, None)),
        ("openai_compatible", {"owned_by": "deepseek"}, (None, None)),
    ],
)
async def test_discovery_limits(kind, metadata, limits):
    data = (
        {"models": [{"name": "models/m", **metadata}]}
        if kind == "gemini"
        else {"data": [{"id": "m", **metadata}]}
    )
    async with adapter(lambda _: httpx.Response(200, json=data), kind) as (obj, _):
        result = await obj.list_models()
    assert result.models == ["m"]
    assert result.limits.get("m", (None, None)) == limits


async def test_unsafe_destinations():
    async with adapter(
        lambda req: pytest.fail("unsafe dispatch"), base="https://mixed.example"
    ) as (obj, request):
        with pytest.raises(AppError) as e:
            await obj.complete_chat(request)
        assert e.value.code == E.E_AUTH_FORBIDDEN
    async with adapter(
        lambda req: httpx.Response(302, headers={"Location": "https://other.example"})
    ) as (obj, request):
        with pytest.raises(AppError) as e:
            await obj.complete_chat(request)
        assert e.value.code == E.E_AUTH_FORBIDDEN
    async with adapter(
        lambda req: httpx.Response(200, json={"data": [], "next": "https://other.example/models"})
    ) as (obj, _):
        with pytest.raises(AppError) as e:
            await obj.list_models()
        assert e.value.code == E.E_AUTH_FORBIDDEN


async def test_proxy_and_revision_drain():
    calls = []

    def factory(url):
        def fail(req):
            calls.append(url)
            raise httpx.ConnectError("offline")

        return httpx.MockTransport(fail)

    async def missing():
        return None

    pool = HttpPool(Config(), offline_resolve, transport_factory=factory, proxy_resolver=missing)
    proxy = Proxy(mode="manual", url="socks5://127.0.0.1:8080")
    p = provider()
    async with pool.lease(p, 1, proxy) as old:
        async with pool.lease(p, 1, proxy) as same:
            assert old is same
        async with pool.lease(p, 2, proxy) as new:
            assert old.draining and not old.client.is_closed
            with pytest.raises(AppError) as e:
                async with new.request("GET", p.base_url + "/models", 60):
                    pytest.fail("unexpected")
            assert e.value.code == E.E_NETWORK_PROXY_ERROR
    assert old.client.is_closed
    with pytest.raises(AppError) as e:
        async with pool.lease(p, 3, Proxy(mode="system")):
            pytest.fail("unexpected")
    assert e.value.code == E.E_NETWORK_PROXY_ERROR and calls == [proxy.url]
    await pool.aclose()

    class Stream:
        async def start_tls(self, ctx, name, timeout):
            calls.append(name)
            return self

    first = TunnelStream(Stream(), "provider.example", True)
    second = await first.start_tls(None, "proxy.example")
    await second.start_tls(None, "8.8.8.8")
    assert calls[-2:] == ["proxy.example", "provider.example"]


async def test_limits_and_quota():
    clock = FakeClock()
    uid = str(uuid4())
    h = {"date": "Thu, 01 Jan 1970 00:00:00 GMT", "retry-after": "Thu, 01 Jan 1970 00:00:03 GMT"}
    assert (
        retry_after(h, clock.now()) == 3000
        and retry_after({"retry-after": "2"}, clock.now()) == 2000
    )
    waits = []
    notifications = []

    async def sleep(seconds):
        waits.append(seconds)
        clock.tick += seconds

    async def notify(warning):
        notifications.append(warning.retry_after_ms)

    limits = Limits(clock, sleep, lambda: 0)

    async def fail():
        raise upstream_error(429, {"error": {"message": "weekly quota"}}, {}, uid, clock)

    with pytest.raises(AppError) as err:
        await limits.execute((uid, None), Settings(), fail, notify=notify)
    assert (
        err.value.quota_scope == QuotaScope.window
        and waits == [1, 2, 4]
        and notifications == [1000, 2000, 4000]
    )

    async def hard():
        raise upstream_error(429, {"error": {"code": "weekly_limit_exceeded"}}, {}, uid, clock)

    fallback = Route(provider_id=str(uuid4()), model_id="alt")
    with pytest.raises(AppError) as err:
        await limits.execute((uid, "new-ref"), Settings(), hard, fallback=fallback)
    assert (
        err.value.quota_scope == QuotaScope.weekly
        and err.value.details.fallback_model_id == "alt"
        and len(waits) == 3
    )

    async def success():
        return 1

    for _ in range(6):
        await limits.execute((uid, "bucket"), Settings(), success)
    assert waits[-1] == 0.5


@pytest.mark.parametrize(
    ("answers", "expected_ip"),
    [
        ({"2001:2::129", "198.18.1.77"}, "198.18.1.77"),
        ({"2001:2::129", "::ffff:198.18.1.77"}, "198.18.1.77"),
        ({"2001:2::129"}, "2001:2::129"),
    ],
)
async def test_tun_fakes_pin_numeric_socket_but_verify_cloud_hostname(
    monkeypatch, answers, expected_ip
):
    # Run the actual HTTPX / httpcore TLS and HTTP request paths with no network I/O.
    connections, names, writes = [], [], []

    async def resolve(host, port):
        assert (host, port) == ("api.deepseek.com", 443)
        return answers

    class Socket(httpcore.AsyncNetworkStream):
        async def start_tls(self, ssl_context, server_hostname=None, timeout=None):
            assert ssl_context.check_hostname and ssl_context.verify_mode == ssl.CERT_REQUIRED
            names.append(server_hostname)
            return self

        async def write(self, buffer, timeout=None):
            writes.append(buffer)

        async def read(self, max_bytes, timeout=None):
            return b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}"

        async def aclose(self):
            pass

        def get_extra_info(self, info):
            return None

    async def connect(self, host, port, **kwargs):
        connections.append((host, port))
        return Socket()

    monkeypatch.setattr(httpcore.AnyIOBackend, "connect_tcp", connect)
    pool = HttpPool(Config(), resolve)
    p = provider(base="https://api.deepseek.com/v1")
    try:
        async with (
            pool.lease(p, 1, Proxy()) as lease,
            lease.request("GET", p.base_url + "/models", 30) as response,
        ):
            assert await response.aread() == b"{}"
    finally:
        await pool.aclose()
    assert connections == [(expected_ip, 443)]
    assert names == ["api.deepseek.com"]
    assert b"\r\nhost: api.deepseek.com\r\n" in b"".join(writes).lower()


@pytest.mark.parametrize("scheme", ["http", "https"])
async def test_numeric_connect_preserves_tls_and_host(monkeypatch, scheme):
    # Exercise httpcore's real CONNECT implementation, mocking only its socket.
    names = []
    writes = []
    replies = iter(
        [
            b"HTTP/1.1 200 Connection Established\r\n\r\n",
            b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}",
        ]
    )

    class Socket(httpcore.AsyncNetworkStream):
        async def read(self, max_bytes, timeout=None):
            return next(replies)

        async def write(self, buffer, timeout=None):
            writes.append(buffer)

        async def start_tls(self, ssl_context, server_hostname=None, timeout=None):
            assert ssl_context.check_hostname
            names.append(server_hostname)
            return self

        async def aclose(self):
            pass

        def get_extra_info(self, info):
            return None

    async def connect(self, host, port, **kwargs):
        assert (host, port) == ("127.0.0.1", 8118)
        return Socket()

    monkeypatch.setattr(httpcore.AnyIOBackend, "connect_tcp", connect)
    pool = HttpPool(Config(), offline_resolve)
    p = provider()
    async with (
        pool.lease(p, 1, Proxy(mode="manual", url=f"{scheme}://localhost:8118")) as lease,
        lease.request("GET", p.base_url + "/models", 30) as response,
    ):
        assert await response.aread() == b"{}"
    await pool.aclose()
    assert b"CONNECT 8.8.8.8:443 HTTP/1.1" in b"".join(writes)
    assert b"host: llm.example" in b"".join(writes).lower()
    assert names == (["localhost", "llm.example"] if scheme == "https" else ["llm.example"])


async def test_local_proxy_with_tun_fake_ip_connects_by_hostname_and_verifies_tls(monkeypatch):
    names = []
    writes = []
    replies = iter(
        [
            b"HTTP/1.1 200 Connection Established\r\n\r\n",
            b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}",
        ]
    )

    class Socket(httpcore.AsyncNetworkStream):
        async def read(self, max_bytes, timeout=None):
            return next(replies)

        async def write(self, buffer, timeout=None):
            writes.append(buffer)

        async def start_tls(self, ssl_context, server_hostname=None, timeout=None):
            assert ssl_context.check_hostname and ssl_context.verify_mode == ssl.CERT_REQUIRED
            names.append(server_hostname)
            return self

        async def aclose(self):
            pass

        def get_extra_info(self, info):
            return None

    async def connect(self, host, port, **kwargs):
        assert (host, port) == ("127.0.0.1", 7890)
        return Socket()

    async def resolve(host, port):
        if host in ("127.0.0.1", "localhost"):
            return {"127.0.0.1"}
        if host == "proxy.corp.example":
            return {"93.184.216.34"}
        assert host == "api.deepseek.com"
        return {"198.18.1.77", "2001:2::129"}

    async def gnome_proxy():
        return "http://127.0.0.1:7890"

    monkeypatch.setattr(httpcore.AnyIOBackend, "connect_tcp", connect)
    pool = HttpPool(Config(), resolve, proxy_resolver=gnome_proxy)
    p = provider(base="https://api.deepseek.com/v1")
    try:
        async with (
            pool.lease(p, 1, Proxy(mode="system")) as lease,
            lease.request("POST", p.base_url + "/chat/completions", 30) as response,
        ):
            assert await response.aread() == b"{}"

        # Remote (non-loopback) proxy must still reject TUN synthetic answers.
        with pytest.raises(AppError) as err:
            async with (
                pool.lease(
                    p, 2, Proxy(mode="manual", url="http://proxy.corp.example:8080")
                ) as lease,
                lease.request("POST", p.base_url + "/chat/completions", 30),
            ):
                pass
        assert err.value.code == E.E_AUTH_FORBIDDEN
    finally:
        await pool.aclose()
    assert b"CONNECT api.deepseek.com:443 HTTP/1.1" in b"".join(writes)
    assert b"host: api.deepseek.com" in b"".join(writes).lower()
    assert names == ["api.deepseek.com"]


async def test_retry_after_shared_window():
    clock = FakeClock()

    async def no_wait(delay):
        pytest.fail("auto_wait disabled")

    calls = []
    uid = str(uuid4())

    async def attempt():
        calls.append(True)
        raise upstream_error(
            429, {"error": {"type": "rate_limit_error"}}, {"Retry-After": "8"}, uid, clock
        )

    limits = Limits(clock, no_wait, lambda: 0)
    for _ in range(2):
        with pytest.raises(AppError) as exc:
            await limits.execute((uid, "v1"), Settings(auto_wait=False), attempt)
        assert exc.value.retry_after_ms == 8000
    assert len(calls) == 1
    assert (
        upstream_error(429, {"error": {"code": "insufficient_balance"}}, {}, uid, clock).quota_scope
        == QuotaScope.billing
    )


async def test_pagination_and_maximum_pages():
    calls = []

    def mock(req):
        if calls:
            assert req.url.params["after"] == str(len(calls))
        calls.append(req.url)
        return httpx.Response(200, json={"has_more": True, "data": [{"id": str(len(calls))}]})

    async with adapter(mock) as (obj, _):
        assert len((await obj.list_models()).models) == len(calls) == 20
