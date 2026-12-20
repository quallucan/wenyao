import asyncio
import json
import os
from pathlib import Path
from uuid import uuid4

import httpx
import pytest
from conftest import BASE, headers
from fastapi.testclient import TestClient
from test_translate_api import setup

from app.core.config import Config
from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.chunking import estimate
from app.llm.adapters.base import EMPTY_USAGE, ChatResult
from app.main import create_app
from app.platform.secrets import MemorySecretStore

pytest_plugins = ["test_translate_api"]
D = BASE + "/documents"


class Model:
    def __init__(self):
        self.prompts = []
        self.gate = asyncio.Event()
        self.gate.set()
        self.entered = asyncio.Event()
        self.fail = False
        self.broken = False
        self.word = "译文"
        self.probes = 0

    async def complete_chat(self, req):
        self.prompts.append(req)
        if "只判断文档" in req.system:
            self.probes += 1
            return ChatResult('{"source":"en","target":"zh","uncertainty":null}', EMPTY_USAGE)
        self.entered.set()
        await self.gate.wait()
        if self.fail:
            raise AppError(E.E_LLM_PROTOCOL_ERROR)
        text = req.messages[0].content.replace("Body", self.word)
        return ChatResult("broken" if self.broken else text, EMPTY_USAGE)


@pytest.fixture
async def model(api, app, samples, monkeypatch, request):
    if hasattr(request, "param"):
        window, limit = request.param
        samples[20]["body"]["models"][0].update(context_window=window, max_tokens=limit)
    await setup(api, samples)
    m = Model()

    async def execute(snapshot, attempt, **options):
        return await attempt(m)

    monkeypatch.setattr(app.state.container.gateway, "execute", execute)
    return m


async def upload(api, text="# A\n\nBody $x$.\n\n# B\n\nBody 2."):
    response = await api.post(D, headers=headers(), files={"file": ("../paper.md", text.encode())})
    assert response.status_code == 201, response.text
    row = response.json()
    assert row["status"] == "ready" and row["file_name"] == "paper.md"
    return D + "/" + row["doc_id"]


async def start(api, path, **kw):
    h = headers()
    r = await api.post(path + "/translate", headers=h, json=kw)
    assert r.status_code == 202, r.text
    assert r.json()["run_id"] == h["X-Request-Id"]
    return r.json()["run_id"]


async def events(api, path, last=None):
    h = headers()
    if last:
        h["Last-Event-ID"] = last
    async with asyncio.timeout(15):
        response = await api.get(path + "/stream", headers=h)
    assert response.status_code == 200, response.text
    return [
        (frame.splitlines()[1][7:], json.loads(frame.splitlines()[2][6:]))
        for frame in response.text.strip().split("\n\n")
    ]


async def detail(api, path):
    r = await api.get(path, headers=headers())
    assert r.status_code == 200, r.text
    return r.json()


async def test_document_success(api, model, app):
    path = await upload(api)
    page = await api.get(D + "?status=ready&limit=1", headers=headers())
    assert page.json()["total"] == 1
    rid = await start(api, path)
    stream = await events(api, path)
    assert stream[0][0] == "meta" and stream[-1][0] == "done", stream
    row = await detail(api, path)
    assert row["snapshot"] == stream[-1][1]["final_text"] and row["status"] == "completed"
    assert row["snapshot"].startswith("【英语】\n\n# A\n\n译文 $x$")
    assert [p["chunk_index"] for k, p in stream if k == "delta"] == [0]
    assert "# B\n\n译文 2." in row["snapshot"]
    assert (await events(api, path, rid + ":1")) == stream[1:]
    assert (
        await api.get(path + "/stream", headers={**headers(), "Last-Event-ID": "x"})
    ).status_code == 422
    assert (
        await api.get(path + "/stream?run_id=" + str(uuid4()), headers=headers())
    ).status_code == 409
    assert (
        await api.get(
            path + "/stream", headers={**headers(), "Last-Event-ID": row["last_event_id"]}
        )
    ).status_code == 409
    app.state.container.clock.tick += 301
    assert (await api.get(path + "/stream", headers=headers())).status_code == 410
    data = await api.post(path + "/export", headers=headers(), json={"format": "markdown"})
    assert (
        data.content == row["snapshot"].encode() and data.headers["x-export-warning-count"] == "0"
    )
    assert (await api.delete(path, headers=headers())).status_code == 204
    assert (await api.get(path, headers=headers())).status_code == 404


