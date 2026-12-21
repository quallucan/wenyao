import asyncio
import json
from uuid import uuid4

import httpx
import pytest
import pytest_asyncio
from conftest import BASE, headers
from test_llm_adapters import choice, sse

from app.api.schemas.common import Text
from app.core.errors import AppError, ErrorCode
from app.storage.repositories import HistoryRepository

P = BASE + "/providers"
S = BASE + "/settings"
T = BASE + "/translate/"
H = BASE + "/history"


def frames(response):
    assert response.status_code == 200 and response.headers["content-type"].startswith(
        "text/event-stream"
    )
    result = []
    for i, frame in enumerate(response.text.strip().split("\n\n"), 1):
        ident, event, data = frame.splitlines()
        assert ident == f"id: {response.headers['x-request-id']}:{i}"
        result.append((event[7:], json.loads(data[6:])))
    return result


@pytest_asyncio.fixture
async def api(app):
    def forbidden(request):
        pytest.fail("unexpected upstream request")

    app.state.mock = forbidden
    app.state.container.pool.transport_factory = lambda _: httpx.MockTransport(
        lambda request: app.state.mock(request)
    )
    async with (
        app.router.lifespan_context(app),
        httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://testserver", trust_env=False
        ) as client,
    ):
        yield client


async def setup(api, samples, *, stream=True):
    body = samples[20]["body"]
    body["models"][0]["stream_enabled"] = stream
    r = await api.post(P, headers=headers(), json=body)
    assert r.status_code == 201
    route = {"provider_id": r.json()["provider_id"], "model_id": "lab-7b"}
    assert (
        await api.patch(S, headers=headers(), json={"routes": {"default": route}})
    ).status_code == 200
    return route


async def test_word_and_text(api, app, samples):
    route = await setup(api, samples)
    calls = []

    def handle(req):
        calls.append(json.loads(req.content))
        assert "authorization" not in req.headers
        return sse(
            choice("```text\n【英语】 "),
            choice("自旋守恒。\n```", "stop"),
            {"choices": [], "usage": {"prompt_tokens": 8, "completion_tokens": 2}},
        )

    app.state.mock = handle
    r = await api.post(T + "text", headers=headers(), json={"query": "Spin is conserved."})
    data = frames(r)
    assert [k for k, _ in data] == ["meta", "warning", "delta", "delta", "done"]
    assert data[0][1]["provider_id"] == route["provider_id"]
    done = data[-1][1]
    assert done["final_text"] == "【英语】 自旋守恒。" and done["detected_language_label"] == "英语"
    assert (
        done["usage"]["completion_tokens"] == 2
        and done["warnings"][0]["code"] == "FORMAT_FENCE_STRIPPED"
    )
    history = (await api.get(H + "/" + done["history_id"], headers=headers())).json()
    assert history["detected_language"] is None and history["tokens_used"] == 10
    assert (
        await api.post(T + "cancel/" + done["request_id"], headers=headers())
    ).status_code == 409
    assert (await api.post(T + "cancel/" + str(uuid4()), headers=headers())).status_code == 404
    r = await api.post(
        T + "word",
        headers=headers(),
        json={"query": "量子（日语）", "target_language": "法语", "stream": False},
    )
    assert r.status_code == 200 and r.json()["warnings"][0]["code"] == "TARGET_CONFLICT"
    assert (
        "法语" in calls[-1]["messages"][0]["content"]
        and calls[-1]["messages"][1]["content"] == "量子（日语）"
    )
    assert len(calls) == 2


@pytest.mark.parametrize("task", ["word", "text"])
@pytest.mark.parametrize("enabled", [True, False])
async def test_translation_thinking_and_fallback(api, app, samples, task, enabled):
    await setup(api, samples, stream=False)
    calls = []

    def handle(req):
        payload = json.loads(req.content)
        calls.append(payload)
        if len(calls) == 1:
            assert payload["thinking"] == {"type": "enabled" if enabled else "disabled"}
            return httpx.Response(400, text="unsupported parameter: thinking")
        assert "thinking" not in payload
        return httpx.Response(200, json={"choices": [{"message": {"content": "【英语】 自旋"}}]})

    app.state.mock = handle
    response = await api.post(
        T + task,
        headers=headers(),
        json={"query": "spin", "thinking_enabled": enabled, "stream": False},
    )
    assert response.status_code == 200 and len(calls) == 2


