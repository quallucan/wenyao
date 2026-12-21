"""Outbound admission policy, also to be applied on each new transport resolution."""

import asyncio
import re
import socket
from ipaddress import ip_address, ip_network
from urllib.parse import urlsplit, urlunsplit

import idna

from app.core.errors import AppError, ErrorCode, invalid

TUN_FAKE_IP_NETWORKS = (ip_network("198.18.0.0/15"), ip_network("2001:2::/48"))


def is_tun_fake_ip(ip):
    return any(ip in network for network in TUN_FAKE_IP_NETWORKS)


def address(host):
    try:
        ip = ip_address(host)
    except ValueError:
        return None
    return getattr(ip, "ipv4_mapped", None) or ip


def public(ip):
    return (
        ip.is_global
        and not is_tun_fake_ip(ip)
        and not ip.is_multicast
        and not ip.is_reserved
        and not ip.is_unspecified
        and not ip.is_link_local
    )


def normalize(url: str, *, local=False, proxy=False):
    if re.search(r"[\x00-\x20\x7f\\?#%@]", url):
        raise ValueError("unsafe URL")
    p = urlsplit(url)
    schemes = {"http", "https", "socks5"} if proxy else {"http", "https"} if local else {"https"}
    if (
        p.scheme not in schemes
        or not p.hostname
        or p.port == 0
        or p.netloc.endswith(":")
        or any(x in {".", ".."} for x in p.path.split("/"))
        or "//" in p.path
        or (proxy and p.path not in ("", "/"))
    ):
        raise ValueError("unsafe endpoint")
    host = p.hostname
    ip = address(host)
    if not ip:
        host = idna.encode(host, uts46=True, std3_rules=True).decode("ascii")
        if host.endswith(".") or re.fullmatch(
            r"(?:0x[0-9a-f]+|[0-9]+)(?:\.(?:0x[0-9a-f]+|[0-9]+))*", host
        ):
            raise ValueError("ambiguous host")
    if (
        ":" in p.netloc
        and p.netloc.startswith("[")
        and not re.fullmatch(r"\[[0-9a-fA-F:.]+\](?::[0-9]+)?", p.netloc)
    ):
        raise ValueError("invalid address")
    if not proxy:
        if local and not (ip.is_loopback if ip else host == "localhost"):
            raise ValueError("loopback required")
        if not local and (
            not public(ip) if ip else host == "localhost" or host.endswith(".localhost")
        ):
            raise ValueError("public endpoint required")
    host = f"[{host}]" if ":" in host else host
    if p.port and p.port != {"http": 80, "https": 443}.get(p.scheme):
        host += ":" + str(p.port)
    return urlunsplit((p.scheme, host, p.path.rstrip("/"), "", ""))


async def resolve(host, port):
    records = await asyncio.get_running_loop().getaddrinfo(host, port, type=socket.SOCK_STREAM)
    return {record[4][0] for record in records}


async def check_endpoint(
    url,
    local,
    config,
    resolver=resolve,
    *,
    proxy=False,
    connecting=False,
    via_proxy=False,
    local_proxy=False,
):
    p = urlsplit(url)
    host = p.hostname
    port = p.port or {"http": 80, "https": 443, "socks5": 1080}[p.scheme]
    field = "proxy" if proxy else "base_url"
    literal = address(host)
    # Only the workstation's TUN (or a loopback proxy running on the same
    # workstation) can interpret synthetic DNS answers. Never allow them as
    # configured literals, proxy endpoints, or remote proxy destinations.
    allow_tun = (
        config.mode == "sidecar"
        and not local
        and not proxy
        and (not via_proxy or local_proxy)
        and literal is None
        and p.scheme == "https"
    )
    try:
        async with asyncio.timeout(5):
            addresses = {host} if literal is not None else await resolver(host, port)
    except OSError as exc:
        if connecting:
            code = (
                ErrorCode.E_NETWORK_TIMEOUT
                if isinstance(exc, TimeoutError)
                else ErrorCode.E_NETWORK_UNREACHABLE
            )
            raise AppError(ErrorCode.E_NETWORK_PROXY_ERROR if proxy else code) from None
        raise invalid(field) from None
    if not addresses:
        raise invalid(field)
    for item in addresses:
        ip = address(item)
        if ip is None or (port == config.port and (ip.is_loopback or ip == address(config.host))):
            raise invalid(field)
        if local:
            allowed = ip.is_loopback
        else:
            allowed = public(ip) or (proxy and ip.is_loopback) or (allow_tun and is_tun_fake_ip(ip))
        if not allowed:
            raise invalid(field)
    return addresses
