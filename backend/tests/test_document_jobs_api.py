import asyncio
import json
import os
from pathlib import Path
from uuid import uuid4

import httpx
import pymupdf
import pytest
from conftest import BASE, headers
from fastapi.testclient import TestClient
from test_translate_api import P, setup

from app.core.config import Config
from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.chunking import estimate
from app.documents.ir import markdown
from app.llm.adapters.base import EMPTY_USAGE, ChatResult, finish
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
        self.thinking_limit = None
        self.truncated = []

    async def complete_chat(self, req):
        self.prompts.append(req)
        if "只判断文档" in req.system:
            self.probes += 1
            return ChatResult('{"source":"en","target":"zh","uncertainty":null}', EMPTY_USAGE)
        if (
            req.thinking_enabled
            and self.thinking_limit is not None
            and estimate(req.messages[0].content) > self.thinking_limit
        ):
            self.truncated.append(req)
            finish("length", {"stop"}, {"length"}, set())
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


async def test_canonical_bibliography_snapshot_done_and_export(api, model):
    path = await upload(
        api,
        "## Online content\n\n1. Lee (2020).\n2. Kim (2021).\n3. Park (2022).\n\n"
        "## Data availability\n\nBody.\n\n4. Yu (2023).\n\n**Acknowledgements**",
    )
    await start(api, path)
    stream = await events(api, path)
    assert stream[-1][0] == "done"
    row = await detail(api, path)
    export = await api.post(path + "/export", headers=headers(), json={"format": "markdown"})
    snapshot = row["snapshot"]
    assert export.content.decode() == snapshot == stream[-1][1]["final_text"]
    assert "## 参考文献\n\n1. Lee" in snapshot
    assert "3. Park (2022).\n4. Yu (2023).\n\n## Data availability" in snapshot
    assert snapshot.endswith("译文.\n\n**Acknowledgements**\n")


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


@pytest.mark.parametrize("model", [(8192, 4096)], indirect=True)
async def test_thinking_caption_overflow_keeps_figure(api, model):
    from test_pdf_modes import scanned

    caption = " ".join(
        f"Body {i} measures spin distribution in the complete sample." for i in range(36)
    )
    caption += " With $a_i + b_j$ conserved."
    complete = model.complete_chat

    async def vision(req):
        if req.messages[0].images:
            return ChatResult(
                "<!-- BODY_START -->\n# Title\n<!-- BODY_END -->\n"
                f"<!-- CAPTIONS_START -->\nFig. 1. {caption}\n<!-- CAPTIONS_END -->",
                EMPTY_USAGE,
            )
        return await complete(req)

    model.complete_chat = vision
    model.thinking_limit = 300
    response = await api.post(
        D, headers=headers(), files={"file": ("paper.pdf", scanned())}, data={"pdf_parser": "vlm"}
    )
    assert response.status_code == 201, response.text
    path = D + "/" + response.json()["doc_id"]
    await start(api, path, thinking_enabled=True)
    assert (await events(api, path))[-1][0] == "done"
    row = await detail(api, path)
    assert len(row["chunks"]) == 2 and row["status"] == "completed"
    (figure,) = row["pages"][0]["figures"]
    translated = caption.replace("Body", model.word)
    assert figure["translated_markdown"] == f"*Fig. 1. {translated}*"
    assert row["snapshot"].count(f"### Fig. 1\n\n{translated}") == 1
    assert len(model.truncated) >= 3
    assert all(req.chunk_id == row["chunks"][1]["chunk_id"] for req in model.truncated)
    assert all("$a_i" not in req.messages[0].content for req in model.prompts)


