import asyncio
from contextlib import AsyncExitStack
from pathlib import Path

from app.api.schemas.common import Warning
from app.api.schemas.preferences import ModelItem, Models
from app.core.errors import AppError, ErrorCode, WarningCode
from app.platform.secrets import Credentials
from app.services.preferences import ProviderLease

from .adapters import ADAPTERS
from .adapters.base import ModelDiscoveryResult
from .local.gguf_inspector import scan_gguf_directory


class Gateway:
    """Reuse from document workers: the callback owns a single attempt, not any retry loop."""

    def __init__(self, preferences, pool, limits, clock, runtime=None):
        self.runtime = runtime
        self.preferences = preferences
        self.pool = pool
        self.limits = limits
        self.clock = clock

    async def execute(self, snapshot: ProviderLease, call, *, notify=None, published=None):
        provider = snapshot.provider
        if not provider.is_local and not snapshot.credentials.api_key:
            raise AppError(ErrorCode.E_AUTH_API_KEY_MISSING)

        async def attempt():
            target, credentials = provider, snapshot.credentials
            async with AsyncExitStack() as stack:
                if provider.adapter_type == "llama_cpp_local":
                    endpoint = await stack.enter_async_context(self.runtime.session(snapshot))
                    target = provider.model_copy(update={"base_url": endpoint.base_url})
                    # Never forward stored headers or keys to the managed process.
                    credentials = Credentials(endpoint.api_key)
                revision = (target.model_dump_json(), snapshot.credential_ref)
                http = await stack.enter_async_context(
                    self.pool.lease(target, revision, snapshot.proxy)
                )
                adapter = ADAPTERS[target.adapter_type](target, credentials, http, self.clock)
                return await call(adapter)

        return await self.limits.execute(
            (provider.provider_id, snapshot.credential_ref),
            snapshot.settings,
            attempt,
            notify=notify,
            published=published,
            fallback=snapshot.fallback,
        )

    async def test(self, uid, model_id):
        async with self.preferences.lease_provider(uid, model_id=model_id) as snapshot:
            return await self.execute(snapshot, lambda adapter: adapter.health_check(model_id))

    async def models(self, uid):
        async with self.preferences.lease_provider(uid) as snapshot:
            kind = snapshot.provider.adapter_type
            if kind == "llama_cpp_local":
                adapter = ADAPTERS[kind](snapshot.provider, Credentials(), None, self.clock)
                found = await adapter.list_models()
                remote = set()
                engine = snapshot.local_engine
                if engine and Path(engine.model_path).suffix.lower() != ".gguf":
                    try:
                        scanned = await asyncio.to_thread(
                            scan_gguf_directory, engine.model_path, None
                        )
                    except AppError:
                        found = ModelDiscoveryResult(
                            models=[], supported=False, limits=found.limits
                        )
                    else:
                        for item in scanned.items:
                            remote.add(item.model_id)
                            ctx = item.recommended_ctx_size
                            found.limits[item.model_id] = (ctx, max(1024, min(4096, ctx // 2)))
            else:
                found = await self.execute(snapshot, lambda adapter: adapter.list_models())
                remote = set(found.models)
            configured = {m.model_id for m in snapshot.provider.models}
            items = []
            for name in sorted(configured | remote):
                window, output = found.limits.get(name, (None, None))
                origin = "remote" if name in remote else "configured"
                if name in configured and name in remote:
                    origin = "both"
                items.append(
                    ModelItem(
                        model_id=name, origin=origin, context_window=window, max_tokens=output
                    )
                )
            warnings = (
                []
                if found.supported
                else [
                    Warning(
                        code=WarningCode.MODEL_LIST_UNAVAILABLE,
                        message="此端点不支持模型发现，已显示手动配置的模型",
                    )
                ]
            )
            return Models(items=items, warnings=warnings)
