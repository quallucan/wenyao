"""Provision release resources on Windows. Run before packaging, never at runtime."""

import hashlib
import io
import os
import shutil
import subprocess
import tarfile
import zipfile
from pathlib import Path

from resource_manifest import build

ROOT = Path(__file__).resolve().parents[1]


def get(url, digest):
    data = subprocess.check_output(
        ["curl", "-fsSL", "--proto", "=https", "--retry", "3", "--max-time", "180", url]
    )
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("Resource checksum mismatch: " + url)
    return data


def main():
    tools = ROOT / "tools"
    fonts = ROOT / "assets/fonts"
    package = ROOT / "assets/packages/preview/mitex/0.2.8"
    for folder in (tools, fonts, package):
        folder.mkdir(parents=True, exist_ok=True)
    windows = Path(os.environ.get("WINDIR", r"C:\Windows"))
    for name in ("NotoSerifSC-VF.ttf", "NotoSansSC-VF.ttf"):
        shutil.copyfile(windows / "Fonts" / name, fonts / name)
    math = (
        Path(os.environ.get("TEXMF_DIST", r"C:\texlive\2023\texmf-dist"))
        / "fonts/opentype/public/newcomputermodern/NewCMMath-Regular.otf"
    )
    shutil.copyfile(math, fonts / math.name)
    (fonts / "JetBrainsMono-Regular.ttf").write_bytes(
        get(
            "https://raw.githubusercontent.com/JetBrains/JetBrainsMono/v2.304/fonts/ttf/JetBrainsMono-Regular.ttf",
            "a0bf60ef0f83c5ed4d7a75d45838548b1f6873372dfac88f71804491898d138f",
        )
    )
    data = get(
        "https://packages.typst.org/preview/mitex-0.2.8.tar.gz",
        "0d61f11a20d340470bd7de8bc7cf2dd3e3815381f073fd69fd975689f9f7d31c",
    )
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        archive.extractall(package, filter="data")
    data = get(
        "https://github.com/typst/typst/releases/download/v0.15.1/typst-x86_64-pc-windows-msvc.zip",
        "19ce3551153c2fe7ee9fa2f95208310c8f4d3209fedb699e0333faf8913f6736",
    )
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        binary = tools / "typst.exe"
        binary.write_bytes(archive.read("typst-x86_64-pc-windows-msvc/typst.exe"))
    subprocess.run([binary, "--version"], check=True)
    build(ROOT)
    print("Verified Typst, MiTeX 0.2.8 and four fonts; wrote manifest.json")


if __name__ == "__main__":
    main()
