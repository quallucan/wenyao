"""One run owns the provider lease and the right to commit its own generation."""

import asyncio
import logging
import re
from contextlib import asynccontextmanager

from pydantic import ValidationError

from app.api.schemas.common import Done, Error, Usage
from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.core.types import DTO, Name
from app.documents.chunking import (
    bisect_refs,
    chains,
    context,
    estimate,
    join_continuation,
    memory,
    visible_text,
)
from app.documents.protection import protect
from app.export.markdown import TAG, MarkdownAssembler
from app.llm.adapters.base import EMPTY_USAGE, ChatRequest
from app.prompts.assembler import PromptAssembler
from app.prompts.sanitizer import StreamingFormatSanitizer

FINISHED = {"completed", "preserved"}


def combined_usage(items):
    usage = {}
    for field in Usage.model_fields:
        values = [getattr(item, field) for item in items]
        usage[field] = sum(values) if values and None not in values else None
    return Usage(**usage)


class InputOverflow(AppError):
    """No upstream request was made; changing reasoning mode cannot help."""


class Probe(DTO):
    source: Name
    target: Name
    uncertainty: str | None


class Adaptive:
    def __init__(self, cap):
        self.cap = self.limit = cap
        self.slots = asyncio.Semaphore(cap)
        self.active = self.streak = 0
        self.changed = asyncio.Condition()

    def throttle(self):
        self.limit = 1
        self.streak = 0

    def success(self):
        self.streak += 1
        if self.streak >= 5:
            self.streak = 0
            self.limit = min(self.cap, self.limit + 1)

    @asynccontextmanager
    async def acquire(self):
        async with self.slots:
            async with self.changed:
                await self.changed.wait_for(lambda: self.active < self.limit)
                self.active += 1
            try:
                yield
            finally:
                async with self.changed:
                    self.active -= 1
                    self.changed.notify_all()


