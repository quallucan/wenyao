"""One verified origin per revision. DNS is checked on each dispatch, never by the proxy."""

import asyncio
from contextlib import asynccontextmanager
from dataclasses import dataclass, field
from urllib.parse import urlsplit

import httpcore
import httpx

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.platform.network import address, check_endpoint, normalize, resolve
from app.platform.proxy import system_proxy

LIMITS = httpx.Limits(max_connections=16, max_keepalive_connections=8, keepalive_expiry=30.0)


def timeout(seconds):
    return httpx.Timeout(connect=5, write=15, pool=3, read=seconds)


async def pin(url, local, config, resolver, *, proxy=False, via_proxy=False):
    try:
        addresses = await check_endpoint(
            url, local, config, resolver, proxy=proxy, connecting=True, via_proxy=via_proxy
        )
    except AppError as exc:
        if exc.code != E.E_VALIDATION_SCHEMA_ERROR:
            raise
        raise AppError(E.E_NETWORK_PROXY_ERROR if proxy else E.E_AUTH_FORBIDDEN) from None
    # Prefer IPv4 (including mapped answers) before any IPv6-only TUN route.
    # Select once before dispatch, never replay a potentially billable POST.
    return str(min(map(address, addresses), key=lambda ip: (ip.version, int(ip))))


class TunnelStream(httpcore.AsyncNetworkStream):
    """CONNECT must target the numeric IP but TLS must authenticate the original host.

    httpcore HTTP CONNECT ignores sni_hostname, unlike its direct and SOCKS paths.
    The first TLS layer of an HTTPS proxy still authenticates the proxy itself.
    """

    def __init__(self, stream, origin, proxy_tls):
        self.stream = stream
        self.origin = origin
        self.proxy_tls = proxy_tls

    async def start_tls(self, ssl_context, server_hostname=None, timeout=None):
        stream = await self.stream.start_tls(
            ssl_context, server_hostname if self.proxy_tls else self.origin, timeout
        )
        return TunnelStream(stream, self.origin, False)

    async def read(self, max_bytes, timeout=None):
        return await self.stream.read(max_bytes, timeout)

    async def write(self, buffer, timeout=None):
        await self.stream.write(buffer, timeout)

    async def aclose(self):
        await self.stream.aclose()

    def get_extra_info(self, info):
        return self.stream.get_extra_info(info)


class ProxyBackend(httpcore.AnyIOBackend):
    def __init__(self, url, origin, config, resolver):
        self.url = url
        self.origin = origin
        self.config = config
        self.resolver = resolver

    async def connect_tcp(self, host, port, **kwargs):
        ip = await pin(self.url, False, self.config, self.resolver, proxy=True)
        stream = await super().connect_tcp(ip, port, **kwargs)
        return TunnelStream(stream, self.origin, self.url.startswith("https:"))


class ProxyTransport(httpx.AsyncHTTPTransport):
    """Use httpx's request/error bridge with httpcore's explicit backend injection."""

    def __init__(self, url, origin, config, resolver):
        options = {
            "proxy_url": url,
            "network_backend": ProxyBackend(url, origin, config, resolver),
            "ssl_context": httpx.create_ssl_context(trust_env=False),
            "http2": True,
            "max_connections": 16,
            "max_keepalive_connections": 8,
            "keepalive_expiry": 30.0,
        }
        if url.startswith("socks5:"):
            self._pool = httpcore.AsyncSOCKSProxy(**options)
        else:
            if url.startswith("https:"):
                options["proxy_ssl_context"] = httpx.create_ssl_context(trust_env=False)
            self._pool = httpcore.AsyncHTTPProxy(**options)


