import asyncio
import re
from collections import deque
from dataclasses import dataclass

from starlette.responses import StreamingResponse

from app.api.schemas.common import ChunkStatus, Delta, Done, Error, Meta, Warning
from app.core.clock import Clock, SystemClock
from app.core.errors import AppError, invalid
from app.core.errors import ErrorCode as E
from app.core.types import MAX_SAFE, UUID_PATTERN

EVENTS = {
    "meta": Meta,
    "delta": Delta,
    "chunk_status": ChunkStatus,
    "warning": Warning,
    "done": Done,
    "error": Error,
}
PING = b": ping\n\n"


def parse_cursor(value: str):
    if not 38 <= len(value) <= 53 or not re.fullmatch(UUID_PATTERN + r":[1-9][0-9]*", value):
        raise invalid("Last-Event-ID")
    run, seq = value.split(":")
    if int(seq) > MAX_SAFE:
        raise invalid("Last-Event-ID")
    return run, int(seq)


@dataclass(frozen=True, slots=True)
class Frame:
    seq: int
    data: bytes
    terminal: bool


class Subscription:
    def __init__(self, run, replay, watermark):
        self.run = run
        self.replay = replay
        self.watermark = watermark
        self.live = asyncio.Queue(maxsize=256)
        self.closed = False

    def close(self):
        self.closed = True
        self.run.subscribers.discard(self)
        if self.live.empty():
            self.live.put_nowait(None)

    async def frames(self, heartbeat=15):
        try:
            for frame in self.replay:
                if self.closed:
                    return
                yield frame.data
                if frame.terminal:
                    return
            self.replay = ()
            while not self.closed:
                try:
                    frame = await asyncio.wait_for(self.live.get(), heartbeat)
                except TimeoutError:
                    yield PING
                    continue
                if frame is None or self.closed:
                    return
                if frame.seq > self.watermark:
                    self.watermark = frame.seq
                    yield frame.data
                    if frame.terminal:
                        return
        finally:
            self.close()

    def response(self):
        return StreamingResponse(
            self.frames(),
            media_type="text/event-stream",
            headers={"X-Accel-Buffering": "no", "Cache-Control": "no-store"},
        )


class Run:
    def __init__(self, run_id: str, clock: Clock | None = None, on_terminal=None):
        if not re.fullmatch(UUID_PATTERN, run_id):
            raise invalid("run_id")
        self.run_id = run_id
        self.clock = clock or SystemClock()
        self.lock = asyncio.Lock()
        self.ring = deque()
        self.size = 0
        self.seq = 0
        self.task_type = None
        self.terminal = None
        self.expires = None
        self.subscribers = set()
        self.on_terminal = on_terminal

    @property
    def cursor(self):
        return f"{self.run_id}:{self.seq}" if self.seq else None

    async def publish(self, event, payload):
        async with self.lock:
            if self.terminal or (self.seq == 0) != (event == "meta") or self.seq >= MAX_SAFE:
                raise AppError(E.E_SYSTEM_CONFLICT)
            seq = self.seq + 1
            obj = payload if isinstance(payload, dict) else payload.model_dump()
            if event == "delta":
                obj = dict(obj, seq=seq)
                if ("chunk_index" in obj) != (self.task_type == "document"):
                    raise invalid("chunk_index")
            if event == "chunk_status" and self.task_type != "document":
                raise invalid("task_type")
            if obj.get("request_id", self.run_id) != self.run_id:
                raise invalid("request_id")
            model = EVENTS[event].model_validate(obj)
            if event == "meta":
                self.task_type = model.task_type
            data = f"id: {self.run_id}:{seq}\nevent: {event}\ndata: {model.model_dump_json()}\n\n".encode()
            frame = Frame(seq, data, event in ("done", "error"))
            self.seq = seq
            self.ring.append(frame)
            self.size += len(data)
            while len(self.ring) > 2048 or self.size > 8 * 1024 * 1024:
                self.size -= len(self.ring.popleft().data)
            if frame.terminal:
                self.terminal = frame
                self.expires = self.clock.monotonic() + 300
                if self.on_terminal:
                    self.on_terminal(self)
            for subscriber in tuple(self.subscribers):
                try:
                    subscriber.live.put_nowait(frame)
                except asyncio.QueueFull:
                    subscriber.close()
            return self.cursor

    async def subscribe(self, last_event_id=None):
        run, seq = parse_cursor(last_event_id) if last_event_id is not None else (self.run_id, 0)
        async with self.lock:
            if run != self.run_id or seq > self.seq or self.terminal and seq == self.seq:
                raise AppError(E.E_SYSTEM_CONFLICT)
            if self.expires is not None and self.clock.monotonic() >= self.expires:
                raise AppError(E.E_SYSTEM_CURSOR_EXPIRED)
            replay = tuple(frame for frame in self.ring if frame.seq > seq)
            if not replay and self.terminal:
                replay = (self.terminal,)
            if seq < self.seq and (not replay or replay[0].seq != seq + 1):
                raise AppError(E.E_SYSTEM_CURSOR_EXPIRED)
            subscription = Subscription(self, replay, self.seq)
            if not self.terminal:
                self.subscribers.add(subscription)
            return subscription


class SSEHub:
    def __init__(self, clock: Clock):
        self.clock = clock
        self.runs = {}
        self.timers = {}

    def _expire(self, run):
        self.timers[run.run_id] = asyncio.get_running_loop().call_later(
            300, self.remove, run.run_id
        )

    def create(self, run_id):
        if run_id in self.runs:
            raise AppError(E.E_SYSTEM_CONFLICT)
        run = self.runs[run_id] = Run(run_id, self.clock, self._expire)
        return run

    def get(self, run_id):
        if run_id not in self.runs:
            raise AppError(E.E_SYSTEM_CURSOR_EXPIRED)
        return self.runs[run_id]

    def remove(self, run_id):
        if timer := self.timers.pop(run_id, None):
            timer.cancel()
        if run := self.runs.pop(run_id, None):
            for sub in tuple(run.subscribers):
                sub.close()

    def close(self):
        for key in tuple(self.runs):
            self.remove(key)
