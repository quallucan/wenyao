"""Deny by default: even an exception's text or a third party format string may contain a manuscript."""

import json
import logging
import os
import re
import time
from logging.handlers import TimedRotatingFileHandler
from pathlib import Path

from .errors import ErrorCode
from .types import UUID_PATTERN


class RedactionFilter(logging.Filter):
    def filter(self, record):
        data = {}
        for key in ("status", "elapsed_ms", "count"):
            value = getattr(record, key, None)
            if type(value) is int and value >= 0:
                data[key] = value
        if isinstance(getattr(record, "code", None), ErrorCode):
            data["code"] = record.code.value
        rid = getattr(record, "request_id", None)
        if isinstance(rid, str) and re.fullmatch(UUID_PATTERN, rid):
            data["request_id"] = rid
        safe = logging.LogRecord(
            "app", record.levelno, "", 0, json.dumps(data, separators=(",", ":")), (), None
        )
        record.__dict__.clear()
        record.__dict__.update(safe.__dict__)
        return True


class DailyLog(TimedRotatingFileHandler):
    def _open(self):
        stream = super()._open()
        if os.name == "posix":
            os.chmod(stream.name, 0o600)
        return stream

    def shouldRollover(self, record):
        return (
            super().shouldRollover(record)
            or self.stream.tell() + len(self.format(record)) + 2 >= 10 * 1024 * 1024
        )

    def rotation_filename(self, default_name):
        return f"{default_name}.{time.time_ns()}"

    def doRollover(self):
        super().doRollover()
        path = Path(self.baseFilename)
        for old in path.parent.glob(path.name + ".*"):
            if old.is_file() and old.stat().st_mtime < time.time() - 7 * 86400:
                old.unlink(missing_ok=True)


def configure(logs: Path):
    handler = DailyLog(logs / "backend.log", when="midnight", utc=True, encoding="utf-8")
    handler.setFormatter(logging.Formatter("%(message)s"))
    handler.addFilter(RedactionFilter())
    logging.raiseExceptions = False
    logging.basicConfig(handlers=[handler], level=logging.INFO, force=True)
    for name in (
        "uvicorn",
        "uvicorn.access",
        "uvicorn.error",
        "httpx",
        "httpcore",
        "sqlalchemy",
        "alembic",
    ):
        logger = logging.getLogger(name)
        logger.handlers.clear()
        logger.propagate = True
