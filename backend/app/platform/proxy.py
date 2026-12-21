"""Explicit platform proxy lookup. Never inherit HTTP(S)_PROXY or silently use DIRECT."""

import asyncio
import os
import subprocess


def _windows():
    from urllib.request import getproxies_registry

    return getproxies_registry().get("https")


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
        return await asyncio.to_thread(_windows if os.name == "nt" else _gnome)
    except (OSError, subprocess.SubprocessError, ValueError):
        return None
