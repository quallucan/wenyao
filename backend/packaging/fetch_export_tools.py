"""Provision release resources on Windows, macOS and Linux. Run before packaging, never at runtime."""

import argparse
import hashlib
import io
import os
import platform
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path, PurePosixPath
from tempfile import TemporaryDirectory

from resource_manifest import build

ROOT = Path(__file__).resolve().parents[1]

MITEX_URL = "https://packages.typst.org/preview/mitex-0.2.8.tar.gz"
MITEX_SHA256 = "0d61f11a20d340470bd7de8bc7cf2dd3e3815381f073fd69fd975689f9f7d31c"

TYPST_WINDOWS_URL = (
    "https://github.com/typst/typst/releases/download/v0.15.1/typst-x86_64-pc-windows-msvc.zip"
)
TYPST_WINDOWS_SHA256 = "19ce3551153c2fe7ee9fa2f95208310c8f4d3209fedb699e0333faf8913f6736"

TYPST_LINUX_URL = "https://github.com/typst/typst/releases/download/v0.15.1/typst-x86_64-unknown-linux-musl.tar.xz"
TYPST_LINUX_SHA256 = "a6d077d0a95eed5a2eba715b2dae06be954f624ccbf85758a03f389ded33118c"

TYPST_MACOS = {
    "arm64": ("aarch64", "48f62ed034aa3a7978309579ac6ca00045e2ef0da73114e8af27cfd8e74dc05a"),
    "x86_64": ("x86_64", "7f9fdd9584866245de9a79e0add8f9236fae6f40a8a45e2c4771ccc14db4e0fa"),
}
LLAMA_VARIANTS = ("standard", "cuda", "metal", "none")


def _mac_arch(arch=None):
    machine = (arch or platform.machine()).lower()
    if machine in ("arm64", "aarch64"):
        return "arm64"
    if machine in ("x86_64", "amd64"):
        return "x86_64"
    raise ValueError(f"Unsupported macOS architecture: {machine}")


def default_llama_variant(platform_name=None, arch=None):
    if (platform_name or sys.platform) == "darwin":
        return "metal" if _mac_arch(arch) == "arm64" else "none"
    return "standard"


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
        (
            "https://mirrors.mit.edu/CTAN/fonts/newcomputermodern/otf/NewCMMath-Regular.otf",
            "https://ctan.math.illinois.edu/fonts/newcomputermodern/otf/NewCMMath-Regular.otf",
            "https://ftp.fau.de/ctan/fonts/newcomputermodern/otf/NewCMMath-Regular.otf",
            "https://mirrors.ctan.org/fonts/newcomputermodern/otf/NewCMMath-Regular.otf",
        ),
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


def get_any(urls: str | tuple[str, ...], digest: str) -> bytes:
    if isinstance(urls, str):
        return get(urls, digest)
    for url in urls[:-1]:
        try:
            return get(url, digest)
        except (subprocess.CalledProcessError, ValueError):
            continue
    return get(urls[-1], digest)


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
    for name, (urls, digest) in FONT_DOWNLOADS.items():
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
            target.write_bytes(get_any(urls, digest))


def _provision_mitex(package: Path) -> None:
    if (package / "mitex.wasm").is_file() and (package / "typst.toml").is_file():
        return
    data = get(MITEX_URL, MITEX_SHA256)
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        archive.extractall(package, filter="data")