@pytest.mark.parametrize("model", [(8192, 4096)], indirect=True)
async def test_standard_mode_fallback_is_local_and_can_split_again(api, model):
    body = " ".join(f"Body {i}." for i in range(16))
    table = "| A | B |\n| --- | --- |\n| Body | $a_i$ |"
    path = await upload(api, f"{body}\n\n{table}\n\nLast.")
    complete = model.complete_chat
    calls = []

    async def limited(req):
        if req.chunk_id:
            raw = req.messages[0].content
            calls.append((raw, req.thinking_enabled))
            if raw != "Last." and (req.thinking_enabled or raw.count("Body") > 1):
                finish("length", {"stop"}, {"length"}, set())
        return await complete(req)

    model.complete_chat = limited
    await start(api, path, thinking_enabled=True, concurrency=1)
    stream = await events(api, path)
    assert stream[-1][0] == "done"
    row = await detail(api, path)
    assert body.replace("Body", model.word) in row["snapshot"]
    assert table.replace("Body", model.word) in row["snapshot"]
    assert calls[-1] == ("Last.", True)
    assert [raw.count("Body") for raw, thinking in calls if not thinking][:3] == [4, 2, 1]
    fallback = [w for w in row["warnings"] if "因深度思考输出超限" in w["message"]]
    assert [w["chunk_index"] for w in fallback] == [0, 1]


@pytest.mark.parametrize("model", [(8192, 4096)], indirect=True)
async def test_trim_learned_memory_before_dispatch(api, model, app):
    names = [f"Term{i:03d}" for i in range(130)]
    source = ", ".join(names)
    path = await upload(api, f"- {source}. Previous context.\n\n{source}.")
    complete = model.complete_chat

    async def teach(req):
        result = await complete(req)
        if req.chunk_id and req.messages[0].content.startswith("- "):
            return ChatResult(
                "- " + ", ".join(f"物理学术语（{name}）" for name in names) + ". Previous context.",
                EMPTY_USAGE,
            )
        return result

    model.complete_chat = teach
    await start(api, path, full_context=False)
    assert (await events(api, path))[-1][0] == "done"
    row = await detail(api, path)
    doc, _, _ = await app.state.container.jobs.load(row["doc_id"])
    assert len(doc["memory"]) == len(names)
    assert row["completed_chunks"] == 2 and len(model.prompts) == 3
    last = model.prompts[-1]
    assert "物理学术语" not in last.system and "Previous context." not in last.system
    assert estimate(last.system + last.messages[0].content) <= 8192 * 9 // 10 - 4096


@pytest.mark.parametrize("model", [(8192, 4096)], indirect=True)
async def test_resume_refreshes_profile_without_changing_route(api, model, samples, app):
    path = await upload(api, "Body")
    model.fail = True
    await start(api, path)
    assert (await events(api, path))[-1][0] == "error"
    before = model.prompts[-1]
    provider = samples[20]["body"]
    provider["models"][0].update(context_window=128000, max_tokens=16384)
    update = await api.put(P + "/" + before.route.provider_id, headers=headers(), json=provider)
    assert update.status_code == 200, update.text
    model.fail = False
    assert (await api.post(path + "/resume", headers=headers())).status_code == 202
    assert (await events(api, path))[-1][0] == "done"
    after = model.prompts[-1]
    assert after.route == before.route and after.chunk_id == before.chunk_id
    assert (after.profile.context_window, after.profile.max_tokens) == (128000, 16384)
    doc, _, _ = await app.state.container.jobs.load(path.split("/")[-1])
    assert doc["config"]["profile"] == after.profile.model_dump()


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


