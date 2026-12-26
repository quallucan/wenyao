import hashlib
import json
import os
import re
import stat
import sys
from functools import cache
from pathlib import Path, PureWindowsPath
from tempfile import NamedTemporaryFile
from threading import Lock

from app.core.types import UUID_PATTERN

ROOT = Path(__file__).resolve().parents[2]


@cache
def _manifest(root: Path):
    return json.loads((root / "manifest.json").read_bytes())


_verified = {}
_verify_lock = Lock()


def _identity(stat):
    return stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns


def _verify(path: Path, digest: str):
    # Concurrent PDF exports and the warm-up share a single hash. Fail closed if
    # a verified file is subsequently replaced or modified during this process.
    with _verify_lock:
        key = path, digest
        identity = _identity(path.stat())
        if key not in _verified:
            with path.open("rb") as stream:
                if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                    raise ValueError("invalid resource hash")
            if _identity(path.stat()) != identity:
                raise ValueError("resource changed during hash")
            _verified[key] = identity
        elif _verified[key] != identity:
            raise ValueError("resource changed after hash")


def _resource_path(base: Path, sub: Path, *, quick: bool):
    path = base / sub
    if quick and os.name == "nt":
        # Resolving every Win32 handle is costly. Only accept ordinary components;
        # full verification re-resolves the path before reading or executing it.
        current = path
        while True:
            if current.name.endswith((".", " ")):
                raise ValueError("invalid resource")
            try:
                attrs = current.lstat().st_file_attributes
            except FileNotFoundError:
                return None
            if attrs & stat.FILE_ATTRIBUTE_REPARSE_POINT:
                raise ValueError("resource escapes installation")
            if current == base:
                break
            current = current.parent
        root = base.absolute()
    else:
        path = path.resolve()
        root = base.resolve()
    if not path.is_relative_to(root):
        raise ValueError("resource escapes installation")
    return path if path.is_file() else None


def private_dir(path: Path, *, portable=False):
    if path.is_symlink() or path.is_junction():
        raise ValueError("unsafe directory")
    if portable and path.is_dir():
        if os.name == "nt":
            return path  # Existing Flutter data/ and user directories retain their ACLs.
        if not path.stat().st_mode & 0o222:
            raise PermissionError("read-only directory")
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    if os.name == "nt":
        import ntsecuritycon as nt
        import pywintypes
        import win32api
        import win32security as sec

        token = sec.OpenProcessToken(win32api.GetCurrentProcess(), nt.TOKEN_QUERY)
        user = sec.GetTokenInformation(token, sec.TokenUser)[0]
        acl = sec.ACL()
        acl.AddAccessAllowedAceEx(sec.ACL_REVISION, 3, nt.FILE_ALL_ACCESS, user)
        try:
            sec.SetNamedSecurityInfo(
                str(path),
                sec.SE_FILE_OBJECT,
                sec.DACL_SECURITY_INFORMATION | sec.PROTECTED_DACL_SECURITY_INFORMATION,
                None,
                None,
                acl,
                None,
            )
        except pywintypes.error as exc:
            if portable:
                path.rmdir()
            raise PermissionError("cannot secure directory") from exc
    else:
        path.chmod(0o700)
    return path


def xdg(name: str, default: str):
    base = Path(os.environ.get("XDG_" + name + "_HOME", ""))
    return (base if base.is_absolute() else Path.home() / default) / "ai-translator"


def _local(path: Path):
    if not path.is_absolute() or str(path).startswith(("\\\\", "//")):
        return False
    if os.name == "nt":
        import win32file

        return win32file.GetDriveType(path.anchor) in (
            win32file.DRIVE_FIXED,
            win32file.DRIVE_REMOVABLE,
            win32file.DRIVE_RAMDISK,
        )
    return True