@pytest.mark.parametrize("override", [{}, {"thinking_enabled": False}])
async def test_document_thinking_inheritance_and_overrides(api, model, override):
    path = await upload(api, "Body")
    model.fail = True
    await start(api, path, thinking_enabled=True)
    assert (await events(api, path))[-1][0] == "error"
    assert all(req.thinking_enabled for req in model.prompts)
    model.fail = False
    assert (await api.post(path + "/resume", headers=headers(), json=override)).status_code == 202
    assert (await events(api, path))[-1][0] == "done"
    expected = override.get("thinking_enabled", True)
    assert model.prompts[-1].thinking_enabled is expected
    chunk_id = (await detail(api, path))["chunks"][0]["chunk_id"]
    endpoint = f"{path}/chunks/{chunk_id}/retry"
    for body in ({"thinking_enabled": not expected}, {}):
        assert (await api.post(endpoint, headers=headers(), json=body)).status_code == 202
        assert (await events(api, path))[-1][0] == "done"
        assert model.prompts[-1].thinking_enabled is body.get("thinking_enabled", expected)


async def test_pause_resume_retry_cancel(api, model, app):
    path = await upload(api)
    model.gate.clear()
    rid = await start(api, path, concurrency=1, full_context=False)
    await asyncio.wait_for(model.entered.wait(), 4)
    assert (await api.delete(path, headers=headers())).status_code == 409
    assert (
        await api.post(path + "/export", headers=headers(), json={"format": "markdown"})
    ).status_code == 409
    assert (await api.post(path + "/translate", headers=headers(), json={})).status_code == 409
    r = await api.post(path + "/pause", headers=headers())
    assert r.status_code == 202 and r.json()["run_id"] == rid
    model.gate.set()
    assert (await events(api, path))[-1][1]["code"] == "E_SYSTEM_PAUSED"
    row = await detail(api, path)
    assert row["status"] == "paused" and row["completed_chunks"] == 1
    assert (
        await api.post(path + "/translate", headers=headers(), json={"target_language": "de"})
    ).status_code == 409
    resume = await api.post(path + "/resume", headers=headers())
    assert resume.status_code == 202 and resume.json()["run_id"] != rid
    stream = await events(api, path)
    assert [p["chunk_index"] for k, p in stream if k == "delta"] == [1]
    assert model.probes == 1 and stream[-1][0] == "done"
    endpoint = path + "/chunks/" + row["chunks"][0]["chunk_id"] + "/retry"
    model.word = "改译"
    assert (
        await api.post(endpoint, headers=headers(), json={"extra_prompt": "formal"})
    ).status_code == 202
    stream = await events(api, path)
    assert "改译" in stream[-1][1]["final_text"] and "formal" in model.prompts[-1].system
    good = await detail(api, path)
    model.fail = True
    assert (await api.post(endpoint, headers=headers())).status_code == 202
    assert (await events(api, path))[-1][1]["code"] == "E_LLM_PROTOCOL_ERROR"
    row = await detail(api, path)
    assert (
        row["snapshot"] == good["snapshot"]
        and row["status"] == "completed"
        and row["chunks"][0]["retry_count"] == 2
    )
    model.fail = False
    model.gate.clear()
    model.entered.clear()
    assert (await api.post(endpoint, headers=headers())).status_code == 202
    await asyncio.wait_for(model.entered.wait(), 4)
    assert (await detail(api, path))["snapshot"] == good["snapshot"]
    for _ in range(2):
        assert (await api.post(path + "/cancel", headers=headers())).status_code == 202
    assert (await events(api, path))[-1][1]["code"] == "E_SYSTEM_CANCELLED"
    assert (await detail(api, path))["snapshot"] == good["snapshot"]
    assert (await api.post(path + "/resume", headers=headers())).status_code == 409
    assert not app.state.container.jobs.active


