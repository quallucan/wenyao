import asyncio
from contextlib import suppress

from app.api.schemas.common import Catalog
from app.api.sse import SSEHub
from app.language.registry import LanguageDetectorRegistry
from app.llm.gateway import Gateway
from app.llm.limits import Limits
from app.llm.local.runtime_manager import RuntimeManager
from app.llm.pool import HttpPool
from app.platform.fonts import FontRegistry
from app.platform.network import resolve
from app.platform.paths import PlatformPaths
from app.platform.secrets import KeyringSecretStore, SecretStore
from app.services.jobs import Jobs
from app.services.preferences import PreferenceService
from app.services.translation import TranslationService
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
        transport_factory=None,
        limits=None,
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
        self.detectors = LanguageDetectorRegistry()
        self.pool = HttpPool(config, resolver, transport_factory=transport_factory)
        self.limits = limits or Limits(self.clock)
        self.local_runtime = RuntimeManager(self.paths)
        self.preferences = PreferenceService(
            self.uow, self.secrets, self.clock, config, self.detectors, resolver, self.retire
        )
        self.gateway = Gateway(
            self.preferences, self.pool, self.limits, self.clock, self.local_runtime
        )
        self.translation = TranslationService(
            self.preferences, self.gateway, self.detectors, self.catalog, self.clock
        )
        self.jobs = Jobs(self)
        self.verification = None
        self.maintenance = None
        self.watcher = None

    async def retire(self, uid):
        await self.local_runtime.unload(uid)
        await self.pool.retire(uid)

    async def watch_shutdown(self):
        await self.shutdown.wait()
        await self.jobs.close()

    async def maintain(self):
        while True:
            await asyncio.sleep(86400)
            with suppress(AppError):
                await self.preferences.expire()
                await self.jobs.cleanup()

    async def verify_exports(self):
        if self.config.mode == "sidecar":
            await self.ready.wait()
        await self.fonts.verify_export_integrity()

    async def start(self):
        await self.db.start()
        await self.preferences.bootstrap()
        await self.jobs.cleanup()
        self.watcher = asyncio.create_task(self.watch_shutdown())
        self.maintenance = asyncio.create_task(self.maintain())
        self.ready = asyncio.Event()  # Bound to this lifespan's event loop only.
        self.verification = asyncio.create_task(self.verify_exports())

    async def close(self):
        if self.verification:
            self.verification.cancel()
            with suppress(asyncio.CancelledError):
                await self.verification
        if self.maintenance:
            self.maintenance.cancel()
            with suppress(asyncio.CancelledError):
                await self.maintenance
        if self.watcher:
            self.shutdown.set()
            await self.watcher
        await self.translation.aclose()
        await self.local_runtime.close()
        await self.pool.aclose()
        await self.detectors.aclose()
        self.sse.close()
        try:
            await self.db.close()
        finally:
            await self.secrets.aclose()