def _portable_data():
    # The override names the portable root, not the Flutter data subdirectory.
    try:
        override = os.environ.get("AI_TRANSLATOR_PORTABLE_DIR")
        if override and _local(Path(override)):
            root = Path(override)
        elif getattr(sys, "frozen", False):
            root = Path(sys.executable).resolve().parent.parent
            if not _local(root) or not (root / "portable.flag").is_file():
                return None
        else:
            return None
        root = root.resolve()
        if not _local(root):
            return None
        data = root / "data"
        for folder in (data, data / "db", data / "workspace", data / "logs"):
            private_dir(folder, portable=True)
            # os.access alone does not check NTFS ACLs or a write-protected drive.
            with NamedTemporaryFile(dir=folder) as probe:
                probe.write(b"1")
        for file in (data / "config.json", data / "db" / "app.db"):
            if file.is_symlink() or (file.exists() and not os.access(file, os.W_OK)):
                return None
        return data
    except (OSError, ValueError):
        return None


class PlatformPaths:
    def __init__(self, root: Path | None = None):
        portable = _portable_data() if root is None else None
        if portable is not None:
            self.config = portable / "config.json"
            self.db = portable / "db" / "app.db"
            self.workspaces = portable / "workspace"
            self.logs = portable / "logs"
            return
        if root is not None:
            config = data = cache = root
            logs = root / "logs"
        elif sys.platform == "darwin":
            base = Path.home() / "Library"
            config = base / "Application Support/AITranslator"
            data = config / "data"
            cache = base / "Caches/AITranslator"
            logs = base / "Logs/AITranslator"
        elif os.name == "nt":
            config = Path(os.environ["APPDATA"]) / "AITranslator"
            data = config / "data"
            cache = Path(os.environ["LOCALAPPDATA"]) / "AITranslator"
            logs = cache / "logs"
        else:
            config = xdg("CONFIG", ".config")
            data = xdg("DATA", ".local/share")
            logs = data / "logs"
            cache = xdg("CACHE", ".cache")
        if any(
            not p.is_absolute() or str(p).startswith(("\\\\", "//")) for p in (config, data, cache)
        ):
            raise ValueError("local storage required")
        if os.name == "nt":
            import win32file

            if win32file.GetDriveType(data.anchor) == win32file.DRIVE_REMOTE:
                raise ValueError("local database required")
        self.config = private_dir(config) / "config.json"
        self.db = private_dir(data) / "app.db"
        self.workspaces = private_dir(private_dir(cache) / "workspace")
        self.logs = private_dir(logs)
        if self.db.is_symlink():
            raise ValueError("unsafe database")

    def workspace(self, doc_id: str) -> Path:
        if not re.fullmatch(UUID_PATTERN, doc_id):
            raise ValueError("invalid workspace")
        path = self.workspaces / doc_id
        if path.resolve().parent != self.workspaces.resolve():
            raise ValueError("unsafe workspace")
        return private_dir(path)

    def verify_resource(self, relative: str) -> Path:
        return self.resource(relative, verify_hash=True)

    def resource(self, relative: str, *, verify_hash: bool = True) -> Path:
        key = PureWindowsPath(relative)
        if key.anchor or ".." in key.parts or ":" in relative or not key.parts:
            raise ValueError("invalid resource")
        frozen = getattr(sys, "frozen", False) or hasattr(sys, "_MEIPASS")
        root = Path(getattr(sys, "_MEIPASS", ROOT))
        roots = [root]
        if frozen:
            roots.append(Path(sys.executable).absolute().parent)
        choices = []
        if not frozen and relative == "languages.json" and (ROOT / "pyproject.toml").is_file():
            choices.append((ROOT.parent / "shared", Path(relative)))
        for parent in roots:
            base = parent if key.parts[0] in ("tools", "assets") else parent / "assets"
            choices.append((base, Path(*key.parts)))
        for base, sub in choices:
            path = _resource_path(base, sub, quick=frozen and not verify_hash)
            if path is not None:
                if frozen:
                    name = key.as_posix().removeprefix("assets/")
                    digest = _manifest(root).get(name)
                    if not isinstance(digest, str):
                        raise ValueError("missing resource hash")
                    if verify_hash:
                        _verify(path, digest)
                return path
        raise FileNotFoundError("missing bundled resource")
