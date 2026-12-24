"""One verified origin per revision. DNS is checked on each dispatch, never by the proxy."""

import asyncio
from contextlib import AsyncExitStack, asynccontextmanager
from dataclasses import dataclass, field

import httpcore
import httpx

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.llm.pool import HttpPool
from app.platform.network import address, check_endpoint, is_tun_fake_ip

__all__ = ["HttpPool", "TunnelStream"]

LIMITS = httpx.Limits(max_connections=16, max_keepalive_connections=8, keepalive_expiry=30.0)


def timeout(seconds):
    return httpx.Timeout(connect=15, write=15, pool=5, read=seconds)


async def resolve_pin_addresses(
    url, local, config, resolver, *, proxy=False, via_proxy=False, local_proxy=False
):
    try:
        return await check_endpoint(
            url,
            local,
            config,
            resolver,
            proxy=proxy,
            connecting=True,
            via_proxy=via_proxy,
            local_proxy=local_proxy,
        )
    except AppError as exc:
        if exc.code != E.E_VALIDATION_SCHEMA_ERROR:
            raise
        raise AppError(E.E_NETWORK_PROXY_ERROR if proxy else E.E_AUTH_FORBIDDEN) from None


async def pin(url, local, config, resolver, *, proxy=False, via_proxy=False, local_proxy=False):
    addresses = await resolve_pin_addresses(
        url,
        local,
        config,
        resolver,
        proxy=proxy,
        via_proxy=via_proxy,
        local_proxy=local_proxy,
    )
    # Prefer real public IPs before synthetic TUN answers, and IPv4 before IPv6.
    # Select once before dispatch, never replay a potentially billable POST.
    return str(
        min(map(address, addresses), key=lambda ip: (is_tun_fake_ip(ip), ip.version, int(ip)))
    )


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
            "http2": False,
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
    def __init__(self, provider, proxy, config, resolver, transport=None, *, local_proxy=False):
        self.base = provider.base_url
        self.local = provider.is_local
        self.origin = httpx.URL(self.base)
        self.resolver = resolver
        self.config = config
        self.proxy = proxy
        self.local_proxy = bool(proxy and local_proxy)
        self.inner = transport or (
            ProxyTransport(proxy, self.origin.raw_host.decode(), config, resolver)
            if proxy
            else httpx.AsyncHTTPTransport(http2=False, verify=True, limits=LIMITS, trust_env=False)
        )

    async def handle_async_request(self, request):
        url = request.url
        if (url.scheme, url.netloc) != (
            self.origin.scheme,
            self.origin.netloc,
        ) or not url.path.startswith(self.origin.path.rstrip("/") + "/"):
            raise AppError(E.E_AUTH_FORBIDDEN)
        addresses = await resolve_pin_addresses(
            self.base,
            self.local,
            self.config,
            self.resolver,
            via_proxy=bool(self.proxy),
            local_proxy=self.local_proxy,
        )
        parsed_ips = [address(item) for item in addresses]
        if self.proxy and self.local_proxy and all(is_tun_fake_ip(ip) for ip in parsed_ips):
            # Local loopback proxy alongside workstation TUN fake-IP DNS: send
            # the verified public hostname to the local proxy while TunnelStream
            # strictly authenticates TLS against self.origin.
            target_host = self.origin.raw_host.decode("ascii")
        else:
            target_host = str(
                min(parsed_ips, key=lambda ip: (is_tun_fake_ip(ip), ip.version, int(ip)))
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
            url.copy_with(host=target_host),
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
    no_thinking: set[str] = field(default_factory=set)
    max_output_cap: dict[str, int] = field(default_factory=dict)
    count: int = 0
    draining: bool = False
    warmed: bool = False

    @asynccontextmanager
    async def request(self, method, url, seconds, **kwargs):
        try:
            async with asyncio.timeout(3 * seconds), AsyncExitStack() as stack:
                # Only retry a cold connection before headers, never a response body.
                for attempt in range(2):
                    try:
                        response = await stack.enter_async_context(
                            self.client.stream(method, url, timeout=timeout(seconds), **kwargs)
                        )
                        self.warmed = True
                        break
                    except (httpx.ConnectTimeout, httpx.RemoteProtocolError):
                        if attempt or self.warmed:
                            raise
                        await asyncio.sleep(0.1)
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


def new_lease(provider, url, config, resolver, mock, *, local_proxy=False):
    transport = PinnedTransport(
        provider, url, config, resolver, mock, local_proxy=local_proxy
    )
    client = httpx.AsyncClient(
        transport=transport,
        http2=False,
        trust_env=False,
        limits=LIMITS,
        follow_redirects=False,
    )
    return Lease(client, url)
