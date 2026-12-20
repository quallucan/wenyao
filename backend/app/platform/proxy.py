"""Explicit platform proxy lookup. Never inherit HTTP(S)_PROXY or silently use DIRECT."""

import asyncio
import os
import subprocess


def _windows():
    from urllib.request import getproxies_registry

    return getproxies_registry().get("https")


def _gnome():
    def get(suffix, key):
        return (
            subprocess.check_output(
                ["/usr/bin/gsettings", "get", "org.gnome.system.proxy" + suffix, key],
                timeout=1,
                stderr=subprocess.DEVNULL,
                text=True,
            )
            .strip()
            .strip("'")
        )

    if get("", "mode") != "manual":
        return None
    for suffix in (".https", ".http", ".socks"):
        host = get(suffix, "host")
        if host:
            port = int(get(suffix, "port"))
            scheme = "socks5" if suffix == ".socks" else "http"
            return f"{scheme}://{host}:{port}"
    return None


async def system_proxy():
    try:
        return await asyncio.to_thread(_windows if os.name == "nt" else _gnome)
    except (OSError, subprocess.SubprocessError, ValueError):
        return None