async def test_missing_route_unknown_and_invalid(api, app, samples):
    r = await api.post(T + "text", headers=headers(), json={"query": "hi"})
    assert r.status_code == 422 and r.json()["details"]["field"] == "routes"
    route = await setup(api, samples)
    r = await api.post(
        T + "text", headers=headers(), json={**route, "model_id": "no", "query": "hi"}
    )
    assert r.status_code == 422 and r.json()["details"]["field"] == "routes"
    r = await api.post(T + "word", headers=headers(), json={"query": "  "})
    assert r.status_code == 422 and r.json()["code"] == "E_VALIDATION_EMPTY_INPUT"
    r = await api.post(
        T + "text", headers={**headers(), "Last-Event-ID": "bad"}, json={"query": "hi"}
    )
    assert r.status_code == 422
    r = await api.post(
        T + "text", headers={**headers(), "Accept": "application/json"}, json={"query": "hi"}
    )
    assert r.status_code == 406


async def test_nonstream_wrapped_history_and_glossary(api, app, samples, monkeypatch):
    await setup(api, samples, stream=False)
    glossary = (
        await api.post(BASE + "/glossaries", headers=headers(), json=samples[30]["body"])
    ).json()
    calls = []

    def mock(request):
        body = json.loads(request.content)
        calls.append(body)
        assert not body["stream"] and "自旋" in body["messages"][0]["content"]
        assert body["messages"][1]["content"] == "spin [[MATH_INLINE_001]]"
        return httpx.Response(
            200, json={"choices": [{"message": {"content": "【英语】 自旋 [[MATH_INLINE_001]]"}}]}
        )

    app.state.mock = mock
    body = {"query": "spin $x$", "glossary_ids": [glossary["glossary_id"]]}
    await api.patch(S, headers=headers(), json={"history_days": 0})
    data = frames(await api.post(T + "text", headers=headers(), json=body))
    assert [k for k, _ in data] == ["meta", "delta", "done"]
    assert data[-1][1]["history_id"] is None and data[1][1]["text"] == "【英语】 自旋 $x$"
    assert (await api.get(H, headers=headers())).json()["total"] == 0
    await api.patch(S, headers=headers(), json={"history_days": 1})

    async def fail(*args):
        raise RuntimeError("private")

    monkeypatch.setattr(HistoryRepository, "insert", fail)
    r = await api.post(T + "text", headers=headers(), json={**body, "stream": False})
    assert (
        r.json()["history_id"] is None and r.json()["warnings"][0]["code"] == "HISTORY_UNAVAILABLE"
    )
    assert len(calls) == 2 and "private" not in r.text


async def test_protection_failure_no_retry(api, app, samples):
    await setup(api, samples)
    calls = []

    def mock(req):
        calls.append(req.url)
        return sse(choice("【英语】 text"), choice("[[MATH_INLINE_002]]", "stop"))

    app.state.mock = mock
    result = frames(await api.post(T + "text", headers=headers(), json={"query": "x $a+b$"}))
    assert len(calls) == 1 and "$a+b$" in result[-1][1]["final_text"]
    assert any(v.get("code") == "ORIGINAL_PRESERVED" for _, v in result)


async def test_diagnostics_and_discovery(app, api, samples):
    route = await setup(api, samples)
    url = P + "/" + route["provider_id"]

    def mock(req):
        if req.method == "GET":
            return httpx.Response(
                200,
                json={
                    "data": [
                        {"id": "z", "context_length": 64000, "max_output_tokens": 8192},
                        {"id": "lab-7b"},
                    ]
                },
            )
        assert json.loads(req.content)["messages"][-1]["content"] == "OK"
        return sse(choice("OK", "stop"))

    app.state.mock = mock
    data = (await api.post(url + "/test", headers=headers(), json={"model_id": "lab-7b"})).json()
    assert data["ok"] and data["ttft_ms"] == 0 and data["stream"]
    r = await api.get(url + "/models", headers=headers())
    assert r.json()["items"] == [
        {"model_id": "lab-7b", "origin": "both", "context_window": None, "max_tokens": None},
        {"model_id": "z", "origin": "remote", "context_window": 64000, "max_tokens": 8192},
    ]
    app.state.mock = lambda req: httpx.Response(404)
    r = await api.get(url + "/models", headers=headers())
    assert (
        r.json()["warnings"][0]["code"] == "MODEL_LIST_UNAVAILABLE"
        and r.json()["items"][0]["origin"] == "configured"
        and r.json()["items"][0]["context_window"] is r.json()["items"][0]["max_tokens"] is None
    )


