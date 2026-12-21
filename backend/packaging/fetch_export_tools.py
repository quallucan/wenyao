"""Provision release resources on Windows and Linux. Run before packaging, never at runtime."""

import hashlib
import io
import os
import shutil
import stat
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path

from resource_manifest import build

ROOT = Path(__file__).resolve().parents[1]

MITEX_URL = "https://packages.typst.org/preview/mitex-0.2.8.tar.gz"
MITEX_SHA256 = "0d61f11a20d340470bd7de8bc7cf2dd3e3815381f073fd69fd975689f9f7d31c"

TYPST_WINDOWS_URL = (
    "https://github.com/typst/typst/releases/download/v0.15.1/typst-x86_64-pc-windows-msvc.zip"
)
TYPST_WINDOWS_SHA256 = "19ce3551153c2fe7ee9fa2f95208310c8f4d3209fedb699e0333faf8913f6736"

TYPST_LINUX_URL = (
    "https://github.com/typst/typst/releases/download/v0.15.1/typst-x86_64-unknown-linux-musl.tar.xz"
)
TYPST_LINUX_SHA256 = "a6d077d0a95eed5a2eba715b2dae06be954f624ccbf85758a03f389ded33118c"

FONT_DOWNLOADS = {
    "NotoSerifSC-VF.ttf": (
        "https://raw.githubusercontent.com/google/fonts/main/ofl/notoserifsc/NotoSerifSC%5Bwght%5D.ttf",
        "050080d9255a86808f2945bffac582b31ef32bc36411ce29563b4961670c66f9",
    ),
    "NotoSansSC-VF.ttf": (
        "https://raw.githubusercontent.com/google/fonts/main/ofl/notosanssc/NotoSansSC%5Bwght%5D.ttf",
        "a3041811a78c361b1de50f953c805e0244951c21c5bd412f7232ef0d899af0da",
    ),
    "NewCMMath-Regular.otf": (
        "https://mirrors.ctan.org/fonts/newcomputermodern/otf/NewCMMath-Regular.otf",
        "d66ac1cc91c55c24d3636ae2df1238076debdff51841f9893fc5419cc2df3df7",
    ),
    "JetBrainsMono-Regular.ttf": (
        "https://raw.githubusercontent.com/JetBrains/JetBrainsMono/v2.304/fonts/ttf/JetBrainsMono-Regular.ttf",
        "a0bf60ef0f83c5ed4d7a75d45838548b1f6873372dfac88f71804491898d138f",
    ),
}


def get(url: str, digest: str | None = None) -> bytes:
    data = subprocess.check_output(
        ["curl", "-fsSL", "--proto", "=https", "--retry", "3", "--max-time", "180", url]
    )
    if digest and hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("Resource checksum mismatch: " + url)
    return data


def _provision_fonts(fonts: Path) -> None:
    windows = Path(os.environ.get("WINDIR", r"C:\Windows")) / "Fonts"
    texlive_math = (
        Path(os.environ.get("TEXMF_DIST", r"C:\texlive\2023\texmf-dist"))
        / "fonts/opentype/public/newcomputermodern/NewCMMath-Regular.otf"
    )
    local_candidates = {
        "NotoSerifSC-VF.ttf": [windows / "NotoSerifSC-VF.ttf"],
        "NotoSansSC-VF.ttf": [windows / "NotoSansSC-VF.ttf"],
        "NewCMMath-Regular.otf": [
            texlive_math,
            Path("/usr/share/texmf/fonts/opentype/public/newcomputermodern/NewCMMath-Regular.otf"),
            Path("/usr/share/fonts/opentype/newcomputermodern/NewCMMath-Regular.otf"),
        ],
        "JetBrainsMono-Regular.ttf": [],
    }
    for name, (url, digest) in FONT_DOWNLOADS.items():
        target = fonts / name
        if target.is_file() and target.stat().st_size > 0:
            continue
        copied = False
        for candidate in local_candidates.get(name, ()):
            if candidate.is_file():
                shutil.copyfile(candidate, target)
                copied = True
                break
        if not copied:
            target.write_bytes(get(url, digest))


def _provision_mitex(package: Path) -> None:
    if (package / "mitex.wasm").is_file() and (package / "typst.toml").is_file():
        return
    data = get(MITEX_URL, MITEX_SHA256)
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        archive.extractall(package, filter="data")


def _provision_typst(tools: Path, platform_name: str) -> Path:
    if platform_name == "win32":
        binary = tools / "typst.exe"
        if not binary.is_file():
            data = get(TYPST_WINDOWS_URL, TYPST_WINDOWS_SHA256)
            with zipfile.ZipFile(io.BytesIO(data)) as archive:
                binary.write_bytes(archive.read("typst-x86_64-pc-windows-msvc/typst.exe"))
        return binary
    if platform_name.startswith("linux"):
        binary = tools / "typst"
        if not binary.is_file():
            data = get(TYPST_LINUX_URL, TYPST_LINUX_SHA256)
            with tarfile.open(fileobj=io.BytesIO(data), mode="r:xz") as archive:
                member = archive.getmember("typst-x86_64-unknown-linux-musl/typst")
                extracted = archive.extractfile(member)
                if extracted is None:
                    raise ValueError("Missing typst binary in Linux tarball")
                binary.write_bytes(extracted.read())
            binary.chmod(binary.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        return binary
    raise RuntimeError(f"Unsupported platform for Typst provisioning: {platform_name}")


def main(platform_name: str | None = None):
    target_platform = platform_name or sys.platform
    tools = ROOT / "tools"
    fonts = ROOT / "assets/fonts"
    package = ROOT / "assets/packages/preview/mitex/0.2.8"
    for folder in (tools, fonts, package):
        folder.mkdir(parents=True, exist_ok=True)
    _provision_fonts(fonts)
    _provision_mitex(package)
    binary = _provision_typst(tools, target_platform)
    if target_platform == sys.platform:
        subprocess.run([str(binary), "--version"], check=True)
    build(ROOT)
    print(f"Verified Typst ({target_platform}), MiTeX 0.2.8 and four fonts; wrote manifest.json")


if __name__ == "__main__":
    main()