@pytest.mark.parametrize("failure", ["overflow", "markers", "single_block"])
async def test_runtime_split_keeps_one_checkpoint(api, model, failure):
    sep = " " if failure == "single_block" else "\n\n"
    path = await upload(api, sep.join(f"Body {i} $x_i$." for i in range(4)))
    complete = model.complete_chat
    sizes = []

    async def limited(req):
        if req.chunk_id:
            size = req.messages[0].content.count("Body")
            sizes.append(size)
            if size > (1 if failure == "single_block" else 2):
                if failure == "markers":
                    return ChatResult("lost tokens", EMPTY_USAGE)
                raise AppError(E.E_LLM_CONTEXT_OVERFLOW)
        return await complete(req)

    model.complete_chat = limited
    await start(api, path)
    stream = await events(api, path)
    assert stream[-1][0] == "done", stream
    row = await detail(api, path)
    assert len(row["chunks"]) == 1 and row["chunks"][0]["status"] == "completed"
    assert row["snapshot"].count("译文") == row["snapshot"].count("$x_i$") == 4
    assert "Body" not in row["snapshot"] and "ORIGINAL_PRESERVED" not in str(stream)
    assert (
        sizes
        == {"overflow": [4, 2, 2], "markers": [4, 4, 2, 2], "single_block": [4, 2, 1, 1, 2, 1, 1]}[
            failure
        ]
    )


async def test_reinforcement_preserves_original(api, model):
    path = await upload(api, "Body $x_i$.\n\n```python\nx=1\n```")
    model.broken = True
    await start(api, path, full_context=False)
    stream = await events(api, path)
    assert [p["code"] for k, p in stream if k == "warning"] == [
        "PLACEHOLDER_RETRY",
        "ORIGINAL_PRESERVED",
    ]
    assert len(model.prompts) == 3 and "清单" in model.prompts[-1].system
    row = await detail(api, path)
    assert row["chunks"][0]["status"] == "preserved" and row["completed_chunks"] == 2
    assert row["snapshot"].count("## 翻译说明") == 1 and "Body $x_i$." in row["snapshot"]


async def test_shutdown_recovery_and_resume(api, model, app):
    path = await upload(api, "Body")
    model.gate.clear()
    await start(api, path)
    await asyncio.wait_for(model.entered.wait(), 4)
    c = app.state.container
    await c.jobs.close()
    row = await detail(api, path)
    assert row["status"] == "paused" and row["chunks"][0]["status"] == "pending"
    async with c.uow(write=True) as tx:
        await tx.documents.execute("UPDATE document_jobs SET status='running'")
        await tx.documents.execute("UPDATE document_chunks SET status='running'")
    await c.preferences.bootstrap()
    row = await detail(api, path)
    assert row["status"] == "paused" and row["chunks"][0]["status"] == "pending"


async def test_cancel_running(api, model):
    path = await upload(api)
    model.gate.clear()
    await start(api, path)
    await asyncio.wait_for(model.entered.wait(), 4)
    assert (await api.post(path + "/cancel", headers=headers())).status_code == 202
    assert (await events(api, path))[-1][1]["code"] == "E_SYSTEM_CANCELLED"
    assert all(c["status"] == "cancelled" for c in (await detail(api, path))["chunks"])


async def test_local_file_security(api, tmp_path):
    file = tmp_path / "doc.txt"
    file.write_text("Local body")
    link = tmp_path / "link.txt"
    bad = [
        "relative.txt",
        str(tmp_path / ".." / "doc.txt"),
        r"\\server\share\x.txt",
        r"\\?\C:\x.txt",
        r"\\.\NUL",
        str(tmp_path / "COM2.txt"),
        str(tmp_path),
    ]
    try:
        link.symlink_to(file)
        bad.append(str(link))
    except OSError:
        pass  # Creating symlinks requires Developer Mode on Windows.
    for name in bad:
        r = await api.post(D, headers=headers(), json={"local_path": name})
        assert r.status_code == 403, r.text
    r = await api.post(D, headers=headers(), json={"local_path": str(file.resolve())})
    assert r.status_code == 201, r.text
    assert file.read_text() == "Local body"
    assert (
        await api.post(D, headers=headers(), files={"file": ("x.pdf", b"text")})
    ).status_code == 415


