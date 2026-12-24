"""Manage client lifetimes without loading the HTTP stack until the first lease."""

from contextlib import asynccontextmanager
from urllib.parse import urlsplit

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.platform.network import address, normalize, resolve
from app.platform.proxy import system_proxy


class HttpPool:
    def __init__(
        self, config, resolver=resolve, *, transport_factory=None, proxy_resolver=system_proxy
    ):
        self.config = config
        self.resolver = resolver
        self.proxy_resolver = proxy_resolver
        self.transport_factory = transport_factory
        self.current = {}
        self.closed = False

    async def _proxy(self, provider, proxy):
        if proxy.mode == "direct":
            return None, False
        if provider.is_local:
            raise AppError(E.E_AUTH_FORBIDDEN)
        from .transport import resolve_pin_addresses

        try:
            url = proxy.url if proxy.mode == "manual" else await self.proxy_resolver()
            if not url:
                raise ValueError("unavailable")
            url = normalize(url, proxy=True)
            if urlsplit(url).scheme not in ("http", "https", "socks5"):
                raise ValueError("unsupported")
            proxy_addrs = await resolve_pin_addresses(
                url, False, self.config, self.resolver, proxy=True
            )
            local_proxy = all(address(item).is_loopback for item in proxy_addrs)
            return url, local_proxy
        except (ValueError, OSError):
            raise AppError(E.E_NETWORK_PROXY_ERROR) from None

    @asynccontextmanager
    async def lease(self, provider, revision, proxy):
        from .transport import new_lease

        url, local_proxy = await self._proxy(provider, proxy)
        if self.closed:
            raise AppError(E.E_SYSTEM_UNAVAILABLE)
        uid = provider.provider_id
        endpoint = (provider.base_url, provider.adapter_type)
        key = (uid, revision, (proxy.mode, url, local_proxy), endpoint)
        # The table swap and lease count are atomic on the event loop (no await).
        previous = self.current.get(uid)
        old = None
        if not previous or previous[0] != key:
            mock = self.transport_factory(url) if self.transport_factory else None
            lease = new_lease(
                provider, url, self.config, self.resolver, mock, local_proxy=local_proxy
            )
            self.current[uid] = (key, lease)
            if previous:
                old = previous[1]
                old.draining = True
                if previous[0][-1] == endpoint:
                    lease.no_usage.update(old.no_usage)
                    lease.no_thinking.update(old.no_thinking)
                    lease.max_output_cap.update(old.max_output_cap)
        else:
            lease = previous[1]
        lease.count += 1
        try:
            if old and not old.count:
                await old.client.aclose()
            yield lease
        finally:
            lease.count -= 1
            if lease.draining and not lease.count:
                await lease.client.aclose()

    async def retire(self, uid):
        entry = self.current.pop(uid, None)
        if entry:
            lease = entry[1]
            lease.draining = True
            if not lease.count:
                await lease.client.aclose()

    async def aclose(self):
        self.closed = True
        for uid in tuple(self.current):
            await self.retire(uid)