@pytest.mark.parametrize(
    "model,thinking",
    [((128000, 16384), False), ((8192, 4096), False), ((8192, 4096), True)],
    indirect=["model"],
)
async def test_science_pdf_context(api, model, app, thinking):
    # Opt-in read-only fixture; do not redistribute a user's paper in the test suite.
    if not os.environ.get("SCIENCE_PDF"):
        pytest.skip("Set SCIENCE_PDF to the local science.aed4177.pdf fixture")
    pdf = Path(os.environ["SCIENCE_PDF"])
    response = await api.post(D, headers=headers(), files={"file": (pdf.name, pdf.read_bytes())})
    assert response.status_code == 201
    path = D + "/" + response.json()["doc_id"]
    model.thinking_limit = 300
    await start(api, path, full_context=True, thinking_enabled=thinking)
    stream = await events(api, path)
    assert stream[-1][0] == "done", stream[-1][1].get("code")
    if thinking:
        assert any("Fig. " in req.messages[0].content for req in model.truncated)
    row = await detail(api, path)
    assert row["status"] == "completed"
    profile = model.prompts[0].profile
    _, rows, ir = await app.state.container.jobs.load(row["doc_id"])
    captions = [b for b in ir.blocks if b.kind == "caption"]
    assert [b.target for b in captions] == [f"Fig. {i}" for i in range(1, 5)]
    endings = ("200 nm.", "arbitrary units.", "fitted model.", "disorder realizations.")
    for b, ending in zip(captions, endings, strict=True):
        assert markdown(b).endswith(ending + "*")
        assert markdown(b).count(b.target + ".") == 1
    assert [(b.page, b.end_page) for b in ir.blocks if b.end_page] == [(2, 3), (4, 5)]
    assert any(
        b.kind == "paragraph" and markdown(b).startswith("Figure 2B plots") for b in ir.blocks
    )
    for b in ir.blocks:
        assert "Downloaded from" not in markdown(b)
        assert markdown(b) not in {"A", "B", "C", "D", "E", "F", "↑↑", "↑↓"}
    for c in rows:
        blocks = [ir.blocks[r["block_id"] - 1] for r in c["block_refs_json"]]
        assert len({b.page for b in blocks}) == 1
        assert len({b.kind == "caption" for b in blocks}) == 1
    assert [len(p["figures"]) for p in row["pages"]] == [1, 1, 1, 1, 0, 0]
    assert row["snapshot"] == stream[-1][1]["final_text"]
    prose, appendix = row["snapshot"].split("\n\n---\n\n## 图表说明\n\n")
    assert "【图注" not in row["snapshot"]
    assert [s for s in appendix.splitlines() if s.startswith("### ")] == [
        f"### Fig. {i}" for i in range(1, 5)
    ]
    for ending in endings:
        assert ending not in prose and ending in appendix
    if profile.context_window == 128000:
        assert row["total_chunks"] == 10  # Six pages of prose plus four independent captions.
    used = [estimate(req.system + req.messages[0].content) for req in model.prompts]
    assert max(used) + profile.max_tokens <= profile.context_window * 9 // 10
    print(profile.context_window, profile.max_tokens, row["total_chunks"], max(used))


