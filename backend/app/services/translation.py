"""Single-use instant jobs. Only the producer may publish a terminal frame."""

import asyncio
import logging
from contextlib import aclosing
from dataclasses import dataclass, field
from uuid import uuid4

from starlette.responses import StreamingResponse

from app.api.schemas.common import Done, Error, Meta, Text, Warning, Word
from app.api.schemas.preferences import History
from app.api.sse import Run
from app.core.clock import rfc3339
from app.core.errors import AppError, WarningCode
from app.core.errors import ErrorCode as E
from app.language.suffix import SuffixResolver
from app.llm.adapters.base import EMPTY_USAGE, ChatRequest
from app.prompts.assembler import PromptAssembler
from app.prompts.protection import Protection
from app.prompts.sanitizer import StreamingFormatSanitizer
from app.prompts.validator import validate


@dataclass
class Job:
    rid: str
    body: Word | Text
    start: float
    ready: asyncio.Future
    run: Run | None = None
    task: asyncio.Task | None = None
    started: bool = False
    cancelled: bool = False
    committing: bool = False
    published: bool = False
    warnings: list[Warning] = field(default_factory=list)

    def cancel(self):
        if self.committing:
            raise AppError(E.E_SYSTEM_CONFLICT)
        if not self.cancelled:
            self.cancelled = True
            if self.started:
                self.task.cancel()

    async def warn(self, warning):
        if warning in self.warnings:
            return
        self.warnings.append(warning)
        if self.run:
            await self.run.publish("warning", warning)

    async def delta(self, text):
        if text and self.run:
            await self.run.publish("delta", {"text": text})
            self.published = True
            # Yield to the subscriber even for already-buffered upstream frames.
            await asyncio.sleep(0)


class InstantResponse(StreamingResponse):
    """The job already has a disconnect monitor (also used for non-streaming requests)."""

    def __init__(self, job, subscription):
        self.job = job
        self.subscription = subscription
        super().__init__(
            subscription.frames(),
            media_type="text/event-stream",
            headers={"X-Accel-Buffering": "no", "Cache-Control": "no-store"},
        )

    async def __call__(self, scope, receive, send):
        try:
            await self.stream_response(send)
        except OSError:
            pass
        finally:
            self.subscription.close()
            if not self.job.task.done() and not self.job.committing:
                self.job.cancel()


