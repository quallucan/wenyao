import asyncio
from contextlib import suppress

from app.api.schemas.common import Catalog
from app.api.sse import SSEHub
from app.platform.fonts import FontRegistry
from app.platform.network import resolve
from app.platform.paths import PlatformPaths
from app.platform.secrets import KeyringSecretStore, SecretStore
from app.services.preferences import PreferenceService
from app.storage.engine import Database
from app.storage.unit_of_work import UnitOfWork

from .clock import Clock, SystemClock
from .config import Config
from .errors import AppError


class Container:
    def __init__(
        self,
        config: Config,
        *,
        paths: PlatformPaths | None = None,
        secrets: SecretStore | None = None,
        clock: Clock | None = None,
        shutdown=None,
        resolver=resolve,
    ):
        self.config = config
        self.paths = paths or PlatformPaths()
        self.clock = clock or SystemClock()
        self.secrets = secrets or KeyringSecretStore()
        self.shutdown = shutdown or asyncio.Event()
        self.fonts = FontRegistry(self.paths)
        self.catalog = Catalog.model_validate_json(
            self.paths.resource("languages.json").read_bytes()
        )
        self.db = Database(self.paths.db)
        self.uow = UnitOfWork(self.db)
        self.sse = SSEHub(self.clock)
        self.detectors = ("llm_auto",)
        self.preferences = PreferenceService(
            self.uow, self.secrets, self.clock, config, self.detectors, resolver
        )
        self.maintenance = None

    async def maintain(self):
        while True:
            await asyncio.sleep(86400)
            with suppress(AppError):
                await self.preferences.expire()

    async def start(self):
        await self.db.start()
        await self.preferences.bootstrap()
        self.maintenance = asyncio.create_task(self.maintain())

    async def close(self):
        if self.maintenance:
            self.maintenance.cancel()
            with suppress(asyncio.CancelledError):
                await self.maintenance
        self.sse.close()
        try:
            await self.db.close()
        finally:
            await self.secrets.aclose()
