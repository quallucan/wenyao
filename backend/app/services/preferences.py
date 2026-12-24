"""Preferences and credential switching. No OS credential or DNS waits inside SQL transactions."""

import asyncio
import re
from collections import Counter
from contextlib import asynccontextmanager
from dataclasses import dataclass
from datetime import timedelta
from uuid import uuid4

from pydantic import MISSING, ValidationError

from app.api.schemas.common import Route
from app.api.schemas.preferences import (
    Bundle,
    BundleProvider,
    LocalEngineConfig,
    Provider,
    ProviderWrite,
    Proxy,
    Settings,
)
from app.core.clock import rfc3339
from app.core.errors import AppError, invalid
from app.core.errors import ErrorCode as E
from app.platform.network import check_endpoint
from app.platform.secrets import Credentials, mask_last4


@dataclass(frozen=True, repr=False)
class ProviderLease:
    provider: BundleProvider
    proxy: Proxy
    credentials: Credentials
    credential_ref: str | None
    settings: Settings
    revision: int
    route: Route | None
    fallback: Route | None
    local_engine: LocalEngineConfig | None = None

    def __iter__(self):
        return iter((self.provider, self.proxy, self.credentials))


def merge(old, patch):
    result = old.copy()
    for name, value in patch.items():
        result[name] = merge(old.get(name) or {}, value) if isinstance(value, dict) else value
    return result


def endpoint(provider, settings):
    return (
        provider.base_url,
        provider.adapter_type,
        provider.is_local,
        provider.proxy,
        provider.proxy or settings.proxy,
    )


def available(provider, model_id):
    return provider and provider.enabled and any(m.model_id == model_id for m in provider.models)


def require(mapping, uid):
    if uid not in mapping:
        raise AppError(E.E_SYSTEM_NOT_FOUND)
    return mapping[uid]


async def state(tx):
    rows = await tx.providers.all()
    providers = {
        uid: BundleProvider.model_validate(
            {k: v for k, v in row.items() if k in BundleProvider.model_fields}
        )
        for uid, row in rows.items()
    }
    return rows, providers, Settings.model_validate_json(await tx.settings.get())


SUSPICIOUS = re.compile(
    r"(?i)(?:\bbearer\s+|\bsk-|\bAIza[\w-]{12,}|\b(?:api[_ -]?key|authorization|password|access[_ -]?token|x-session-token)[\"']?\s*[:=]|ai_translator:provider:|\b[a-f0-9]{64}\b|://[^/\s]+@|\b[a-z]:[\\/]|\\\\|(?:^|\s)(?:~?/|\.\.?/))"
)


def safe_export(value):
    if isinstance(value, dict):
        for item in value.values():
            safe_export(item)
    elif isinstance(value, list):
        for item in value:
            safe_export(item)
    elif isinstance(value, str) and SUSPICIOUS.search(value):
        raise invalid("export")


