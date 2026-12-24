"""Assemble Wenyao (文鳐) Windows x64 Inno Setup Installers (Standard CPU+Vulkan and CUDA 12.4)."""

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend/packaging"))

import fetch_export_tools  # noqa: E402
import resource_manifest  # noqa: E402

FLUTTER_RELEASE = ROOT / "frontend/build/windows/x64/runner/Release"
BACKEND_BUNDLE = ROOT / "backend/dist/ai-translator-backend"
DEFAULT_VERSION = "0.1.0-alpha3"
ISS_SCRIPT = Path(__file__).resolve().parent / "wenyao.iss"

EDITION_SPECS = {
    "standard": {
        "suffix": "",
        "label": "",
        "compression": "lzma2/ultra64",
        "solid": "yes",
    },
    "cuda": {
        "suffix": "-cuda",
        "label": " (CUDA)",
        "compression": "lzma2/fast",
        "solid": "no",
    },
}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def stage_installer_tree(dest: Path, *, edition: str) -> None:
    """Copy a clean release tree (Flutter runtime + frozen Python sidecar) with exact llama variant."""
    if not (FLUTTER_RELEASE / "ai_translator.exe").is_file():
        raise FileNotFoundError(
            f"Missing Flutter Windows Release binary: {FLUTTER_RELEASE / 'ai_translator.exe'}"
        )
    if not (BACKEND_BUNDLE / "ai-translator-backend.exe").is_file():
        raise FileNotFoundError(
            f"Missing frozen backend sidecar: {BACKEND_BUNDLE / 'ai-translator-backend.exe'}"
        )
    data_dir = dest / "data"
    data_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(FLUTTER_RELEASE / "ai_translator.exe", dest / "ai_translator.exe")
    for dll in FLUTTER_RELEASE.glob("*.dll"):
        shutil.copy2(dll, dest / dll.name)
    if (FLUTTER_RELEASE / "native_assets.json").is_file():
        shutil.copy2(FLUTTER_RELEASE / "native_assets.json", dest / "native_assets.json")
    for name in ("app.so", "icudtl.dat"):
        shutil.copy2(FLUTTER_RELEASE / "data" / name, data_dir / name)
    shutil.copytree(FLUTTER_RELEASE / "data/flutter_assets", data_dir / "flutter_assets")
    shutil.copytree(BACKEND_BUNDLE, dest / "backend")

    internal = dest / "backend/_internal"
    tools_dir = internal / "tools"
    tools_dir.mkdir(parents=True, exist_ok=True)
    fetch_export_tools._provision_llama(tools_dir, "win32", edition)
    manifest = resource_manifest.build(internal)
    if "tools/llama/llama-server.exe" not in manifest:
        raise RuntimeError(f"Missing llama-server.exe in manifest for edition={edition}")
    has_cuda = any("ggml-cuda" in key.lower() for key in manifest)
    if has_cuda != (edition == "cuda"):
        raise RuntimeError(f"Unexpected llama runtime files for edition={edition}")


def find_iscc() -> Path | None:
    found = shutil.which("iscc") or shutil.which("ISCC")
    if found:
        return Path(found)
    candidates = [
        Path(os.environ.get("LOCALAPPDATA", "")) / "Programs/Inno Setup 6/ISCC.exe",
        Path(r"C:\Program Files (x86)\Inno Setup 6\ISCC.exe"),
        Path(r"C:\Program Files\Inno Setup 6\ISCC.exe"),
    ]
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return None


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", default=DEFAULT_VERSION)
    parser.add_argument(
        "--edition",
        choices=("standard", "cuda", "all"),
        default="all",
        help="Installer edition(s) to compile (default: all)",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=None,
        help="Output directory (default: dist/release/<version>)",
    )
    args = parser.parse_args()

    if sys.platform != "win32":
        parser.error("Windows packaging must run on Windows")

    iscc = find_iscc()
    if iscc is None:
        raise RuntimeError(
            "Inno Setup 6 (ISCC.exe) not found. Install JRSoftware.InnoSetup before building."
        )

    out_dir = (args.output_dir or (ROOT / "dist/release" / args.version)).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    editions = ("standard", "cuda") if args.edition == "all" else (args.edition,)
    produced: list[Path] = []

    for edition in editions:
        spec = EDITION_SPECS[edition]
        with TemporaryDirectory(prefix=f"wenyao-win-{edition}-") as tmp:
            stage = Path(tmp) / "installer"
            stage_installer_tree(stage, edition=edition)
            cmd = [
                str(iscc),
                f"/DMyAppVersion={args.version}",
                f"/DMyAppEditionSuffix={spec['suffix']}",
                f"/DMyAppEditionLabel={spec['label']}",
                f"/DMyAppCompression={spec['compression']}",
                f"/DMyAppSolidCompression={spec['solid']}",
                f"/DSourceDir={stage}",
                f"/DOutputDir={out_dir}",
                str(ISS_SCRIPT),
            ]
            subprocess.run(cmd, check=True)
            setup_exe = out_dir / f"Wenyao-{args.version}-win64{spec['suffix']}-setup.exe"
            if not setup_exe.is_file():
                raise RuntimeError(f"Expected installer not created: {setup_exe}")
            produced.append(setup_exe)
            print(
                f"Built Windows Installer ({edition}): {setup_exe} "
                f"({setup_exe.stat().st_size:,} bytes)"
            )

    if produced:
        sums_path = out_dir / "SHA256SUMS-windows.txt"
        lines = [f"{sha256_file(p)}  {p.name}" for p in produced]
        sums_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"Wrote checksums: {sums_path}")


if __name__ == "__main__":
    main()