def test_remote_local_forbidden(paths):
    remote = create_app(
        Config(mode="remote", remote_bearer="demo"), paths=paths, secrets=MemorySecretStore()
    )
    with TestClient(remote) as client:
        r = client.post(
            D,
            headers={"Authorization": "Bearer demo", "X-Request-Id": str(uuid4())},
            json={"local_path": str(paths.db)},
        )
        assert r.status_code == 403


@pytest.mark.parametrize("model", [(128000, 16384), (8192, 4096)], indirect=True)
async def test_science_pdf_context(api, model):
    # Opt-in read-only fixture; do not redistribute a user's paper in the test suite.
    if not os.environ.get("SCIENCE_PDF"):
        pytest.skip("Set SCIENCE_PDF to the local science.aed4177.pdf fixture")
    pdf = Path(os.environ["SCIENCE_PDF"])
    response = await api.post(D, headers=headers(), files={"file": (pdf.name, pdf.read_bytes())})
    assert response.status_code == 201
    path = D + "/" + response.json()["doc_id"]
    await start(api, path, full_context=True)
    stream = await events(api, path)
    assert stream[-1][0] == "done", stream[-1][1].get("code")
    row = await detail(api, path)
    assert row["status"] == "completed"
    profile = model.prompts[0].profile
    if profile.context_window == 128000:
        assert 1 <= row["total_chunks"] <= 3
    used = [estimate(req.system + req.messages[0].content) for req in model.prompts]
    assert max(used) + profile.max_tokens <= profile.context_window * 9 // 10
    print(profile.context_window, profile.max_tokens, row["total_chunks"], max(used))


async def test_real_pdf_response(api, app, model):
    if not app.state.container.fonts.typst_available:
        pytest.skip("Provision export tools before running PDF tests")
    from test_export_and_openapi import PAPER

    path = await upload(api, PAPER)
    await start(api, path)
    assert (await events(api, path))[-1][0] == "done"
    r = await api.post(
        path + "/export",
        headers=headers(),
        json={"format": "pdf", "include_language_tag": False, "style": {"paper": "letter"}},
    )
    assert r.status_code == 200, r.text[:128] if r.status_code != 200 else ""
    assert r.content.startswith(b"%PDF-") and int(r.headers["x-export-warning-count"]) == 1
    assert "filename*=" in r.headers["content-disposition"] and int(
        r.headers["content-length"]
    ) == len(r.content)
    async with app.state.container.jobs.export(path.split("/")[-1]):
        assert (await api.delete(path, headers=headers())).status_code == 409


async def test_gateway_cooldown_can_pause(api, app, samples):
    await setup(api, samples, stream=False)
    c = app.state.container
    entered = asyncio.Event()

    async def cooldown(delay):
        entered.set()
        await asyncio.Event().wait()

    c.limits.sleep = cooldown

    def handle(request):
        if "只判断文档" in request.content.decode():
            probe = json.dumps({"source": "en", "target": "zh", "uncertainty": None})
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {
                            "message": {"role": "assistant", "content": probe},
                            "finish_reason": "stop",
                        }
                    ]
                },
            )
        return httpx.Response(
            429, headers={"retry-after": "2"}, json={"error": {"code": "rate_limit"}}
        )

    app.state.mock = handle
    path = await upload(api, "Body.")
    await start(api, path, concurrency=5)
    await asyncio.wait_for(entered.wait(), 5)
    assert (await detail(api, path))["status"] == "waiting"
    assert c.jobs.active[path.rsplit("/", 1)[1]].gate.limit == 1
    await api.post(path + "/pause", headers=headers())
    stream = await events(api, path)
    assert stream[-1][1]["code"] == "E_SYSTEM_PAUSED"
    assert any(k == "warning" and p["code"] == "RATE_LIMIT_WAIT" for k, p in stream)
    assert (await detail(api, path))["chunks"][0]["status"] == "pending"


async def test_missing_glossary(api, model):
    r = await api.post(
        BASE + "/translate/text",
        headers=headers(),
        json={"query": "test", "glossary_ids": [str(uuid4())]},
    )
    assert r.status_code == 404 and r.json()["code"] == "E_SYSTEM_NOT_FOUND"
