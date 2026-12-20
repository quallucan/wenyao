import asyncio
import json
from uuid import uuid4

import pytest
from conftest import FakeClock

from app.api.schemas.common import Error
from app.api.sse import Run, SSEHub, parse_cursor
from app.core.errors import AppError, ErrorCode


def meta(run, task="text"):
    return {
        "request_id": run.run_id,
        "task_type": task,
        "provider_id": str(uuid4()),
        "model_id": "model",
        "resolved_target_language": "auto",
        "source_language_hint": None,
        "translation_mode": "academic_research",
    }


def done(run, text="ok"):
    return {
        "request_id": run.run_id,
        "final_text": text,
        "detected_language_label": None,
        "usage": {"prompt_tokens": None, "completion_tokens": None},
        "latency_ms": 1,
        "history_id": None,
        "warnings": [],
    }


async def test_frames():
    run = Run(str(uuid4()))
    sub = await run.subscribe()
    stream = sub.frames(0.001)
    assert await anext(stream) == b": ping\n\n" and run.cursor is None
    data = meta(run, "document")
    first = await run.publish("meta", data)
    assert first == run.run_id + ":1"
    assert (await anext(stream)).decode() == f"id: {first}\nevent: meta\ndata: " + json.dumps(
        data, separators=(",", ":")
    ) + "\n\n"
    await run.publish(
        "warning", {"code": "RATE_LIMIT_WAIT", "message": "wait", "retry_after_ms": 12}
    )
    await run.publish("delta", {"text": "自旋\n", "chunk_index": 0})
    await run.publish(
        "chunk_status",
        {
            "doc_id": str(uuid4()),
            "chunk_id": str(uuid4()),
            "chunk_index": 0,
            "status": "completed",
            "progress_percent": 100,
            "completed_chunks": 1,
            "total_chunks": 1,
        },
    )
    await run.publish("done", done(run))
    frames = [chunk.decode() async for chunk in stream]
    assert len(frames) == 4 and '"seq":3' in frames[1] and "自旋\\n" in frames[1]
    assert frames[-1].endswith("\n\n") and not run.subscribers
    replay = await run.subscribe(first)
    assert [chunk.decode() async for chunk in replay.frames()] == frames
    with pytest.raises(AppError) as exc:
        await run.publish("error", {})
    assert exc.value.status == 409


async def test_replay_live_watermark():
    run = Run(str(uuid4()))
    first = await run.publish("meta", meta(run))
    await run.publish("delta", {"text": "1"})
    sub, _ = await asyncio.gather(run.subscribe(first), run.publish("delta", {"text": "2"}))
    error = Error.from_exception(AppError(ErrorCode.E_SYSTEM_CANCELLED), run.run_id)
    await run.publish("error", error)
    frames = [frame async for frame in sub.frames()]
    assert [frame.splitlines()[0].split(b":")[-1] for frame in frames] == [b"2", b"3", b"4"]
    assert b'"details":{}' in frames[-1]
    for value in [run.cursor, f"{uuid4()}:1", f"{run.run_id}:9"]:
        with pytest.raises(AppError) as exc:
            await run.subscribe(value)
        assert exc.value.status == 409


def test_cursor_grammar():
    uid = str(uuid4())
    maximum = 9007199254740991
    assert parse_cursor(f"{uid}:{maximum}") == (uid, maximum)
    for cursor in [
        "",
        uid,
        f"{uid.upper()}:1",
        "bad:1",
        f"{uid}:0",
        f"{uid}:+1",
        f"{uid}:01",
        f"{uid}:２",
        f"{uid}:1\n",
        f"{uid}:{maximum + 1}",
        f"{uid}:1" * 10,
    ]:
        with pytest.raises(AppError) as e:
            parse_cursor(cursor)
        assert e.value.status == 422


async def test_bounded_ring_and_slow_client():
    run = Run(str(uuid4()))
    sub = await run.subscribe()
    await run.publish("meta", meta(run))
    for i in range(255):
        await run.publish("delta", {"text": "a"})
    assert not sub.closed and sub.live.full()
    await run.publish("delta", {"text": "a"})
    assert sub.closed and not run.subscribers
    for i in range(1793):
        await run.publish("delta", {"text": "x"})
    assert run.seq == 2050 and len(run.ring) == 2048
    with pytest.raises(AppError) as e:
        await run.subscribe(run.run_id + ":1")
    assert e.value.status == 410
    assert len((await run.subscribe(run.run_id + ":2")).replay) == 2048


async def test_byte_limit_and_ttl():
    clock = FakeClock()
    hub = SSEHub(clock)
    run = hub.create(str(uuid4()))
    await run.publish("meta", meta(run))
    cursor = await run.publish("delta", {"text": "ok"})
    await run.publish("done", done(run, "x" * (8 * 1024**2)))
    assert not run.ring and run.size == 0
    assert len((await run.subscribe(cursor)).replay) == 1
    clock.tick = 301
    with pytest.raises(AppError) as exc:
        await run.subscribe(cursor)
    assert exc.value.status == 410
    hub.close()
    assert not hub.runs and not hub.timers
