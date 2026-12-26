"""Explicit platform proxy lookup. Never inherit HTTP(S)_PROXY or silently use DIRECT."""

import asyncio
import os
import subprocess
import sys


def _windows():
    from urllib.request import getproxies_registry

    return getproxies_registry().get("https")


def _macos():
    output = subprocess.check_output(
        ["/usr/sbin/scutil", "--proxy"], timeout=1, stderr=subprocess.DEVNULL, text=True
    )
    settings = {}
    for line in output.splitlines():
        key, _, value = line.partition(":")
        settings[key.strip()] = value.strip()
    for proto in ("HTTPS", "HTTP", "SOCKS"):
        if settings.get(proto + "Enable") != "1":
            continue
        host = settings.get(proto + "Proxy", "").split("://", 1)[-1].rstrip("/")
        try:
            port = int(settings.get(proto + "Port", ""))
        except ValueError:
            continue
        if not host or not 0 < port <= 65535:
            continue
        if ":" in host and not host.startswith("["):
            host = f"[{host}]"
        scheme = "socks5" if proto == "SOCKS" else "http"
        return f"{scheme}://{host}:{port}"
    return None


def _gnome():
    env = None
    if os.environ.get("APPIMAGE") and "LD_LIBRARY_PATH" in os.environ:
        env = {k: v for k, v in os.environ.items() if k != "LD_LIBRARY_PATH"}

    def get(suffix, key):
        return (
            subprocess.check_output(
                ["/usr/bin/gsettings", "get", "org.gnome.system.proxy" + suffix, key],
                timeout=1,
                stderr=subprocess.DEVNULL,
                text=True,
                env=env,
            )
            .strip()
            .strip("'")
            .strip()
        )

    if get("", "mode") != "manual":
        return None
    for suffix in (".https", ".http", ".socks"):
        host = get(suffix, "host")
        if not host:
            continue
        for prefix in ("https://", "http://", "socks5://"):
            if host.startswith(prefix):
                host = host.removeprefix(prefix).rstrip("/")
                break
        try:
            port = int(get(suffix, "port"))
        except ValueError:
            continue
        if port <= 0:
            continue
        if ":" in host and not host.startswith("["):
            host = f"[{host}]"
        scheme = "socks5" if suffix == ".socks" else "http"
        return f"{scheme}://{host}:{port}"
    return None


async def system_proxy():
    try:
        lookup = {"win32": _windows, "darwin": _macos}.get(sys.platform, _gnome)
        return await asyncio.to_thread(lookup)
    except (OSError, subprocess.SubprocessError, ValueError):
        return None
