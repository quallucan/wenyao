"""Open a regular local file without traversing symlinks or Windows reparse points."""

import os
import re
import stat
import subprocess
import sys
from contextlib import contextmanager
from pathlib import Path, PureWindowsPath

from app.core.errors import AppError, ErrorCode, invalid

DEVICE = re.compile(r"(?i)(?:con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]|conin\$|conout\$) *(?:\..*)?")


def _canonical_macos_system_prefix(path: Path) -> Path:
    if sys.platform == "darwin" and path.parts[1:2] in (("tmp",), ("var",), ("etc",)):
        return Path("/private") / path.relative_to("/")
    return path


def _remote(path):
    if sys.platform == "darwin":
        # Check enclosing mounts before stat can trigger remote I/O.
        mounts = subprocess.check_output(["/sbin/mount"], text=True, timeout=2)
        for line in mounts.splitlines():
            location, _, flags = line.rpartition(" (")
            if flags.split(",", 1)[0].rstrip(")") in {
                "smbfs",
                "afpfs",
                "nfs",
                "webdav",
                "cifs",
                "osxfuse",
                "macfuse",
                "fusefs",
                "sshfs",
            }:
                mount = location.partition(" on ")[2]
                if mount and path.is_relative_to(mount):
                    return True
        return False
    if os.name == "nt":
        import win32file

        return win32file.GetDriveType(path.anchor) not in (
            win32file.DRIVE_FIXED,
            win32file.DRIVE_REMOVABLE,
            win32file.DRIVE_RAMDISK,
        )
    mounts = Path("/proc/self/mountinfo")
    if mounts.is_file():
        # Reject network mounts before stat() can initiate access to the server.
        for line in mounts.read_text(errors="replace").splitlines():
            info, _, fs = line.partition(" - ")
            if fs.split(" ", 1)[0] in {
                "cifs",
                "smb3",
                "smbfs",
                "nfs",
                "nfs4",
                "9p",
                "ceph",
                "fuse.sshfs",
                "davfs",
            }:
                mount = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), info.split()[4])
                if path.is_relative_to(mount):
                    return True
    return False


def local_stat(name: str) -> tuple[Path, os.stat_result]:
    denied = AppError(ErrorCode.E_AUTH_FORBIDDEN)
    path = Path(name)
    if (
        not path.is_absolute()
        or name.replace("\\", "/").startswith("//")
        or ".." in PureWindowsPath(name).parts
        or any(ord(c) < 32 for c in name)
    ):
        raise denied
    try:
        path = _canonical_macos_system_prefix(path)
        if _remote(path):
            raise denied
        for item in (*reversed(path.parents), path):
            if item.name.endswith((" ", ".")) or ":" in item.name or DEVICE.fullmatch(item.name):
                raise denied
            before = item.lstat()
            if (
                stat.S_ISLNK(before.st_mode)
                or getattr(before, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
            ):
                raise denied
        return path, before
    except (OSError, ValueError, OverflowError, subprocess.SubprocessError):
        raise denied from None


def validate_local_dir(name: str) -> Path:
    path, before = local_stat(name)
    denied = AppError(ErrorCode.E_AUTH_FORBIDDEN)
    try:
        if path.resolve(strict=True) != path:
            raise denied
    except (OSError, ValueError, RuntimeError):
        raise denied from None
    if stat.S_ISREG(before.st_mode):
        raise invalid("directory_path")
    if not stat.S_ISDIR(before.st_mode):
        raise denied
    return path


@contextmanager
def open_local(name, limit):
    denied = AppError(ErrorCode.E_AUTH_FORBIDDEN)
    path, before = local_stat(name)
    try:
        if not stat.S_ISREG(before.st_mode) or before.st_size > limit:
            raise denied
        with path.open("rb") as f:
            fd = f.fileno()
            current = os.fstat(fd)
            if not stat.S_ISREG(current.st_mode) or not os.path.samestat(before, current):
                raise denied
            if os.name == "nt":
                import ctypes
                import msvcrt

                buf = ctypes.create_unicode_buffer(32768)
                size = ctypes.windll.kernel32.GetFinalPathNameByHandleW(
                    ctypes.c_void_p(msvcrt.get_osfhandle(fd)), buf, len(buf), 0
                )
                if not 0 < size < len(buf) or Path(buf.value.removeprefix("\\\\?\\")) != path:
                    raise denied
            elif sys.platform == "darwin":
                import fcntl

                # Darwin MAXPATHLEN and Python fcntl's buffer limit are both 1024.
                raw = fcntl.fcntl(fd, 50, bytes(1024))  # F_GETPATH
                if Path(os.fsdecode(raw.split(b"\0", 1)[0])) != path:
                    raise denied
            elif (
                Path("/proc/self/fd").is_dir() and Path(os.readlink(f"/proc/self/fd/{fd}")) != path
            ):
                raise denied
            yield f, before.st_size
            after = os.fstat(fd)
            if after.st_mtime_ns != before.st_mtime_ns or after.st_size != before.st_size:
                raise denied
    except (OSError, ValueError, OverflowError):
        raise denied from None