class PreferenceService:
    def __init__(self, uow, secrets, clock, config, detectors, resolver, retire=None):
        self.retire = retire
        self.uow = uow
        self.secrets = secrets
        self.clock = clock
        self.config = config
        self.detectors = detectors
        self.resolver = resolver
        self.changes = asyncio.Lock()
        self.leases = Counter()

    def now(self):
        return rfc3339(self.clock.now())

    async def bootstrap(self):
        async with self.uow(write=True) as tx:
            await tx.settings.bootstrap(Settings().model_dump_json(), self.now())
            await tx.documents.recover(self.now())
        await self.cleanup()
        await self.expire()

    async def expire(self):
        async with self.uow(write=True) as tx:
            days = Settings.model_validate_json(await tx.settings.get()).history_days
            if days:
                await tx.history.expire(rfc3339(self.clock.now() - timedelta(days=days)))

    async def cleanup(self):
        # Called at boot or under changes. An unavailable vault leaves durable intents for restart.
        async with self.uow() as tx:
            stale = await tx.cleanup.unreferenced()
        for ref in stale:
            try:
                await self.secrets.delete(ref)
                async with self.uow(write=True) as tx:
                    await tx.cleanup.release(ref)
            except AppError:
                continue

    async def credentials(self, ref):
        if not ref:
            return Credentials()
        found = await self.secrets.get(ref)
        if found is None:
            raise AppError(E.E_AUTH_STORE_UNAVAILABLE)
        return found

    @asynccontextmanager
    async def lease_provider(self, uid, *, task_type=None, model_id=None):
        """Atomically freeze a route, endpoint, credentials and settings without retaining SQL locks."""
        async with self.changes:
            async with self.uow() as tx:
                rows, providers, settings = await state(tx)
                revision = await tx.settings.revision()
            route = Route(provider_id=uid, model_id=model_id) if uid and model_id else None
            if task_type:
                route = route or getattr(settings.routes, task_type)
                if task_type == "vlm":
                    route = route or settings.routes.document
                if task_type != "ocr":
                    route = route or settings.routes.default
                if not route or not available(providers.get(route.provider_id), route.model_id):
                    raise invalid("routes")
                uid = route.provider_id
            provider = require(providers, uid)
            if not provider.enabled:
                raise invalid("provider_id")
            if provider.adapter_type == "llama_cpp_local" and self.config.mode != "sidecar":
                raise AppError(E.E_AUTH_FORBIDDEN)
            fallback = settings.routes.quota_fallback
            if fallback and (
                fallback == route
                or not available(providers.get(fallback.provider_id), fallback.model_id)
            ):
                fallback = None
            config = rows[uid].get("local_engine")
            local_engine = LocalEngineConfig.model_validate(config) if config else None
            ref = rows[uid]["credential_ref"]
            credentials = await self.credentials(ref)
            self.leases[uid] += 1
        try:
            yield ProviderLease(
                provider,
                provider.proxy or settings.proxy,
                credentials,
                ref,
                settings,
                revision,
                route,
                fallback,
                local_engine,
            )
        finally:
            self.leases[uid] -= 1
            if not self.leases[uid]:
                del self.leases[uid]

    async def validate_network(self, provider):
        if provider.adapter_type == "llama_cpp_local" and self.config.mode != "sidecar":
            raise AppError(E.E_AUTH_FORBIDDEN)
        await check_endpoint(provider.base_url, provider.is_local, self.config, self.resolver)
        await self.validate_proxy(provider.proxy)

    async def validate_proxy(self, proxy):
        if proxy and proxy.url:
            await check_endpoint(proxy.url, False, self.config, self.resolver, proxy=True)

    async def validate_state(
        self,
        tx,
        rows,
        original,
        settings,
        updated,
        new_settings,
        *,
        provider_edit=False,
        authorized=None,
    ):
        if new_settings.detector_provider not in self.detectors:
            raise invalid("detector_provider")
        for route in new_settings.routes.model_dump().values():
            if route and not available(updated.get(route["provider_id"]), route["model_id"]):
                if provider_edit:
                    raise AppError(E.E_SYSTEM_CONFLICT)
                raise invalid("routes")
        changed = set()
        for uid, p in updated.items():
            if p.is_local and (p.proxy or new_settings.proxy).mode != "direct":
                raise invalid("proxy")
            if uid in original and endpoint(p, new_settings) != endpoint(original[uid], settings):
                if uid != authorized and rows[uid]["credential_ref"]:
                    raise AppError(E.E_SYSTEM_CONFLICT)
                changed.add(uid)
        removed = original.keys() - updated.keys()
        if self.leases.keys() & (changed | removed):
            raise AppError(E.E_SYSTEM_CONFLICT)
        for uid, model in await tx.documents.active_routes():
            if (
                uid in changed
                or uid in removed
                or (uid in original and not available(updated.get(uid), model))
            ):
                raise AppError(E.E_SYSTEM_CONFLICT)

    @staticmethod
    def public(row, credentials):
        visible = {k: v for k, v in row.items() if k in Provider.model_fields}
        if row.get("local_engine") is None:
            visible.pop("local_engine", None)
        return Provider(
            **visible,
            has_api_key=bool(credentials.api_key),
            key_last4=mask_last4(credentials.api_key),
            header_names=list(credentials.headers),
        )

    async def providers(self):
        async with self.changes:
            async with self.uow() as tx:
                rows = await tx.providers.all()
            if self.config.mode != "sidecar":
                for row in rows.values():
                    row.pop("local_engine", None)
            return [
                self.public(row, await self.credentials(row["credential_ref"]))
                for row in rows.values()
            ]

    async def write_provider(self, body: ProviderWrite, uid=None):
        await self.validate_network(body)
        async with self.changes:
            async with self.uow() as tx:
                rows, providers, settings = await state(tx)
            current = require(rows, uid) if uid else None
            uid = uid or str(uuid4())
            if current and current["adapter_type"] == "llama_cpp_local" and self.leases[uid]:
                raise AppError(E.E_SYSTEM_CONFLICT)
            old_ref = current and current["credential_ref"]
            old = await self.credentials(old_ref)
            retaining = (old.api_key and body.api_key is MISSING) or (
                old.headers and body.headers is MISSING
            )
            if (
                current
                and retaining
                and endpoint(providers[uid], settings) != endpoint(body, settings)
            ):
                raise AppError(E.E_SYSTEM_CONFLICT)
            key = (
                old.api_key
                if body.api_key is MISSING
                else body.api_key and body.api_key.get_secret_value()
            )
            headers = (
                old.headers
                if body.headers is MISSING
                else {k: v.get_secret_value() for k, v in body.headers.items()}
            )
            creds = Credentials(key, headers)
            ref = old_ref
            if creds != old:
                ref = f"ai_translator:provider:{uid}:{uuid4()}" if key or headers else None
            try:
                if ref and ref != old_ref:
                    async with self.uow(write=True) as tx:
                        await tx.cleanup.queue(ref, self.now())
                    await self.secrets.put(ref, creds)
                    if await self.secrets.get(ref) != creds:
                        raise AppError(E.E_AUTH_STORE_UNAVAILABLE)
                async with self.uow(write=True) as tx:
                    rows, providers, settings = await state(tx)
                    await self.validate_state(
                        tx,
                        rows,
                        providers,
                        settings,
                        {**providers, uid: body},
                        settings,
                        provider_edit=True,
                        authorized=uid,
                    )
                    await tx.providers.save(uid, body, ref, self.now())
                    if ref:
                        await tx.cleanup.release(ref)
                    if old_ref and old_ref != ref:
                        await tx.cleanup.queue(old_ref, self.now())
                    row = (await tx.providers.all())[uid]
            finally:
                if old_ref != ref:
                    await self.cleanup()
            if current and self.retire:
                await self.retire(uid)
            return self.public(row, creds)

    async def delete_provider(self, uid):
        async with self.changes:
            async with self.uow(write=True) as tx:
                rows, providers, settings = await state(tx)
                ref = require(rows, uid)["credential_ref"]
                remaining = {k: v for k, v in providers.items() if k != uid}
                await self.validate_state(
                    tx, rows, providers, settings, remaining, settings, provider_edit=True
                )
                await tx.providers.delete(uid)
                if ref:
                    await tx.cleanup.queue(ref, self.now())
            await self.cleanup()
            if self.retire:
                await self.retire(uid)

    async def settings(self):
        async with self.uow() as tx:
            return Settings.model_validate_json(await tx.settings.get())

    async def patch(self, patch):
        async with self.changes:
            current = await self.settings()
            try:
                settings = Settings.model_validate(merge(current.model_dump(), patch.model_dump()))
            except ValidationError:
                raise invalid("settings") from None
            if settings.proxy != current.proxy:
                await self.validate_proxy(settings.proxy)
            async with self.uow(write=True) as tx:
                rows, providers, original = await state(tx)
                await self.validate_state(tx, rows, providers, original, providers, settings)
                await tx.settings.save(settings.model_dump_json(), self.now())
            if self.retire and original.proxy != settings.proxy:
                for uid, provider in providers.items():
                    if provider.proxy is None:
                        await self.retire(uid)
            return settings

    async def export(self):
        async with self.uow() as tx:
            _, providers, settings = await state(tx)
        bundle = Bundle(schema_version=1, settings=settings, providers=list(providers.values()))
        safe_export(bundle.model_dump())
        return bundle

    async def import_bundle(self, bundle: Bundle):
        safe_export(bundle.model_dump())
        await self.validate_proxy(bundle.settings.proxy)
        for p in bundle.providers:
            await self.validate_network(p)
        async with self.changes, self.uow(write=True) as tx:
            rows, providers, settings = await state(tx)
            updated = {**providers, **{p.provider_id: p for p in bundle.providers}}
            if any(
                p.adapter_type == "llama_cpp_local" and p != updated[uid] and self.leases[uid]
                for uid, p in providers.items()
            ):
                raise AppError(E.E_SYSTEM_CONFLICT)
            await self.validate_state(tx, rows, providers, settings, updated, bundle.settings)
            for p in bundle.providers:
                ref = rows.get(p.provider_id, {}).get("credential_ref")
                await tx.providers.save(p.provider_id, p, ref, self.now())
            await tx.settings.save(bundle.settings.model_dump_json(), self.now())
        if self.retire:
            for uid, provider in providers.items():
                if provider != updated[uid] or (
                    provider.proxy is None and settings.proxy != bundle.settings.proxy
                ):
                    await self.retire(uid)
        return bundle.settings