class PinnedTransport(httpx.AsyncBaseTransport):
    def __init__(self, provider, proxy, config, resolver, transport=None):
        self.base = provider.base_url
        self.local = provider.is_local
        self.origin = httpx.URL(self.base)
        self.resolver = resolver
        self.config = config
        self.proxy = proxy
        self.inner = transport or (
            ProxyTransport(proxy, self.origin.raw_host.decode(), config, resolver)
            if proxy
            else httpx.AsyncHTTPTransport(http2=True, verify=True, limits=LIMITS, trust_env=False)
        )

    async def handle_async_request(self, request):
        url = request.url
        if (url.scheme, url.netloc) != (
            self.origin.scheme,
            self.origin.netloc,
        ) or not url.path.startswith(self.origin.path.rstrip("/") + "/"):
            raise AppError(E.E_AUTH_FORBIDDEN)
        ip = await pin(
            self.base, self.local, self.config, self.resolver, via_proxy=bool(self.proxy)
        )
        request.headers["host"] = self.origin.netloc.decode("ascii")
        request.headers.pop("cookie", None)
        # Keep the original request URL for httpx cookie handling; never send cookies.
        # httpcore forwards request extensions to the proxy's CONNECT request too.
        # Set SNI here only on direct connections. TunnelStream handles the inner TLS.
        extensions = request.extensions.copy()
        if self.proxy:
            extensions.pop("sni_hostname", None)
        else:
            extensions["sni_hostname"] = self.origin.raw_host.decode("ascii")
        pinned = httpx.Request(
            request.method,
            url.copy_with(host=ip),
            headers=request.headers,
            stream=request.stream,
            extensions=extensions,
        )
        return await self.inner.handle_async_request(pinned)

    async def aclose(self):
        await self.inner.aclose()


@dataclass
class Lease:
    client: httpx.AsyncClient
    proxy: str | None
    no_usage: set[str] = field(default_factory=set)
    count: int = 0
    draining: bool = False

    @asynccontextmanager
    async def request(self, method, url, seconds, **kwargs):
        try:
            async with (
                asyncio.timeout(3 * seconds),
                self.client.stream(method, url, timeout=timeout(seconds), **kwargs) as response,
            ):
                if response.is_redirect:
                    raise AppError(E.E_AUTH_FORBIDDEN)
                if response.status_code == 407:
                    raise AppError(E.E_NETWORK_PROXY_ERROR)
                yield response
        except httpx.ConnectTimeout:
            raise AppError(E.E_NETWORK_PROXY_ERROR if self.proxy else E.E_NETWORK_TIMEOUT) from None
        except (TimeoutError, httpx.TimeoutException):
            raise AppError(E.E_NETWORK_TIMEOUT) from None
        except httpx.ProxyError:
            raise AppError(E.E_NETWORK_PROXY_ERROR) from None
        except httpx.RemoteProtocolError:
            raise AppError(
                E.E_NETWORK_PROXY_ERROR if self.proxy else E.E_LLM_PROTOCOL_ERROR
            ) from None
        except (httpx.HTTPError, OSError):
            raise AppError(
                E.E_NETWORK_PROXY_ERROR if self.proxy else E.E_NETWORK_UNREACHABLE
            ) from None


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
            return None
        if provider.is_local:
            raise AppError(E.E_AUTH_FORBIDDEN)
        try:
            url = proxy.url if proxy.mode == "manual" else await self.proxy_resolver()
            if not url:
                raise ValueError("unavailable")
            url = normalize(url, proxy=True)
            if urlsplit(url).scheme not in ("http", "https", "socks5"):
                raise ValueError("unsupported")
            await pin(url, False, self.config, self.resolver, proxy=True)
            return url
        except (ValueError, OSError):
            raise AppError(E.E_NETWORK_PROXY_ERROR) from None

    @asynccontextmanager
    async def lease(self, provider, revision, proxy):
        url = await self._proxy(provider, proxy)
        if self.closed:
            raise AppError(E.E_SYSTEM_UNAVAILABLE)
        uid = provider.provider_id
        key = (uid, revision, (proxy.mode, url), "verify")
        # The table swap and lease count are atomic on the event loop (no await).
        previous = self.current.get(uid)
        old = None
        if not previous or previous[0] != key:
            mock = self.transport_factory(url) if self.transport_factory else None
            transport = PinnedTransport(provider, url, self.config, self.resolver, mock)
            client = httpx.AsyncClient(
                transport=transport,
                http2=True,
                trust_env=False,
                limits=LIMITS,
                follow_redirects=False,
            )
            lease = Lease(client, url)
            self.current[uid] = (key, lease)
            if previous:
                old = previous[1]
                old.draining = True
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
