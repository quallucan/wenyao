"""Document control plane. One scheduling lock per document, no lock across model I/O."""

import asyncio
import json
import re
import shutil
import time
from collections import Counter, defaultdict
from contextlib import AsyncExitStack, asynccontextmanager
from dataclasses import replace
from uuid import uuid4

from pydantic import ValidationError

from app.api.schemas.common import Error, Route
from app.api.schemas.documents import (
    Chunk,
    DocumentPageView,
    FigureCaptionView,
    Resume,
    Retry,
    Start,
    Summary,
)
from app.api.schemas.preferences import Profile
from app.api.sse import parse_cursor
from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.chunking import Budget, chunk, estimate
from app.documents.ir import DocumentIR, markdown
from app.documents.pages import page_png, remove_workspace, store_source
from app.documents.parsers import identify, parse_isolated
from app.documents.parsers.vlm_ocr import parse_pdf_via_vlm_or_ocr
from app.export.markdown import MarkdownAssembler
from app.prompts.assembler import PromptAssembler, matched_terms

from .runner import FINISHED, Execution

ACTIVE = {"running", "waiting", "pausing"}


def check(condition):
    if not condition:
        raise AppError(E.E_SYSTEM_CONFLICT)


def summary(d):
    return {
        **{k: d[k] for k in Summary.model_fields if k in d},
        "progress_percent": round(100 * d["completed_chunks"] / d["total_chunks"], 2),
    }


def assembler(ir, d):
    label = d["detected_language_label"]
    return MarkdownAssembler(ir, f"【{label}】" if label else None)


def page_views(ir, chunks):
    if ir.format != "pdf" or not ir.page_count:
        return []
    pages = []
    figures = defaultdict(list)
    body = defaultdict(list)
    captions = {}
    render = MarkdownAssembler(ir, None)
    for row in render.join_captions(chunks):
        refs = row["block_refs_json"]
        first = ir.blocks[refs[0]["block_id"] - 1]
        if len(refs) == 1 and first.kind == "caption":
            captions[first.id] = row
        else:
            body[first.page].append(row)
    for block in ir.blocks:
        if block.id not in captions or not block.page:
            continue
        row = captions[block.id]
        figures[block.page].append(
            FigureCaptionView(
                label=render.labels[block.id],
                page=block.page,
                chunk_index=row["chunk_index"],
                source_markdown=row["source_markdown"],
                translated_markdown=row["translated_markdown"],
                status=row["status"],
            )
        )
    carry = None  # Empty string means a known but not yet translated continuation.
    for number in range(1, ir.page_count + 1):
        rows = body[number]
        text = render.assemble(rows, [], page_only=True).strip()
        following = None
        if rows and number < ir.page_count:
            last = rows[-1]
            block = ir.blocks[last["block_refs_json"][-1]["block_id"] - 1]
            if block.end_page == number + 1:
                following = ""
                if last["status"] in FINISHED and last["translated_markdown"]:
                    following = re.split(r"\r?\n[ \t]*\r?\n", text)[-1].strip()
        pages.append(
            DocumentPageView(
                page=number,
                figures=figures[number],
                translated_markdown="\n\n".join(filter(None, (carry, text))),
                cross_page_from_prev=carry is not None,
                cross_page_to_next=following is not None,
            )
        )
        carry = following
    return pages


def view(d, chunks, ir, run, detail):
    data = dict(
        **summary(d),
        page_count=ir.page_count,
        warnings=d["warnings"],
        sections=ir.sections(c["block_refs_json"] for c in chunks),
        protection=ir.stats(),
    )
    if detail:
        # A retry has no authority to retract a committed version while it runs.
        published = [
            dict(
                c,
                status=c["backup_json"]["status"],
                translated_markdown=c["backup_json"]["translated_markdown"],
            )
            if c["backup_json"]
            else c
            for c in chunks
        ]
        retry = bool(d["config"] and d["config"].get("retry_chunk_id"))
        data.update(
            pages=page_views(ir, published),
            chunks=[{k: c[k] for k in Chunk.model_fields} for c in chunks],
            error=d["error"],
            last_event_id=run.cursor if run else None,
            snapshot=assembler(ir, d).assemble(
                published, d["warnings"], prefix_only=d["status"] in ACTIVE and not retry
            ),
        )
    return data