class TranslationService:
    def __init__(self, preferences, gateway, detectors, catalog, clock):
        self.preferences = preferences
        self.gateway = gateway
        self.detectors = detectors
        self.suffix = SuffixResolver(catalog)
        self.clock = clock
        self.assembler = PromptAssembler()
        self.active = {}
        self.finished = {}

    def cancel(self, rid):
        if job := self.active.get(rid):
            job.cancel()
            return
        record = self.finished.get(rid)
        if record and record[0] > self.clock.monotonic():
            if record[1]:
                return
            raise AppError(E.E_SYSTEM_CONFLICT)
        raise AppError(E.E_SYSTEM_NOT_FOUND)

    async def _monitor(self, job, receive):
        while not job.task.done():
            if (await receive())["type"] == "http.disconnect":
                if not job.committing:
                    job.cancel()
                return

    async def translate(self, rid, body, receive):
        if rid in self.active:
            raise AppError(E.E_SYSTEM_CONFLICT)
        loop = asyncio.get_running_loop()
        old = self.finished.pop(rid, None)
        if old:
            old[2].cancel()
        job = Job(rid, body, self.clock.monotonic(), loop.create_future())
        self.active[rid] = job
        if body.stream:
            job.run = Run(rid, self.clock)
            sub = await job.run.subscribe()
        job.task = asyncio.create_task(self._worker(job))
        monitor = asyncio.create_task(self._monitor(job, receive))
        job.task.add_done_callback(lambda _: monitor.cancel())
        try:
            if body.stream:
                error = await asyncio.shield(job.ready)
                if not error:
                    return InstantResponse(job, sub)
                raise error
            result = await asyncio.shield(job.task)
            if isinstance(result, AppError):
                raise result
            return result
        except asyncio.CancelledError:
            if not job.committing:
                job.cancel()
            raise

    async def _worker(self, job):
        job.started = True
        try:
            if job.cancelled:
                raise asyncio.CancelledError
            result = await self._execute(job)
        except asyncio.CancelledError:
            job.cancelled = True
            result = AppError(E.E_SYSTEM_CANCELLED)
        except AppError as exc:
            result = exc
        except Exception:  # noqa: BLE001 - never expose raw exceptions on a started SSE stream
            logging.getLogger(__name__).error(
                "translation failed",
                extra={"request_id": job.rid, "code": E.E_SYSTEM_INTERNAL_ERROR},
            )
            result = AppError(E.E_SYSTEM_INTERNAL_ERROR)
        job.committing = True
        if isinstance(result, AppError):
            if not job.ready.done():
                job.ready.set_result(result)
            elif job.run:
                await job.run.publish("error", Error.from_exception(result, job.rid))
        elif job.run:
            await job.run.publish("done", result)
        self.active.pop(job.rid, None)
        timer = asyncio.get_running_loop().call_later(60, self.finished.pop, job.rid, None)
        self.finished[job.rid] = (self.clock.monotonic() + 60, job.cancelled, timer)
        return result

    async def _execute(self, job):
        body = job.body
        task = "word" if isinstance(body, Word) else "text"
        async with self.preferences.lease_provider(
            body.provider_id, task_type=task, model_id=body.model_id
        ) as snapshot:
            if not snapshot.provider.is_local and not snapshot.credentials.api_key:
                raise AppError(E.E_AUTH_API_KEY_MISSING)
            route = snapshot.route
            settings = snapshot.settings
            profile = next(m for m in snapshot.provider.models if m.model_id == route.model_id)
            terms = []
            if body.glossary_ids:
                async with self.preferences.uow() as tx:
                    for uid in body.glossary_ids:
                        rows = await tx.glossaries.all(uid)
                        if not rows:
                            raise AppError(E.E_SYSTEM_NOT_FOUND)
                        terms.extend(rows[0]["terms"])
            target, suffix, warnings = self.suffix.resolve(body.query, body.target_language, task)
            protected = Protection(body.query) if task == "text" else None
            raw = protected.masked if protected else body.query
            hint, detector_warnings = await self.detectors.detect(
                raw, task, settings, body.source_language, snapshot.revision
            )
            mode = body.translation_mode or settings.translation_mode
            assemble = self.assembler.for_adapter(snapshot.provider.adapter_type)
            prompt = assemble(
                task,
                raw,
                mode=mode,
                strictness=settings.strictness,
                source=body.source_language,
                target=body.target_language,
                hint=hint,
                suffix=suffix,
                terms=terms,
                extra=settings.custom_prompt,
                protected_ids=protected.ids if protected else [],
            )
            request = ChatRequest(
                route=route,
                profile=profile,
                system=prompt.system,
                messages=prompt.messages,
                task_type=task,
                request_id=job.rid,
                stream=profile.supports_stream and profile.stream_enabled,
                thinking_enabled=body.thinking_enabled,
            )
            if job.run:
                await job.run.publish(
                    "meta",
                    Meta(
                        request_id=job.rid,
                        task_type=task,
                        provider_id=route.provider_id,
                        model_id=route.model_id,
                        resolved_target_language=target,
                        source_language_hint=hint,
                        translation_mode=mode,
                    ),
                )
            job.ready.set_result(None)
            for warning in warnings + detector_warnings:
                await job.warn(warning)

            async def attempt(adapter):
                return await self._generate(job, adapter, request)

            text, label, usage = await self.gateway.execute(
                snapshot, attempt, notify=job.warn, published=lambda: job.published
            )
            for warning in validate(text, task, settings.strictness):
                await job.warn(warning)
            history_id = None
            if settings.history_days:
                history_id = await self._history(job, task, route, text, target, usage)
            job.committing = True
            return Done(
                request_id=job.rid,
                final_text=text,
                detected_language_label=label,
                usage=usage,
                latency_ms=max(0, int((self.clock.monotonic() - job.start) * 1000)),
                history_id=history_id,
                warnings=job.warnings,
            )

    async def _generate(self, job, adapter, request):
        # Each attempt starts with clean sanitizer/token state. Exposed deltas disable retries.
        guard = StreamingFormatSanitizer()
        restore = Protection(job.body.query) if request.task_type == "text" else None
        parts = []
        usage = EMPTY_USAGE
        if request.stream:
            async with aclosing(adapter.stream_chat(request)) as chunks:
                async for chunk in chunks:
                    if chunk.usage:
                        usage = chunk.usage
                    if not chunk.text:
                        continue
                    part = guard.feed(chunk.text)
                    for warning in guard.warnings:
                        await job.warn(warning)
                    if restore:
                        part = restore.feed(part)
                    parts.append(part)
                    await job.delta(part)
            tail = guard.finish()
        else:
            result = await adapter.complete_chat(request)
            usage = result.usage
            tail = guard.feed(result.text) + guard.finish()
        for warning in guard.warnings:
            await job.warn(warning)
        if restore:
            tail = restore.feed(tail) + restore.finish()
            if restore.invalid:
                await job.warn(
                    Warning(
                        code=WarningCode.ORIGINAL_PRESERVED,
                        message="公式、代码或引用校验失败，已保留原文",
                    )
                )
                text = job.body.query + "\n\n注：保护标记不完整，已保留原文。"
                if not job.published:
                    await job.delta(text)
                return text, None, usage
        parts.append(tail)
        text = "".join(parts)
        if not text.strip():
            raise AppError(E.E_LLM_PROTOCOL_ERROR)
        await job.delta(tail)
        return text, guard.detected_language_label, usage

    async def _history(self, job, task, route, text, target, usage):
        total = None
        if usage.prompt_tokens is not None and usage.completion_tokens is not None:
            total = usage.prompt_tokens + usage.completion_tokens
        try:
            item = History(
                history_id=str(uuid4()),
                task_type=task,
                source_text=job.body.query,
                target_language=target,
                detected_language=None
                if job.body.source_language == "auto"
                else job.body.source_language,
                result_text=text,
                provider_id=route.provider_id,
                model_name=route.model_id,
                tokens_used=total,
                is_pinned=False,
                created_at=rfc3339(self.clock.now()),
            )
            async with self.preferences.uow(write=True) as tx:
                inserted = await tx.history.insert(job.rid, item)
                # Commit wins the terminal race from here on. Earlier cancellation rolls back.
                job.committing = True
            return inserted
        except Exception:  # noqa: BLE001 - history failure must not discard a paid result
            await job.warn(
                Warning(
                    code=WarningCode.HISTORY_UNAVAILABLE, message="历史记录保存失败，已保留译文"
                )
            )
            return None

    async def aclose(self):
        jobs = list(self.active.values())
        for job in jobs:
            if not job.committing:
                job.cancel()
        await asyncio.gather(*(job.task for job in jobs), return_exceptions=True)
        for _, _, timer in self.finished.values():
            timer.cancel()
        self.finished.clear()
