import json
from datetime import UTC, datetime
from pathlib import Path
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient

from app.core.config import Config
from app.main import create_app
from app.platform.paths import PlatformPaths
from app.platform.secrets import MemorySecretStore

TOKEN = "a" * 64
BASE = "/api/v1"
ROOT = Path(__file__).resolve().parents[2]


class FakeClock:
    tick = 0

    def monotonic(self):
        return self.tick

    def now(self):
        return datetime(2026, 12, 20, tzinfo=UTC)


async def offline_resolve(host, port):
    if host == "mixed.example":
        return {"8.8.8.8", "::ffff:169.254.169.254"}
    return {"127.0.0.1"} if host == "localhost" else {"8.8.8.8"}


def headers():
    return {"X-Request-Id": str(uuid4()), "X-Session-Token": TOKEN}


@pytest.fixture
def samples():
    doc = (ROOT / "docs/design/02-backend-design.md").read_text(encoding="utf-8")
    data = doc.split("```jsonl\n")[1].split("```")[0]
    return {v["n"]: v for v in map(json.loads, data.splitlines())}


@pytest.fixture
def paths(tmp_path):
    return PlatformPaths(tmp_path)


@pytest.fixture
def app(paths):
    return create_app(
        Config(token=TOKEN),
        paths=paths,
        secrets=MemorySecretStore(),
        resolver=offline_resolve,
        clock=FakeClock(),
    )


@pytest.fixture
def client(app):
    with TestClient(app, headers=headers()) as c:
        yield c