def _provision_typst(tools: Path, platform_name: str, arch: str | None = None) -> Path:
    if platform_name == "win32":
        binary = tools / "typst.exe"
        if not binary.is_file():
            data = get(TYPST_WINDOWS_URL, TYPST_WINDOWS_SHA256)
            with zipfile.ZipFile(io.BytesIO(data)) as archive:
                binary.write_bytes(archive.read("typst-x86_64-pc-windows-msvc/typst.exe"))
        return binary
    if platform_name.startswith("linux") or platform_name == "darwin":
        binary = tools / "typst"
        # Both Mac architectures share a destination; never reuse a different slice.
        if platform_name == "darwin" or not binary.is_file():
            if platform_name == "darwin":
                cpu, digest = TYPST_MACOS[_mac_arch(arch)]
                folder = f"typst-{cpu}-apple-darwin"
                url = f"https://github.com/typst/typst/releases/download/v0.15.1/{folder}.tar.xz"
            else:
                folder = "typst-x86_64-unknown-linux-musl"
                url, digest = TYPST_LINUX_URL, TYPST_LINUX_SHA256
            data = get(url, digest)
            with tarfile.open(fileobj=io.BytesIO(data), mode="r:xz") as archive:
                member = archive.getmember(f"{folder}/typst")
                extracted = archive.extractfile(member)
                if extracted is None:
                    raise ValueError("Missing typst binary in tarball")
                binary.write_bytes(extracted.read())
            binary.chmod(binary.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        return binary
    raise RuntimeError(f"Unsupported platform for Typst provisioning: {platform_name}")


LLAMA_RELEASE = "b13689"
LLAMA_ARCHIVES = {
    ("darwin", "metal"): (
        "llama-b13689-bin-macos-arm64.tar.gz",
        "f32c2a356a543af62a5b0ac607fed704271279d1dba05ce4650268f40adb0a19",
    ),
    ("win32", "vulkan"): (
        "llama-b13689-bin-win-vulkan-x64.zip",
        "3511cbf8e60bcaa85bc11d5ad52ac5f1524992f76ff96f260975c1d8215c00f5",
    ),
    ("win32", "cuda"): (
        "llama-b13689-bin-win-cuda-12.4-x64.zip",
        "f389291623dfdc36f42696112aa26e68e70a27a183c82307827df29c296a202d",
    ),
    ("win32", "cudart"): (
        "cudart-llama-bin-win-cuda-12.4-x64.zip",
        "8c79a9b226de4b3cacfd1f83d24f962d0773be79f1e7b75c6af4ded7e32ae1d6",
    ),
    ("linux", "vulkan"): (
        "llama-b13689-bin-ubuntu-vulkan-x64.tar.gz",
        "83cf4b986f4c8d05b0318ed838b5175612177a0aebcaa277c7bf457f46ae5b8c",
    ),
    ("linux", "cuda"): (
        "llama-b13689-bin-ubuntu-cuda-12.8-x64.tar.gz",
        "ffa0bc3461b9b395b26bacfe1eae9510725985e4f11042863e1df27ca1d423c0",
    ),
    ("linux", "cudart"): (
        "cudart-llama-b13689-bin-ubuntu-cuda-12.8-x64.tar.gz",
        "69ce15cf83e070d65208ad14df7edf9944b88873cf4e4c33c43f17541d2dc512",
    ),
}


def _llama_archive(platform_name, part):
    name, digest = LLAMA_ARCHIVES[platform_name, part]
    path = ROOT / "build/llama-cache" / name
    path.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=path.parent) as temp:
        source = path if path.is_file() else Path(temp) / name
        if source != path:
            url = f"https://github.com/ggml-org/llama.cpp/releases/download/{LLAMA_RELEASE}/{name}"
            subprocess.run(
                [
                    "curl",
                    "-fsSL",
                    "--proto",
                    "=https",
                    "--retry",
                    "3",
                    "--max-time",
                    "900",
                    "-o",
                    str(source),
                    url,
                ],
                check=True,
            )
        with source.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                raise ValueError(f"Resource checksum mismatch: {name}")
        if source != path:
            source.replace(path)
    return path


def _runtime_file(name, platform_name):
    if not re.fullmatch(r"[\w.+-]+", name):
        return False
    if name.startswith("LICENSE"):
        return True
    if platform_name == "darwin":
        return name in {
            "llama-server",
            "libllama-server-impl.dylib",
            "libllama.dylib",
            "libllama.1.dylib",
            "libllama.1.2.0.dylib",
        } or (
            name.endswith(".dylib")
            and name.startswith(("libllama-common", "libmtmd", "libggml"))
            and not name.startswith("libggml-rpc")
        )
    if platform_name == "win32":
        name = name.lower()
        return name in {
            "llama-server.exe",
            "llama-server-impl.dll",
            "llama-common.dll",
            "llama.dll",
            "mtmd.dll",
            "ggml.dll",
            "ggml-base.dll",
            "libomp.dll",
        } or (
            name.endswith(".dll")
            and name.startswith(
                (
                    "ggml-cpu",
                    "ggml-vulkan",
                    "ggml-cuda",
                    "cudart64_",
                    "cublas64_",
                    "cublaslt64_",
                )
            )
        )
    return name == "llama-server" or bool(
        re.fullmatch(r"lib(?:llama|mtmd|ggml|cudart|cublas|gomp|omp).*\.so(?:\.\d+)*", name)
    )


