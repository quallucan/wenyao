import hashlib
import json
import os
import re
import sys
from pathlib import Path, PureWindowsPath

from app.core.types import UUID_PATTERN

ROOT = Path(__file__).resolve().parents[2]


def private_dir(path: Path):
    if path.is_symlink() or path.is_junction():
        raise ValueError("unsafe directory")
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    if os.name == "nt":
        import ntsecuritycon as nt
        import win32api
        import win32security as sec

        token = sec.OpenProcessToken(win32api.GetCurrentProcess(), nt.TOKEN_QUERY)
        user = sec.GetTokenInformation(token, sec.TokenUser)[0]
        acl = sec.ACL()
        acl.AddAccessAllowedAceEx(sec.ACL_REVISION, 3, nt.FILE_ALL_ACCESS, user)
        sec.SetNamedSecurityInfo(
            str(path),
            sec.SE_FILE_OBJECT,
            sec.DACL_SECURITY_INFORMATION | sec.PROTECTED_DACL_SECURITY_INFORMATION,
            None,
            None,
            acl,
            None,
        )
    else:
        path.chmod(0o700)
    return path


def xdg(name: str, default: str):
    base = Path(os.environ.get("XDG_" + name + "_HOME", ""))
    return (base if base.is_absolute() else Path.home() / default) / "ai-translator"


class PlatformPaths:
    def __init__(self, root: Path | None = None):
        if root is not None:
            config = data = cache = logs = root
        elif os.name == "nt":
            config = Path(os.environ["APPDATA"]) / "AITranslator"
            data = config / "data"
            logs = cache = Path(os.environ["LOCALAPPDATA"]) / "AITranslator"
        else:
            config = xdg("CONFIG", ".config")
            data = logs = xdg("DATA", ".local/share")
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
        self.logs = private_dir(logs / "logs")
        if self.db.is_symlink():
            raise ValueError("unsafe database")

    def workspace(self, doc_id: str) -> Path:
        if not re.fullmatch(UUID_PATTERN, doc_id):
            raise ValueError("invalid workspace")
        path = self.workspaces / doc_id
        if path.resolve().parent != self.workspaces.resolve():
            raise ValueError("unsafe workspace")
        return private_dir(path)

    def resource(self, relative: str) -> Path:
        key = PureWindowsPath(relative)
        if key.anchor or ".." in key.parts or ":" in relative or not key.parts:
            raise ValueError("invalid resource")
        frozen = getattr(sys, "frozen", False) or hasattr(sys, "_MEIPASS")
        root = Path(getattr(sys, "_MEIPASS", ROOT))
        roots = [root]
        if frozen:
            roots.append(Path(sys.executable).resolve().parent)
        choices = []
        if not frozen and relative == "languages.json" and (ROOT / "pyproject.toml").is_file():
            choices.append((ROOT.parent / "shared", Path(relative)))
        for parent in roots:
            base = parent if key.parts[0] in ("tools", "assets") else parent / "assets"
            choices.append((base, Path(*key.parts)))
        for base, sub in choices:
            path = (base / sub).resolve()
            if not path.is_relative_to(base.absolute()):
                raise ValueError("resource escapes installation")
            if path.is_file():
                if frozen:
                    manifest = json.loads((root / "manifest.json").read_bytes())
                    with path.open("rb") as f:
                        name = key.as_posix().removeprefix("assets/")
                        if hashlib.file_digest(f, "sha256").hexdigest() != manifest.get(name):
                            raise ValueError("invalid resource hash")
                return path
        raise FileNotFoundError("missing bundled resource")