async def test_page_sync_and_authenticated_png(api, app, model):
    with pymupdf.open() as pdf:
        page = pdf.new_page(width=360, height=480)
        page.insert_text((20, 50), "Body first sentence.")
        page.insert_text((20, 96), "Body crosses the")
        page.insert_text((20, 290), "Fig. 1. Separate caption.", fontsize=9)
        page = pdf.new_page(width=360, height=480)
        page.insert_text((20, 50), "page boundary.")
        page.insert_text((20, 96), "Body next paragraph.")
        page.insert_text((20, 160), "Figure 2: Another caption.", fontsize=9)
        page.insert_text((20, 250), "References", fontsize=16)
        page.insert_text((20, 285), "Smith et al.")
        source = pdf.tobytes()
    response = await api.post(D, headers=headers(), files={"file": ("pages.pdf", source)})
    assert response.status_code == 201, response.text
    overview = response.json()
    assert overview["page_count"] == 2 and overview["has_source_pdf"]
    uid = overview["doc_id"]
    path = D + "/" + uid
    folder = app.state.container.paths.workspace(uid)
    stored = folder / "source.pdf"
    assert stored.read_bytes() == source and not (stored.stat().st_mode & 0o222)
    assert not (folder / "upload").exists()
    pending = await detail(api, path)
    assert pending["pages"][1]["translated_markdown"] == ""
    assert pending["pages"][0]["figures"][0]["translated_markdown"] is None
    await start(api, path)
    stream = await events(api, path)
    assert stream[-1][0] == "done"
    row = await detail(api, path)
    first, second = row["pages"]
    assert first["cross_page_to_next"] and second["cross_page_from_prev"]
    assert not first["cross_page_from_prev"] and not second["cross_page_to_next"]
    bridge = "译文 crosses the page boundary."
    assert first["translated_markdown"] == "译文 first sentence.\n\n" + bridge
    assert second["translated_markdown"] == (
        bridge + "\n\n译文 next paragraph.\n\n## References\n\nSmith et al."
    )
    assert len(second["figures"]) == len(first["figures"]) == 1
    other = second["figures"][0]
    assert other["label"] == "Fig. 2" and other["status"] == "completed"
    assert other["translated_markdown"] == "*Figure 2: Another caption.*"
    caption = first["figures"][0]
    assert caption["label"] == "Fig. 1" and caption["status"] == "completed"
    assert (
        caption["source_markdown"]
        == caption["translated_markdown"]
        == "*Fig. 1. Separate caption.*"
    )
    assert row["snapshot"].count(bridge) == row["snapshot"].count("Separate caption.") == 1
    assert (
        row["snapshot"]
        == stream[-1][1]["final_text"]
        == (
            "【英语】\n\n译文 first sentence.\n\n" + bridge + "\n\n译文 next paragraph.\n\n"
            "## References\n\nSmith et al.\n\n---\n\n## 图表说明\n\n"
            "### Fig. 1\n\nSeparate caption.\n\n### Fig. 2\n\nAnother caption.\n"
        )
    )
    export = await api.post(path + "/export", headers=headers(), json={"format": "markdown"})
    assert export.content == row["snapshot"].encode()

    url = path + "/pages/1"
    h = {**headers(), "Accept": "image/png"}
    assert (await api.get(url, headers={"X-Request-Id": str(uuid4())})).status_code == 401
    assert (await api.get(url, headers={**h, "Accept": "application/json"})).status_code == 406
    image = await api.get(url + "?dpi=150", headers=h)
    assert image.status_code == 200, image.content[:180]
    assert image.headers["content-type"] == "image/png"
    assert image.headers["cache-control"] == "no-store"
    assert int(image.headers["content-length"]) == len(image.content)
    assert image.content.startswith(b"\x89PNG\r\n\x1a\n")
    pixmap = pymupdf.Pixmap(image.content)
    assert (pixmap.width, pixmap.height) == (750, 1000)
    assert (folder / "pages/p1_150.png").read_bytes() == image.content
    bearer = {"Authorization": "Bearer " + h["X-Session-Token"], "X-Request-Id": str(uuid4())}
    # Sidecar mode requires the session header; Bearer is for remote mode only.
    assert (await api.get(url, headers=bearer)).status_code == 401
    assert (await api.get(url, headers=headers())).content == image.content
    stored.rename(folder / "missing.pdf")
    assert (await api.get(url, headers=headers())).status_code == 404
    assert not (await detail(api, path))["has_source_pdf"]
    (folder / "missing.pdf").rename(stored)
    for dpi in (71, 241):
        assert (await api.get(f"{url}?dpi={dpi}", headers=h)).status_code == 422
    for number in (0, 3):
        missing = await api.get(f"{path}/pages/{number}", headers=h)
        assert missing.status_code == 404 and missing.json()["code"] == "E_SYSTEM_NOT_FOUND"
    native = await upload(api)
    assert not (await detail(api, native))["has_source_pdf"]
    assert (await api.get(native + "/pages/1", headers=h)).status_code == 404
    assert (await api.delete(path, headers=headers())).status_code == 204
    assert not folder.exists()
    assert (await api.get(url, headers=h)).status_code == 404 and not folder.exists()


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
