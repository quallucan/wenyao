import asyncio
import json
import os
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from typing import Protocol

from app.core.errors import AppError, ErrorCode
from app.core.types import UUID_PATTERN

SERVICE = "AITranslator"
REF = re.compile(rf"ai_translator:provider:{UUID_PATTERN}:[A-Za-z0-9-]+")


def mask_last4(api_key: str | None):
    return api_key[-4:] if api_key and len(api_key) > 4 else None


@dataclass(frozen=True, repr=False)
class Credentials:
    api_key: str | None = None
    headers: dict[str, str] = field(default_factory=dict)


class SecretStore(Protocol):
    async def get(self, ref: str) -> Credentials | None: ...
    async def put(self, ref: str, value: Credentials) -> None: ...
    async def delete(self, ref: str) -> None: ...
    async def probe(self) -> bool: ...
    async def aclose(self) -> None: ...


class MemorySecretStore:
    """Explicit test double; never selected by platform discovery."""

    def __init__(self):
        self.entries = {}

    async def get(self, ref):
        return self.entries.get(ref)

    async def put(self, ref, value):
        self.entries[ref] = value

    async def delete(self, ref):
        self.entries.pop(ref, None)

    async def probe(self):
        return True

    async def aclose(self):
        self.entries.clear()


def native_keyring():
    if sys.platform == "win32":
        from keyring.backends.Windows import WinVaultKeyring

        backend = WinVaultKeyring()
        backend.persist = "local machine"
    elif sys.platform == "darwin":
        from keyring.backends.macOS import Keyring

        backend = Keyring()
    else:
        from keyring.backends.SecretService import Keyring

        backend = Keyring()
    return backend


class KeyringSecretStore:
    """Only explicitly trusted backends. Serialize WinVault's multi-account updates."""

    def __init__(self, backend=None):
        self.backend = backend
        self.pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="credentials")
        self.slots = asyncio.Semaphore(8)

    def _call(self, action, ref, value):
        if not self.backend:
            self.backend = native_keyring()
        b = self.backend
        if (type(b).__module__, type(b).__name__) not in {
            ("keyring.backends.Windows", "WinVaultKeyring"),
            ("keyring.backends.SecretService", "Keyring"),
            ("keyring.backends.macOS", "Keyring"),
        } or b.priority <= 0:
            raise ValueError("untrusted backend")
        if action == "probe":
            b.get_password(SERVICE, "ai_translator:probe")
            return True
        if not REF.fullmatch(ref):
            raise ValueError("invalid account")
        if action == "put":
            raw = json.dumps(
                {"api_key": value.api_key, "headers": value.headers}, separators=(",", ":")
            )
            # WinVault has a 2560-byte UTF-16 blob limit. Record the plan first,
            # delete it last so an interrupted write remains fully reclaimable.
            if os.name == "nt" and len(raw) > 1200:
                parts = [raw[i : i + 1200] for i in range(0, len(raw), 1200)]
                b.set_password(SERVICE, ref, json.dumps({"parts": len(parts)}))
                for i, part in enumerate(parts):
                    b.set_password(SERVICE, f"{ref}:{i}", part)
            else:
                b.set_password(SERVICE, ref, raw)
            return
        raw = b.get_password(SERVICE, ref)
        if raw is None:
            return None
        data = json.loads(raw)
        n = data.get("parts", 0)
        if type(n) is not int or not 0 <= n <= 1024:
            raise ValueError("invalid bundle")
        if action == "delete":
            for i in range(n):
                key = f"{ref}:{i}"
                if b.get_password(SERVICE, key) is not None:
                    b.delete_password(SERVICE, key)
            b.delete_password(SERVICE, ref)
            return
        if n:
            data = json.loads("".join(b.get_password(SERVICE, f"{ref}:{i}") for i in range(n)))
        return Credentials(**data)

    async def _run(self, action, ref="", value=None):
        async with self.slots:
            try:
                return await asyncio.get_running_loop().run_in_executor(
                    self.pool, self._call, action, ref, value
                )
            except Exception:  # noqa: BLE001 - platform errors may include credential values
                raise AppError(ErrorCode.E_AUTH_STORE_UNAVAILABLE) from None

    async def get(self, ref):
        return await self._run("get", ref)

    async def put(self, ref, value):
        await self._run("put", ref, value)

    async def delete(self, ref):
        await self._run("delete", ref)

    async def probe(self):
        try:
            return await self._run("probe")
        except AppError:
            return False

    async def aclose(self):
        self.pool.shutdown(wait=False, cancel_futures=True)