class Execution:
    def __init__(
        self,
        jobs,
        doc,
        chunks,
        ir,
        lease,
        profile,
        run,
        cap,
        retry,
        extra,
        *,
        thinking_enabled: bool = False,
    ):
        self.jobs = jobs
        self.c = jobs.c
        self.uid = doc["doc_id"]
        self.lock = jobs.locks[self.uid]
        self.doc = doc
        self.cfg = doc["config"]
        self.ir = ir
        self.chunks = chunks
        self.lease = lease
        self.profile = profile
        self.run = run
        self.rid = run.run_id
        self.retry = retry
        self.extra = extra
        self.thinking_enabled = thinking_enabled
        self.gate = Adaptive(cap)
        self.started = self.c.clock.monotonic()
        self.stop_reason = None
        self.waiting = set()
        self.calls = set()
        self.next = 0
        self.new = set()
        self.broken = None
        self.usage = []
        self.build_prompt = PromptAssembler().for_adapter(lease.provider.adapter_type)

    def stop(self, reason):
        if self.stop_reason != "cancelled":
            self.stop_reason = reason
        for call in self.waiting if reason == "paused" else self.calls:
            call.cancel()

    async def persist(self, *chunks):
        now = self.jobs.now()
        async with self.c.uow(write=True) as tx:
            await tx.documents.save_job(self.doc, self.rid, now)
            for c in chunks:
                await tx.documents.save_chunk(c, self.doc, now)

    async def transition(self, state):
        self.doc["status"] = state
        await self.persist()

    async def status(self, c):
        done = self.doc["completed_chunks"]
        await self.run.publish(
            "chunk_status",
            {
                "doc_id": self.uid,
                "chunk_id": c["chunk_id"],
                "chunk_index": c["chunk_index"],
                "status": c["status"],
                "progress_percent": round(done * 100 / len(self.chunks), 2),
                "completed_chunks": done,
                "total_chunks": len(self.chunks),
            },
        )

    async def warn(self, warning):
        if warning not in self.doc["warnings"]:
            self.doc["warnings"].append(warning)
        await self.run.publish("warning", warning)

    @property
    def budget_in(self):
        return self.profile.context_window * 9 // 10 - self.profile.max_tokens

    async def request(self, prompt, c=None, *, thinking: bool | None = None):
        if self.stop_reason:
            raise asyncio.CancelledError
        if estimate(prompt.system + "".join(m.content for m in prompt.messages)) > self.budget_in:
            raise InputOverflow(E.E_LLM_CONTEXT_OVERFLOW)
        req = ChatRequest(
            route=self.lease.route,
            profile=self.profile,
            system=prompt.system,
            messages=prompt.messages,
            request_id=self.rid,
            task_type="document",
            chunk_id=c["chunk_id"] if c else None,
            stream=False,
            thinking_enabled=self.thinking_enabled if thinking is None else thinking,
        )

        async def notify(warning):
            task = asyncio.current_task()
            async with self.lock:
                if self.stop_reason:
                    raise asyncio.CancelledError
                self.waiting.add(task)
                self.doc["status"] = "waiting"
                if c:
                    c["status"] = "waiting"
                await self.persist(*([c] if c else []))
                if c:
                    await self.status(c)
                await self.warn(warning.model_dump(mode="json"))

        async def attempt(adapter):
            task = asyncio.current_task()
            if task in self.waiting:
                async with self.lock:
                    self.waiting.discard(task)
                    if self.stop_reason:
                        raise asyncio.CancelledError
                    if not self.waiting:
                        self.doc["status"] = "running"
                    if c:
                        c["status"] = "running"
                    await self.persist(*([c] if c else []))
                    if c:
                        await self.status(c)
            try:
                response = await adapter.complete_chat(req)
            except AppError as exc:
                self.gate.streak = 0
                if exc.code == E.E_LLM_RATE_LIMITED:
                    self.gate.throttle()
                raise
            self.gate.success()
            return response

        call = asyncio.create_task(self.c.gateway.execute(self.lease, attempt, notify=notify))
        self.calls.add(call)
        try:
            result = await call
            self.usage.append(result.usage)
            return result
        finally:
            self.calls.discard(call)
            self.waiting.discard(call)

    def label(self, source, target):
        def language(s):
            return next(
                (
                    x.name_zh
                    for x in self.c.catalog.items
                    if s.casefold()
                    in (x.code.casefold(), x.name_en.casefold(), x.name_zh.casefold())
                ),
                s,
            )

        a, b = language(source), language(target)
        if a == "中文" or source.lower().startswith("zh-"):
            return b
        if b == "中文" or target.lower().startswith("zh-"):
            return a
        return a + " -> " + b

    async def probe(self):
        cfg = self.cfg
        sample = ""
        for c in self.chunks:
            p = protect(self.ir, c["block_refs_json"])
            if not p.pure:
                sample = p.masked[:1000]
                break
        if not sample:
            # No source text to disclose. A document consisting solely of protected
            # objects still needs a direction label; ask only about the requested route.
            sample = "（仅含保护对象，无可译正文）"
        hint, warnings = await self.c.detectors.detect(
            sample, "document", self.lease.settings, cfg["source"], self.lease.revision
        )
        for warning in warnings:
            await self.warn(warning.model_dump(mode="json"))
        prompt = self.build_prompt(
            "document", sample, source=cfg["source"], target=cfg["target"], hint=hint, probe=True
        )
        result = await self.request(prompt)
        try:
            p = Probe.model_validate_json(result.text)
            if any(v.casefold() == "auto" or "【" in v or "】" in v for v in (p.source, p.target)):
                raise ValueError()
        except (ValueError, ValidationError):
            raise AppError(E.E_LLM_PROTOCOL_ERROR) from None
        async with self.lock:
            if self.stop_reason in ("cancelled", "shutdown"):
                return
            target = cfg["target"] if cfg["target"] != "auto" else p.target
            cfg.update(source=p.source, target=target)
            self.doc.update(
                target_language=target, detected_language_label=self.label(p.source, target)
            )
            if p.uncertainty:
                await self.warn({"code": "LANGUAGE_UNCERTAIN", "message": p.uncertainty})
            await self.persist()

    async def translate(self, c, previous):
        refs = c["block_refs_json"]
        p = protect(self.ir, refs)
        compact = p.matches_mapping(c["protected_placeholders_json"])
        if not compact:
            # Jobs saved before compact inline masking must retain their original IDs.
            p = protect(self.ir, refs, compact=False)
            if not p.matches_mapping(c["protected_placeholders_json"]):
                raise AppError(E.E_DOC_PARSE_FAILED)
        if p.source != c["source_markdown"]:
            raise AppError(E.E_DOC_PARSE_FAILED)
        return await self.translate_slice(c, previous, refs, p, compact, 0)

    async def translate_slice(
        self, c, previous, refs, p, compact, depth, *, thinking: bool | None = None
    ):
        if p.pure:
            return p.source, "completed", EMPTY_USAGE, []
        if thinking is None:
            thinking = self.thinking_enabled
        b = self.ir.blocks[refs[0]["block_id"] - 1]
        try:
            result = await self.attempt_slice(c, previous, p, b, thinking=thinking)
        except AppError as exc:
            if exc.code != E.E_LLM_CONTEXT_OVERFLOW:
                raise
            halves = bisect_refs(self.ir, refs) if depth < 4 else None
            if thinking and not isinstance(exc, InputOverflow) and (not halves or depth >= 2):
                # Only this slice changes mode. Standard mode can still split further.
                result = await self.translate_slice(
                    c, previous, refs, p, compact, depth, thinking=False
                )
                if result[1] == "completed":
                    result[3].append(
                        {
                            "code": "FORMAT_DEVIATION",
                            "message": self.location(c, b)
                            + "因深度思考输出超限，已自动以标准模式完成翻译。",
                            "chunk_index": c["chunk_index"],
                        }
                    )
                return result
            if not halves:
                raise
        else:
            if result[1] == "completed":
                return result
            # Marker failures should not isolate a marker from its own clause.
            halves = bisect_refs(self.ir, refs, allow_clauses=False) if depth < 4 else None
            if not halves:
                if self.retry:
                    raise AppError(E.E_LLM_PROTOCOL_ERROR)
                return result
        # Only the parent is persisted/published, after both halves succeed.
        left, right = [
            await self.translate_slice(
                c,
                previous,
                half,
                protect(self.ir, half, compact=compact),
                compact,
                depth + 1,
                thinking=thinking,
            )
            for half in halves
        ]
        if len(refs) > 1:
            text = left[0] + "\n\n" + right[0]
        elif b.kind == "list":
            text = left[0] + "\n" + right[0]
        else:
            offset = refs[0]["start"]
            gap = p.source[halves[0][0]["end"] - offset : halves[1][0]["start"] - offset]
            text = join_continuation(left[0], right[0], newline="\n" in gap)
        return (
            text,
            "preserved" if "preserved" in (left[1], right[1]) else "completed",
            combined_usage([left[2], right[2]]),
            left[3] + [w for w in right[3] if w not in left[3]],
        )

    def location(self, c, b):
        location = f"第 {c['chunk_index'] + 1} 块"
        if b.kind == "caption":
            location = f"图注 {self.assembler.labels[b.id]}，" + location
        if b.page:
            location = f"第 {b.page} 页，" + location
        if b.section_path:
            location += "（" + " > ".join(b.section_path) + "）"
        return location

    def slice_prompt(self, p, b, previous_sentences, preference):
        cfg = self.cfg
        # Match against the same masked text as the assembler, never the hidden spans.
        optional = {
            "memory": [t for t in self.doc["memory"] if t["source"] in p.masked],
            "previous_sentences": previous_sentences,
            "terms": [t for t in cfg["terms"] if t["source"] in p.masked],
            "extra": cfg["custom_prompt"],
            "retry_prompt": preference,
        }
        # Keep the protected IDs in L6 even if the redundant retry list cannot fit.
        for drop in (None, "previous_sentences", "memory", "terms", "extra", "retry_prompt"):
            if drop:
                if not optional[drop]:
                    continue
                del optional[drop]
            prompt = self.build_prompt(
                "document",
                p.masked,
                mode=cfg["mode"],
                strictness=cfg["strictness"],
                source=cfg["source"],
                target=cfg["target"],
                section_path=b.section_path,
                protected_ids=p.ids,
                **optional,
            )
            if estimate(prompt.system + prompt.user.content) <= self.budget_in:
                break
        return prompt

    async def attempt_slice(self, c, previous, p, b, *, thinking: bool | None = None):
        i = c["chunk_index"]
        location = self.location(c, b)
        previous_sentences = context(previous)
        while previous_sentences and estimate(" ".join(previous_sentences)) > min(
            512, self.profile.context_window // 20
        ):
            previous_sentences.pop(0)
        for attempt in range(2):
            preference = self.extra or ""
            if attempt:
                preference += (
                    " 按以下清单逐个完整复制原标记，保持数量、次序和单元格不变：" + ", ".join(p.ids)
                )
            prompt = self.slice_prompt(p, b, previous_sentences, preference)
            result = await self.request(prompt, c, thinking=thinking)
            guard = StreamingFormatSanitizer()
            text = guard.feed(result.text) + guard.finish()
            text = TAG.sub("", text.replace("\r\n", "\n").rstrip("\n"))
            issues = [dict(w.model_dump(mode="json"), chunk_index=i) for w in guard.warnings]
            if note := re.search(r"\n+注：(.+)$", text, re.DOTALL):
                issues.append(
                    {
                        "code": "LANGUAGE_UNCERTAIN",
                        "message": location + "：" + note[1],
                        "chunk_index": i,
                    }
                )
                text = text[: note.start()]
            if (restored := p.restore(text)) is not None:
                return restored, "completed", result.usage, issues
            if not attempt:
                async with self.lock:
                    c["retry_count"] += 1
                    await self.warn(
                        {
                            "code": "PLACEHOLDER_RETRY",
                            "message": location + "保护标记校验失败，强化重试。",
                            "chunk_index": i,
                        }
                    )
                    await self.persist(c)
        return (
            p.source,
            "preserved",
            result.usage,
            [
                {
                    "code": "ORIGINAL_PRESERVED",
                    "message": location + "保护标记或结构校验失败，保留原文。",
                    "chunk_index": i,
                }
            ],
        )

    async def commit(self, c, result):
        if self.stop_reason in ("cancelled", "shutdown", "failed"):
            return
        text, status, usage, issues = result
        i = c["chunk_index"]
        updated = dict(
            c,
            status=status,
            translated_markdown=text,
            error_code=None,
            usage_json=usage.model_dump(),
            backup_json=None,
        )
        rows = self.chunks.copy()
        rows[i] = updated
        complete = all(row["status"] in FINISHED for row in rows)
        if self.retry or complete:
            learned, conflicts = memory(rows, self.cfg["terms"])
        else:
            # Only newly contiguous rows can contribute terms. Future sections may
            # finish first; a final linear scan catches conflicting concurrent pairs.
            learned, conflicts = memory(rows[self.next :], self.cfg["terms"], self.doc["memory"])
        warnings = [
            w
            for w in self.doc["warnings"]
            if not (
                w.get("chunk_index") == i
                and w["code"] in ("ORIGINAL_PRESERVED", "LANGUAGE_UNCERTAIN")
            )
        ]
        if complete:
            warnings = [w for w in warnings if not w["message"].endswith("译法不一致。")]
            issues += conflicts
        proposed = dict(
            self.doc,
            memory=learned,
            warnings=warnings + issues,
            completed_chunks=sum(row["status"] in FINISHED for row in rows),
        )
        async with self.c.uow(write=True) as tx:
            await tx.documents.save_job(proposed, self.rid, self.jobs.now())
            await tx.documents.save_chunk(updated, proposed, self.jobs.now())
        self.doc.update(proposed)
        c.update(updated)
        await self.status(c)
        for w in issues:
            await self.run.publish("warning", w)
        self.new.add(i)
        if self.retry:
            self.next = i
        while self.next < len(self.chunks) and self.chunks[self.next]["status"] in FINISHED:
            index = self.next
            self.next += 1
            if index in self.new:
                self.new.remove(index)
                row = self.chunks[index]
                if index != i:
                    async with self.c.uow() as tx:
                        row = dict(
                            row,
                            **await tx.documents.one(
                                "SELECT translated_markdown FROM document_chunks WHERE doc_id=? AND chunk_index=?",
                                (self.uid, index),
                            ),
                        )
                fragment = self.assembler.fragment(row, self.chunks[index - 1] if index else None)
                if fragment:
                    await self.run.publish("delta", {"text": fragment, "chunk_index": index})

    async def chain(self, group):
        for offset, index in enumerate(group):
            c = self.chunks[index]
            if c["status"] in FINISHED and not self.retry:
                continue
            async with self.gate.acquire():
                async with self.lock:
                    if self.stop_reason:
                        return
                    c.update(status="running", error_code=None)
                    await self.persist(c)
                    await self.status(c)
                previous = visible_text(self.chunks[index - 1]) if offset else None
                try:
                    result = await self.translate(c, previous)
                    async with self.lock:
                        await self.commit(c, result)
                except asyncio.CancelledError:
                    if self.stop_reason:
                        return
                    raise
                except Exception:
                    if not self.broken:
                        self.broken = c
                        self.stop("failed")
                    raise

    async def work(self):
        await self.run.publish(
            "meta",
            dict(
                request_id=self.rid,
                task_type="document",
                **self.lease.route.model_dump(),
                resolved_target_language=self.cfg["target"],
                source_language_hint=None if self.cfg["source"] == "auto" else self.cfg["source"],
                translation_mode=self.cfg["mode"],
            ),
        )
        if not self.doc["detected_language_label"] and not self.stop_reason:
            await self.probe()
        # A pause can beat initial dispatch on an already-completed retry.
        # In this case finish() still publishes the original committed snapshot.
        label = self.doc["detected_language_label"]
        self.assembler = MarkdownAssembler(self.ir, f"【{label}】" if label else None)
        if self.stop_reason:
            return
        groups = [[self.retry["chunk_index"]]] if self.retry else chains(self.chunks, self.ir)
        tasks = [asyncio.create_task(self.chain(group)) for group in groups]
        try:
            await asyncio.gather(*tasks)
        except BaseException:
            self.stop("failed")
            await asyncio.gather(*tasks, return_exceptions=True)
            raise

    async def finish(self, error):
        changed = []
        for c in self.chunks:
            if backup := c["backup_json"]:
                c.update(
                    status=backup["status"],
                    translated_markdown=backup["translated_markdown"],
                    usage_json=backup["usage"],
                    error_code=backup["error_code"],
                    backup_json=None,
                )
            elif c["status"] in FINISHED:
                continue
            elif self.stop_reason == "cancelled":
                c["status"] = "cancelled"
            elif c is self.broken and error:
                c.update(status="failed", error_code=error.code)
            elif c["status"] in ("running", "waiting"):
                c["status"] = "pending"
            else:
                continue
            changed.append(c)
        total = sum(c["status"] in FINISHED for c in self.chunks)
        if self.stop_reason == "cancelled":
            status = "cancelled"
            error = AppError(E.E_SYSTEM_CANCELLED)
        elif self.stop_reason == "shutdown":
            status = "paused"
            error = AppError(E.E_SYSTEM_PAUSED)
        elif error:
            status = self.cfg["previous_status"] if self.retry else "failed"
        elif total == len(self.chunks):
            status = "completed"
        else:
            status = self.cfg["previous_status"] if self.retry else "paused"
            error = AppError(E.E_SYSTEM_PAUSED if status == "paused" else E.E_SYSTEM_CONFLICT)
        self.cfg.update(retry_chunk_id=None, previous_status=None)
        terminal = Error.from_exception(error, self.rid) if error else None
        self.doc.update(
            status=status,
            completed_chunks=total,
            error=terminal.model_dump(mode="json") if terminal else None,
        )
        await self.persist(*changed)
        for c in changed:
            await self.status(c)
        if terminal:
            await self.run.publish("error", terminal)
        else:
            await self.run.publish(
                "done",
                Done(
                    request_id=self.rid,
                    final_text=self.assembler.assemble(self.chunks, self.doc["warnings"]),
                    detected_language_label=self.doc["detected_language_label"],
                    usage=combined_usage(self.usage),
                    latency_ms=max(0, int((self.c.clock.monotonic() - self.started) * 1000)),
                    history_id=None,
                    warnings=self.doc["warnings"],
                ),
            )

    async def drive(self, resources):
        async with resources:
            error = None
            try:
                await self.work()
            except asyncio.CancelledError:
                if not self.stop_reason:
                    self.stop_reason = "shutdown"
            except AppError as exc:
                error = exc
            except Exception:  # noqa: BLE001 - never propagate document data to a task traceback
                logging.getLogger(__name__).error(
                    "document run failed", extra={"request_id": self.rid}
                )
                error = AppError(E.E_SYSTEM_INTERNAL_ERROR)
            async with self.lock:
                try:
                    await self.finish(error)
                except AppError as exc:
                    if not self.run.terminal:
                        await self.run.publish("error", Error.from_exception(exc, self.rid))
                finally:
                    self.jobs.active.pop(self.uid, None)
