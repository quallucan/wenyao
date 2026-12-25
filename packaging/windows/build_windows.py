"""Assemble Wenyao (文鳐) Windows x64 Lightweight Portable ZIP and Dual Inno Setup Installers."""

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import zipfile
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

INSTALLER_SPECS = {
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


def _copy_base_tree(dest: Path) -> Path:
    """Copy Flutter runtime + frozen Python sidecar (zero user data) and return backend _internal."""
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
    return dest / "backend/_internal"


def stage_portable_tree(dest: Path, *, version: str) -> None:
    """Stage lightweight portable tree WITHOUT bundled llama.cpp local inference runtime."""
    internal = _copy_base_tree(dest)
    llama_dir = internal / "tools/llama"
    if llama_dir.exists():
        shutil.rmtree(llama_dir)
    manifest = resource_manifest.build(internal)
    if any(key.startswith("tools/llama/") for key in manifest):
        raise RuntimeError("Portable bundle must not contain llama.cpp runtime files")
    (dest / "portable.flag").touch()
    (dest / "README.txt").write_text(
        f"文鳐 (Wenyao) {version} — Windows x64 轻量便携版\n"
        "==================================================\n"
        "1. 解压至任意本地可写目录后，双击 ai_translator.exe 即可使用。\n"
        "2. 便携版主打轻量，暂不包含内置 llama.cpp 本地推理引擎；如需本地 GGUF 推理请使用安装版（标准版或 CUDA 版）。\n"
        "3. 请保留 portable.flag 与 data/ 目录（运行资源、配置、数据库、工作区与日志）。\n"
        "4. 若删除 portable.flag 或置于只读目录，将自动切换至系统 AppData 目录。\n"
        "5. API Key 仅保存于 Windows 凭据管理器，不以明文存入便携目录。\n"
        "6. 复制或迁移便携目录前请先关闭软件。\n",
        encoding="utf-8",
    )


def stage_installer_tree(dest: Path, *, edition: str) -> None:
    """Stage installer tree with exact llama.cpp variant (standard CPU+Vulkan or CUDA 12.4)."""
    internal = _copy_base_tree(dest)
    tools_dir = internal / "tools"
    tools_dir.mkdir(parents=True, exist_ok=True)
    fetch_export_tools._provision_llama(tools_dir, "win32", edition)
    manifest = resource_manifest.build(internal)
    if "tools/llama/llama-server.exe" not in manifest:
        raise RuntimeError(f"Missing llama-server.exe in manifest for edition={edition}")
    has_cuda = any("ggml-cuda" in key.lower() for key in manifest)
    if has_cuda != (edition == "cuda"):
        raise RuntimeError(f"Unexpected llama runtime files for edition={edition}")


def create_zip(source_dir: Path, zip_path: Path, root_folder_name: str) -> None:
    zip_path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        for file in sorted(source_dir.rglob("*")):
            if file.is_file():
                arcname = f"{root_folder_name}/{file.relative_to(source_dir).as_posix()}"
                zf.write(file, arcname)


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
        choices=("portable", "standard", "cuda", "all"),
        default="all",
        help="Package edition(s) to build (default: all = portable + standard + cuda)",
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

    editions = ("portable", "standard", "cuda") if args.edition == "all" else (args.edition,)
    need_iscc = any(e in INSTALLER_SPECS for e in editions)
    iscc = find_iscc() if need_iscc else None
    if need_iscc and iscc is None:
        raise RuntimeError(
            "Inno Setup 6 (ISCC.exe) not found. Install JRSoftware.InnoSetup before building installers."
        )

    out_dir = (args.output_dir or (ROOT / "dist/release" / args.version)).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    for edition in editions:
        if edition == "portable":
            with TemporaryDirectory(prefix="wenyao-win-portable-") as tmp:
                stage = Path(tmp) / "portable"
                stage_portable_tree(stage, version=args.version)
                zip_path = out_dir / f"Wenyao-{args.version}-win64-portable.zip"
                create_zip(stage, zip_path, f"Wenyao-{args.version}-win64-portable")
                print(f"Built Lightweight Portable ZIP: {zip_path} ({zip_path.stat().st_size:,} bytes)")
            continue

        spec = INSTALLER_SPECS[edition]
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
            print(
                f"Built Windows Installer ({edition}): {setup_exe} "
                f"({setup_exe.stat().st_size:,} bytes)"
            )

    assets = sorted(
        p
        for p in out_dir.iterdir()
        if p.is_file() and p.name.startswith(f"Wenyao-{args.version}-win64") and p.suffix in {".zip", ".exe"}
    )
    if assets:
        sums_path = out_dir / "SHA256SUMS-windows.txt"
        lines = [f"{sha256_file(p)}  {p.name}" for p in assets]
        sums_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"Wrote checksums: {sums_path}")


if __name__ == "__main__":
    main()
