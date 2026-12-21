"""Assemble Wenyao (文鳐) Windows x64 Portable ZIP and Inno Setup Installer (.exe)."""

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
FLUTTER_RELEASE = ROOT / "frontend/build/windows/x64/runner/Release"
BACKEND_BUNDLE = ROOT / "backend/dist/ai-translator-backend"
DEFAULT_VERSION = "0.1.0-alpha1"
ISS_SCRIPT = Path(__file__).resolve().parent / "wenyao.iss"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def stage_app_tree(dest: Path, *, portable: bool, version: str) -> None:
    """Copy a clean release tree (Flutter runtime + frozen Python sidecar, zero user data)."""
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
    if portable:
        (dest / "portable.flag").touch()
        (dest / "README.txt").write_text(
            f"文鳐 (Wenyao) {version} — Windows x64 便携版\n"
            "==================================================\n"
            "1. 解压至任意本地可写目录后，双击 ai_translator.exe 即可使用。\n"
            "2. 请保留 portable.flag 与 data/ 目录（运行资源、配置、数据库、工作区与日志）。\n"
            "3. 若删除 portable.flag 或置于只读目录，将自动切换至系统 AppData 目录。\n"
            "4. API Key 仅保存于 Windows 凭据管理器，不以明文存入便携目录。\n"
            "5. 复制或迁移便携目录前请先关闭软件。\n",
            encoding="utf-8",
        )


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
        "--output-dir",
        type=Path,
        default=None,
        help="Output directory (default: dist/release/<version>)",
    )
    parser.add_argument("--skip-installer", action="store_true")
    parser.add_argument("--skip-portable", action="store_true")
    args = parser.parse_args()

    if sys.platform != "win32":
        parser.error("Windows packaging must run on Windows")

    out_dir = (args.output_dir or (ROOT / "dist/release" / args.version)).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    produced: list[Path] = []

    with TemporaryDirectory(prefix="wenyao-win-") as tmp:
        tmp_path = Path(tmp)

        if not args.skip_portable:
            portable_stage = tmp_path / "portable"
            stage_app_tree(portable_stage, portable=True, version=args.version)
            zip_path = out_dir / f"Wenyao-{args.version}-win64-portable.zip"
            create_zip(portable_stage, zip_path, f"Wenyao-{args.version}-win64-portable")
            produced.append(zip_path)
            print(f"Built Portable ZIP: {zip_path} ({zip_path.stat().st_size:,} bytes)")

        if not args.skip_installer:
            iscc = find_iscc()
            if iscc is None:
                raise RuntimeError(
                    "Inno Setup 6 (ISCC.exe) not found. Install JRSoftware.InnoSetup or pass --skip-installer."
                )
            installer_stage = tmp_path / "installer"
            stage_app_tree(installer_stage, portable=False, version=args.version)
            cmd = [
                str(iscc),
                f"/DMyAppVersion={args.version}",
                f"/DSourceDir={installer_stage}",
                f"/DOutputDir={out_dir}",
                str(ISS_SCRIPT),
            ]
            subprocess.run(cmd, check=True)
            setup_exe = out_dir / f"Wenyao-{args.version}-win64-setup.exe"
            if not setup_exe.is_file():
                raise RuntimeError(f"Expected installer not created: {setup_exe}")
            produced.append(setup_exe)
            print(f"Built Windows Installer: {setup_exe} ({setup_exe.stat().st_size:,} bytes)")

    if produced:
        sums_path = out_dir / "SHA256SUMS-windows.txt"
        lines = [f"{sha256_file(p)}  {p.name}" for p in produced]
        sums_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"Wrote checksums: {sums_path}")


if __name__ == "__main__":
    main()