async def test_no_automatic_quota_fallback(app, api, samples):
    route = await setup(api, samples)
    other = dict(samples[20]["body"], name="other", base_url="http://127.0.0.1:6500/v1")
    second = (await api.post(P, headers=headers(), json=other)).json()
    fallback = {**route, "provider_id": second["provider_id"]}
    await api.patch(S, headers=headers(), json={"routes": {"quota_fallback": fallback}})
    calls = []

    def mock(req):
        calls.append(req.url.port)
        return httpx.Response(
            429, json={"error": {"code": "insufficient_quota", "message": "sensitive"}}
        )

    app.state.mock = mock
    result = frames(await api.post(T + "text", headers=headers(), json={"query": "spin"}))
    error = result[-1][1]
    assert result[-1][0] == "error" and error["code"] == "E_LLM_QUOTA_EXHAUSTED"
    assert error["details"]["fallback_provider_id"] == second["provider_id"] and calls == [11434]
    assert error["details"]["fallback_model_id"] == "lab-7b" and "sensitive" not in str(error)
    r = await api.post(
        T + "word", headers=headers(), json={**fallback, "query": "hi", "stream": False}
    )
    assert (
        r.status_code == 429
        and "fallback_provider_id" not in r.json()["details"]
        and calls == [11434, 6500]
    )


async def test_no_retry_after_delta(app, api, samples):
    await setup(api, samples)
    calls = []

    def mock(req):
        calls.append(req.url)
        return sse(choice("【英语】 partial"), {"error": {"code": "rate_limit_exceeded"}})

    app.state.mock = mock
    result = frames(await api.post(T + "text", headers=headers(), json={"query": "spin"}))
    assert [k for k, _ in result] == ["meta", "delta", "error"] and result[-1][1][
        "code"
    ] == "E_LLM_RATE_LIMITED"
    assert len(calls) == 1


@pytest.mark.parametrize("rate", [True, False])
async def test_cancel_and_duplicate(app, api, samples, rate):
    await setup(api, samples)
    blocked = asyncio.Event()
    closed = asyncio.Event()

    class Hanging(httpx.AsyncByteStream):
        async def __aiter__(self):
            yield b'data: {"choices":[{"delta":{"content":"hello"}}]}\n\n'
            blocked.set()
            await asyncio.Event().wait()

        async def aclose(self):
            closed.set()

    async def sleep(seconds):
        blocked.set()
        await asyncio.Event().wait()

    app.state.container.limits.sleep = sleep
    app.state.mock = lambda req: (
        httpx.Response(429, json={}, headers={"Retry-After": "20"})
        if rate
        else httpx.Response(200, stream=Hanging())
    )
    h = headers()
    url = T + "cancel/" + h["X-Request-Id"]
    original = asyncio.create_task(api.post(T + "text", headers=h, json={"query": "q"}))
    await asyncio.wait_for(blocked.wait(), 3)
    assert (await api.post(T + "text", headers=h, json={"query": "q"})).status_code == 409
    assert (await api.post(url, headers=headers())).status_code == 202
    data = frames(await asyncio.wait_for(original, 3))
    assert data[-1][1]["code"] == "E_SYSTEM_CANCELLED"
    if rate:
        assert data[1][1]["code"] == "RATE_LIMIT_WAIT"
    else:
        assert closed.is_set()
    assert not app.state.container.preferences.leases
    assert (await api.post(url, headers=headers())).status_code == 202
    assert (await api.get(H, headers=headers())).json()["total"] == 0
    app.state.container.clock.tick += 61
    assert (await api.post(url, headers=headers())).status_code == 404


async def test_disconnect_aborts_json_and_rolls_back_history(app, api, samples, monkeypatch):
    await setup(api, samples)
    inserted = asyncio.Event()
    actual = HistoryRepository.insert

    async def pause(repo, *args):
        await actual(repo, *args)
        inserted.set()
        await asyncio.Event().wait()

    monkeypatch.setattr(HistoryRepository, "insert", pause)
    app.state.mock = lambda req: sse(choice("【英语】 hi", "stop"))

    async def receive():
        await inserted.wait()
        return {"type": "http.disconnect"}

    service = app.state.container.translation
    with pytest.raises(AppError) as exc:
        await asyncio.wait_for(
            service.translate(str(uuid4()), Text(query="example", stream=False), receive), 3
        )
    assert exc.value.code == ErrorCode.E_SYSTEM_CANCELLED
    assert not service.active and not service.preferences.leases
    assert (await api.get(H, headers=headers())).json()["total"] == 0
