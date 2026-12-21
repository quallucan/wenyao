from app.api.schemas.common import Warning
from app.api.schemas.preferences import ModelItem, Models
from app.core.errors import AppError, ErrorCode, WarningCode
from app.services.preferences import ProviderLease

from .adapters import ADAPTERS


class Gateway:
    """Reuse from document workers: the callback owns a single attempt, not any retry loop."""

    def __init__(self, preferences, pool, limits, clock):
        self.preferences = preferences
        self.pool = pool
        self.limits = limits
        self.clock = clock

    async def execute(self, snapshot: ProviderLease, call, *, notify=None, published=None):
        provider = snapshot.provider
        if not provider.is_local and not snapshot.credentials.api_key:
            raise AppError(ErrorCode.E_AUTH_API_KEY_MISSING)
        revision = (provider.model_dump_json(), snapshot.credential_ref)

        async def attempt():
            async with self.pool.lease(provider, revision, snapshot.proxy) as http:
                adapter = ADAPTERS[provider.adapter_type](
                    provider, snapshot.credentials, http, self.clock
                )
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
            found = await self.execute(snapshot, lambda adapter: adapter.list_models())
            configured = {m.model_id for m in snapshot.provider.models}
            remote = set(found.models)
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