def _extract_llama(path: Path, target: Path, platform_name: str):
    # Never extract a directory, link or path from the archive onto the host.
    if path.suffix == ".zip":
        with zipfile.ZipFile(path) as archive:
            for item in archive.infolist():
                name = PurePosixPath(item.filename).name
                if not item.is_dir() and _runtime_file(name, platform_name):
                    with archive.open(item) as source, (target / name).open("wb") as dest:
                        shutil.copyfileobj(source, dest)
        return
    links = {}
    with tarfile.open(path, "r:gz") as archive:
        for member in archive:
            name = PurePosixPath(member.name).name
            if not _runtime_file(name, platform_name):
                continue
            if member.issym() or member.islnk():
                link = PurePosixPath(member.linkname)
                if (
                    link.is_absolute()
                    or ".." in link.parts
                    or not _runtime_file(link.name, platform_name)
                ):
                    raise ValueError("Unsafe llama library link")
                links[name] = link.name
            elif member.isfile():
                with archive.extractfile(member) as source, (target / name).open("wb") as dest:
                    shutil.copyfileobj(source, dest)
                if name == "llama-server":
                    (target / name).chmod(0o755)
    for name, original in links.items():
        seen = {name}
        while original in links:
            if original in seen:
                raise ValueError("Cyclic llama library link")
            seen.add(original)
            original = links[original]
        shutil.copyfile(target / original, target / name)


def _provision_llama(tools: Path, platform_name: str, variant: str):
    if variant == "none":
        if (tools / "llama").exists():
            shutil.rmtree(tools / "llama")
        return
    parts = {"cuda": ("cuda", "cudart"), "standard": ("vulkan",), "metal": ("metal",)}[variant]
    if (platform_name, parts[0]) not in LLAMA_ARCHIVES:
        raise ValueError(f"Unsupported llama variant: {platform_name}/{variant}")
    with TemporaryDirectory(dir=tools) as temp:
        stage = Path(temp) / "new"
        stage.mkdir()
        for part in parts:
            _extract_llama(_llama_archive(platform_name, part), stage, platform_name)
        binary = "llama-server.exe" if platform_name == "win32" else "llama-server"
        if not (stage / binary).is_file():
            raise ValueError(f"Missing {binary} in llama archive")
        target = tools / "llama"
        if target.exists():
            target.rename(Path(temp) / "old")
        stage.rename(target)


def main(
    platform_name: str | None = None, llama_variant: str | None = None, arch: str | None = None
):
    target_platform = platform_name or sys.platform
    default = default_llama_variant(target_platform, arch)
    llama_variant = llama_variant or default
    if llama_variant == "metal" and default != "metal":
        raise ValueError("Metal requires Apple Silicon")
    tools = ROOT / "tools"
    fonts = ROOT / "assets/fonts"
    package = ROOT / "assets/packages/preview/mitex/0.2.8"
    for folder in (tools, fonts, package):
        folder.mkdir(parents=True, exist_ok=True)
    _provision_fonts(fonts)
    _provision_mitex(package)
    binary = _provision_typst(tools, target_platform, arch)
    _provision_llama(tools, target_platform, llama_variant)
    if target_platform == sys.platform:
        subprocess.run([str(binary), "--version"], check=True)
    build(ROOT)
    print(
        f"Verified {target_platform} resources including llama.cpp {LLAMA_RELEASE} {llama_variant}"
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--llama-variant", choices=LLAMA_VARIANTS)
    main(llama_variant=parser.parse_args().llama_variant)
