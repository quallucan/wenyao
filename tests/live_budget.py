"""Live LLM credential loader and hard 100-call budget ledger for AI Translator tests.

Security invariants:
- Reads credentials ONLY from gitignored `tests/.env.live`.
- NEVER logs, prints, or persists `LIVE_LLM_API_KEY` in `tests/.live_budget_state.json`.
- Enforces the approved `LIVE_LLM_MAX_CALLS` (default 100) ceiling across all runs.
"""

from __future__ import annotations

import datetime
import json
import os
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import urlparse

TESTS_DIR = Path(__file__).resolve().parent
ENV_LIVE_PATH = TESTS_DIR / ".env.live"
BUDGET_STATE_PATH = TESTS_DIR / ".live_budget_state.json"


class LiveBudgetExhaustedError(RuntimeError):
    """Raised when the approved live LLM test call budget has been reached."""


@dataclass(frozen=True)
class LiveLLMConfig:
    base_url: str
    api_key: str
    model: str
    adapter_type: str = "openai_compatible"
    is_local: bool = False
    context_window: int = 128000
    max_calls: int = 100

    def redacted_summary(self) -> dict[str, object]:
        parsed = urlparse(self.base_url)
        return {
            "base_url": f"{parsed.scheme}://{parsed.netloc}{parsed.path}",
            "model": self.model,
            "adapter_type": self.adapter_type,
            "is_local": self.is_local,
            "api_key_set": bool(self.api_key),
            "key_last4": self.api_key[-4:] if len(self.api_key) > 4 else None,
            "max_calls": self.max_calls,
        }


def load_live_config(env_path: Path = ENV_LIVE_PATH) -> LiveLLMConfig:
    if not env_path.exists():
        raise FileNotFoundError(f"Live credentials file not found: {env_path}")
    values: dict[str, str] = {}
    for raw_line in env_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        values[key.strip()] = val.strip().strip('"').strip("'")

    base_url = values.get("LIVE_LLM_BASE_URL", "").strip()
    api_key = values.get("LIVE_LLM_API_KEY", "").strip()
    model = values.get("LIVE_LLM_MODEL", "").strip()
    adapter_type = values.get("LIVE_LLM_ADAPTER_TYPE", "openai_compatible").strip() or "openai_compatible"
    is_local = values.get("LIVE_LLM_IS_LOCAL", "false").strip().lower() in ("1", "true", "yes")
    context_window = int(values.get("LIVE_LLM_CONTEXT_WINDOW", "128000").strip() or "128000")
    max_calls = int(values.get("LIVE_LLM_MAX_CALLS", "100").strip() or "100")

    if not base_url or not model:
        raise ValueError("LIVE_LLM_BASE_URL and LIVE_LLM_MODEL are required in tests/.env.live")
    if not is_local and not api_key:
        raise ValueError("LIVE_LLM_API_KEY is required for non-local providers in tests/.env.live")

    return LiveLLMConfig(
        base_url=base_url,
        api_key=api_key,
        model=model,
        adapter_type=adapter_type,
        is_local=is_local,
        context_window=context_window,
        max_calls=max_calls,
    )


class LiveBudgetLedger:
    """Persistent call counter stored in gitignored `tests/.live_budget_state.json`."""

    def __init__(self, max_calls: int = 100, state_path: Path = BUDGET_STATE_PATH) -> None:
        self.max_calls = max_calls
        self.state_path = state_path

    def _load(self) -> dict[str, object]:
        if not self.state_path.exists():
            return {"max_calls": self.max_calls, "used_calls": 0, "events": []}
        data = json.loads(self.state_path.read_text(encoding="utf-8"))
        data.setdefault("max_calls", self.max_calls)
        data.setdefault("used_calls", 0)
        data.setdefault("events", [])
        return data

    def _save(self, data: dict[str, object]) -> None:
        tmp = self.state_path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        os.replace(tmp, self.state_path)

    @property
    def used(self) -> int:
        return int(self._load()["used_calls"])

    @property
    def remaining(self) -> int:
        return max(0, self.max_calls - self.used)

    def reserve(self, count: int, label: str, endpoint: str) -> int:
        if count <= 0:
            raise ValueError("count must be positive")
        data = self._load()
        used = int(data["used_calls"])
        if used + count > self.max_calls:
            raise LiveBudgetExhaustedError(
                f"Live LLM budget limit reached: used={used}, requested={count}, limit={self.max_calls}"
            )
        new_used = used + count
        data["max_calls"] = self.max_calls
        data["used_calls"] = new_used
        events = list(data["events"])
        events.append(
            {
                "at": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
                "count": count,
                "used_after": new_used,
                "label": label,
                "endpoint": endpoint,
            }
        )
        data["events"] = events
        self._save(data)
        return new_used