class Jobs:
    def __init__(self, c):
        self.c = c
        self.now = c.preferences.now
        self.locks = defaultdict(asyncio.Lock)
        self.exports = Counter()
        self.active = {}
        self.history = defaultdict(set)
        self.parse_slots = asyncio.Semaphore(2)
        self.closed = False

    async def cleanup(self):
        for folder in self.c.paths.workspaces.iterdir():
            if not folder.is_dir() or folder.is_symlink() or folder.is_junction():
                continue
            if not self.exports[folder.name]:
                for stage in folder.glob("export-*"):
                    await asyncio.to_thread(shutil.rmtree, stage, True)
            file = folder / "upload"
            if file.is_file() and time.time() - file.stat().st_mtime >= 86400:
                file.unlink(missing_ok=True)

    async def import_document(self, name, source, pdf_parser=None, parser_route=None):
        uid = str(uuid4())
        settings = await self.c.preferences.settings()
        mode = pdf_parser or settings.pdf_parser
        async with self.parse_slots:
            if mode == "local_text" or identify(name, source).fmt != "pdf":
                ir, warnings = await parse_isolated(name, source)
            else:
                async with self.c.preferences.lease_provider(
                    parser_route.provider_id if parser_route else None,
                    task_type=mode,
                    model_id=parser_route.model_id if parser_route else None,
                ) as lease:
                    ir, warnings = await parse_pdf_via_vlm_or_ocr(
                        source, name, mode, lease, self.c.gateway
                    )
            rows = await asyncio.to_thread(
                chunk, ir, Budget(chunk_tokens=settings.chunk_tokens, context_window=128 << 20)
            )
        folder = self.c.paths.workspace(uid)
        try:
            if ir.format == "pdf":
                await asyncio.to_thread(store_source, folder, source)
            if not settings.purge_upload:
                await asyncio.to_thread((folder / "upload").write_bytes, source)
            async with self.c.uow(write=True) as tx:
                await tx.documents.create(uid, name, ir, rows, warnings, self.now())
        except BaseException:
            remove_workspace(folder)
            raise
        return await self.detail(uid, False)

    async def page(self, query):
        async with self.c.uow() as tx:
            rows, total = await tx.documents.page(
                query.model_dump().get("status"), query.offset, query.limit
            )
        return {
            "items": [summary(d) for d in rows],
            "total": total,
            "offset": query.offset,
            "limit": query.limit,
        }

    async def load(self, uid):
        async with self.c.uow() as tx:
            d, chunks = await tx.documents.load(uid)
        try:
            ir = DocumentIR.model_validate_json(d.pop("ir_json"))
        except ValidationError:
            raise AppError(E.E_DOC_PARSE_FAILED) from None
        check(
            ir.file_hash == d["file_hash"]
            and len(chunks) == d["total_chunks"]
            and all(c["chunk_index"] == i for i, c in enumerate(chunks))
        )
        return d, chunks, ir

    async def detail(self, uid, detail=True):
        async with self.locks[uid]:
            d, chunks, ir = await self.load(uid)
            result = view(d, chunks, ir, self.c.sse.runs.get(d["run_id"]), detail)
            result["has_source_pdf"] = (
                ir.format == "pdf" and (self.c.paths.workspace(uid) / "source.pdf").is_file()
            )
            return result

    async def render_page(self, uid, number, dpi):
        async with self.locks[uid]:
            async with self.c.uow() as tx:
                row = await tx.documents.one(
                    "SELECT json_extract(ir_json, '$.page_count') AS pages FROM document_jobs "
                    "WHERE id=? AND file_format='pdf'",
                    (uid,),
                )
            if not 1 <= number <= (row["pages"] or 0):
                raise AppError(E.E_SYSTEM_NOT_FOUND)
            async with self.parse_slots:
                return await page_png(self.c.paths.workspace(uid), number, dpi)

    async def stream(self, uid, requested, last):
        if last is not None:
            parse_cursor(last)
        async with self.locks[uid]:
            async with self.c.uow() as tx:
                rid = (
                    await tx.documents.one("SELECT run_id FROM document_jobs WHERE id=?", (uid,))
                )["run_id"]
            check(rid and requested in (None, rid) and (last is None or last.startswith(rid + ":")))
            return (await self.c.sse.get(rid).subscribe(last)).response()

    async def configure(self, start, lease, profile, ir):
        settings = lease.settings
        terms = []
        async with self.c.uow() as tx:
            for gid in start.glossary_ids:
                rows = await tx.glossaries.all(gid)
                if not rows:
                    raise AppError(E.E_SYSTEM_NOT_FOUND)
                terms.extend(rows[0]["terms"])
        cfg = {
            "version": 1,
            "start": start.model_dump(),
            "route": lease.route.model_dump(),
            "profile": profile.model_dump(),
            "prompt_version": PromptAssembler.version,
            "terms": terms,
            "mode": start.translation_mode or settings.translation_mode,
            "strictness": settings.strictness,
            "custom_prompt": settings.custom_prompt,
            "source": start.source_language,
            "target": start.target_language,
            "retry_chunk_id": None,
            "previous_status": None,
        }
        assemble = PromptAssembler().for_adapter(lease.provider.adapter_type)
        prompt = assemble(
            "document",
            "",
            mode=cfg["mode"],
            # Translation follows the language probe: reserve the explicit L3/L5/L6
            # instructions even when Start did not supply language names.
            source="en" if cfg["source"] == "auto" else cfg["source"],
            target="zh" if cfg["target"] == "auto" else cfg["target"],
            section_path=[""],
            strictness=cfg["strictness"],
        )
        custom = cfg["custom_prompt"] if cfg["mode"] == "custom" else ""
        hits = matched_terms("\n".join(map(markdown, ir.blocks)), terms) if terms else []
        chunk_tokens = settings.chunk_tokens
        if lease.provider.adapter_type == "llama_cpp_local":
            chunk_tokens = min(chunk_tokens, 1200)
        budget = Budget(
            chunk_tokens,
            profile.context_window,
            profile.max_tokens,
            estimate(prompt.system) + estimate(custom) + 48,  # Optional marker retry.
            estimate(json.dumps(hits, ensure_ascii=False)),
            min(512, profile.context_window // 20),
            full_context=start.full_context,
            thinking_enabled=start.thinking_enabled,
        )
        try:
            rows = await asyncio.to_thread(chunk, ir, budget)
        except AppError as exc:
            if exc.code != E.E_LLM_CONTEXT_OVERFLOW:
                raise
            # Optional document-wide reservations may not even apply to this slice.
            # Retry planning with core overhead; the runner budgets each actual prompt.
            core = replace(
                budget,
                prompt_overhead=estimate(prompt.system),
                glossary_tokens=0,
                context_tokens=0,
            )
            rows = await asyncio.to_thread(chunk, ir, core)
        return cfg, rows

    async def start(self, uid, rid, body, chunk_id=None):
        async with self.locks[uid], AsyncExitStack() as stack:
            check(
                not self.closed
                and not self.c.shutdown.is_set()
                and uid not in self.active
                and not self.exports[uid]
            )
            d, chunks, ir = await self.load(uid)
            state = d["status"]
            cfg = d["config"]
            retry = None
            if isinstance(body, Retry):
                check(state in ("completed", "paused", "failed"))
                retry = next((c for c in chunks if c["chunk_id"] == chunk_id), None)
                if retry is None:
                    raise AppError(E.E_SYSTEM_NOT_FOUND)
                check(retry["status"] in FINISHED | {"failed"})
            elif isinstance(body, Start):
                # Normalize defaults on jobs saved before optional request flags existed.
                check(
                    state == "ready"
                    or state == "paused"
                    and body == Start.model_validate(cfg["start"])
                )
            else:
                check(state in ("paused", "failed"))
            route = body.model_override
            if cfg and (not route or isinstance(body, Start)):
                route = Route.model_validate(cfg["route"])
            lease = await stack.enter_async_context(
                self.c.preferences.lease_provider(
                    route.provider_id if route else None,
                    task_type="document",
                    model_id=route.model_id if route else None,
                )
            )
            if not lease.provider.is_local and not lease.credentials.api_key:
                raise AppError(E.E_AUTH_API_KEY_MISSING)
            profile = next(p for p in lease.provider.models if p.model_id == lease.route.model_id)
            if state == "ready":
                cfg, chunks = await self.configure(body, lease, profile, ir)
                for c in chunks:
                    c.update(
                        status="pending",
                        retry_count=0,
                        translated_markdown=None,
                        error_code=None,
                        usage_json=None,
                        backup_json=None,
                    )
                d.update(config=cfg, total_chunks=len(chunks), target_language=body.target_language)
            else:
                check(
                    cfg["version"] == 1
                    and cfg["prompt_version"] == PromptAssembler.version
                    and sum(c["status"] in FINISHED for c in chunks) == d["completed_chunks"]
                )
                if isinstance(body, Resume):
                    cfg["profile"] = profile.model_dump()
                    if body.model_override:
                        cfg["route"] = lease.route.model_dump()
                elif not retry or not body.model_override:
                    profile = Profile.model_validate(cfg["profile"])
            if retry:
                retry["backup_json"] = {
                    "status": retry["status"],
                    "translated_markdown": retry["translated_markdown"],
                    "usage": retry["usage_json"],
                    "error_code": retry["error_code"],
                }
                retry["retry_count"] += 1
            cfg.update(retry_chunk_id=chunk_id, previous_status=state if retry else None)
            # Omission inherits the saved option. A single-chunk retry is run-local.
            thinking = cfg["start"].get("thinking_enabled", False)
            if "thinking_enabled" in body.model_fields_set:
                thinking = body.thinking_enabled
                if not retry:
                    cfg["start"]["thinking_enabled"] = thinking
            if not retry and body.concurrency:
                cfg["start"]["concurrency"] = body.concurrency
            concurrency = cfg["start"]["concurrency"] or lease.settings.doc_concurrency
            if lease.provider.adapter_type == "llama_cpp_local":
                concurrency = 1
            old = d["run_id"]
            d.update(status="running", run_id=rid, error=None)
            run = self.c.sse.create(rid)
            try:
                execution = Execution(
                    self,
                    d,
                    chunks,
                    ir,
                    lease,
                    profile,
                    run,
                    concurrency,
                    retry,
                    getattr(body, "extra_prompt", None),
                    thinking_enabled=thinking,
                )
                async with self.c.uow(write=True) as tx:
                    if state == "ready":
                        await tx.documents.replace(uid, chunks, self.now())
                    await tx.documents.save_job(d, old, self.now())
                    if retry:
                        await tx.documents.save_chunk(retry, d, self.now())
            except BaseException:
                self.c.sse.remove(rid)
                raise
            self.active[uid] = execution
            self.history[uid].add(rid)
            execution.task = asyncio.create_task(execution.drive(stack.pop_all()))
            return {"doc_id": uid, "run_id": rid, "status": "running"}

    async def control(self, uid, cancel=False):
        async with self.locks[uid]:
            job = self.active.get(uid)
            if job:
                d = job.doc
                check(d["status"] in ("running", "waiting") or cancel and d["status"] == "pausing")
                if cancel:
                    job.stop("cancelled")
                else:
                    await job.transition("pausing")
                    job.stop("paused")
            else:
                d, _chunks, _ = await self.load(uid)
                check(cancel and d["status"] in ("paused", "cancelled"))
                if d["status"] == "paused":
                    d["status"] = "cancelled"
                    d["error"] = Error.from_exception(
                        AppError(E.E_SYSTEM_CANCELLED), d["run_id"]
                    ).model_dump(mode="json")
                    async with self.c.uow(write=True) as tx:
                        await tx.documents.save_job(d, d["run_id"], self.now())
                        await tx.documents.execute(
                            "UPDATE document_chunks SET status='cancelled',updated_at=? WHERE doc_id=? AND status NOT IN ('completed','preserved')",
                            (self.now(), uid),
                        )
            result = {
                "doc_id": uid,
                "run_id": d["run_id"],
                "status": "cancelled" if cancel else "pausing",
            }
        if cancel and job:
            await asyncio.shield(job.task)
        return result

    @asynccontextmanager
    async def export(self, uid):
        async with self.locks[uid]:
            d, chunks, ir = await self.load(uid)
            check(d["status"] == "completed")
            self.exports[uid] += 1
        try:
            a = assembler(ir, d)
            yield d, ir, a, a.assemble(chunks, d["warnings"]), chunks
        finally:
            self.exports[uid] -= 1

    async def delete(self, uid):
        async with self.locks[uid]:
            check(uid not in self.active and not self.exports[uid])
            async with self.c.uow(write=True) as tx:
                d = await tx.documents.one("SELECT status FROM document_jobs WHERE id=?", (uid,))
                check(d["status"] not in ACTIVE)
                await asyncio.to_thread(remove_workspace, self.c.paths.workspace(uid))
                await tx.documents.execute("DELETE FROM document_jobs WHERE id=?", (uid,))
            for rid in self.history.pop(uid, ()):
                self.c.sse.remove(rid)
            self.exports.pop(uid, None)

    async def close(self):
        self.closed = True
        jobs = list(self.active.values())
        for job in jobs:
            async with self.locks[job.uid]:
                job.stop("shutdown")
        await asyncio.gather(*(j.task for j in jobs), return_exceptions=True)
