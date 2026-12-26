"""Build the Windows, macOS or Linux console sidecar: uv run python packaging/build_sidecar.py."""

import argparse
import shutil
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

import fetch_export_tools
import resource_manifest

ROOT = Path(__file__).resolve().parents[1]
NAME = "ai-translator-backend"
BUNDLE = ROOT / "dist" / NAME
FLUTTER = ROOT.parent / "frontend/build/windows/x64/runner/Release"
APP_VERSION = "0.1.0-beta1"

EXCLUDES = (
    "tkinter",
    "_tkinter",
    "unittest",
    "pydoc",
    "doctest",
    "pytest",
    "ruff",
    "pip",
    "setuptools",
    "wheel",
    "matplotlib",
    "numpy",
    "scipy",
    "PIL",
)

COMMON_HIDDEN_IMPORTS = (
    "aiosqlite",
    "sqlalchemy.dialects.sqlite.aiosqlite",
    "fitz",
    "pymupdf",
    "docx",
    "lxml",
    "markdown_it",
    "charset_normalizer",
    "pylatexenc",
    "socksio",
    "h2",
    "multipart",
    "python_multipart",
)

WINDOWS_HIDDEN_IMPORTS = (
    "keyring.backends.Windows",
    "win32ctypes",
    "pywintypes",
    "win32api",
    "win32security",
    "win32file",
    "win32event",
    "win32job",
    "ntsecuritycon",
)

MACOS_HIDDEN_IMPORTS = ("keyring.backends.macOS", "keyring.backends.macOS.api")

LINUX_HIDDEN_IMPORTS = (
    "keyring.backends.SecretService",
    "secretstorage",
    "jeepney",
    "jeepney.io.blocking",
    "cryptography",
)


def exe_name() -> str:
    return NAME + ".exe" if sys.platform == "win32" else NAME


def typst_relative() -> str:
    return "tools/typst.exe" if sys.platform == "win32" else "tools/typst"


def required_resources(llama_variant=None) -> set[str]:
    required = {
        "languages.json",
        "academic.typ",
        "fonts/NotoSerifSC-VF.ttf",
        "fonts/NotoSansSC-VF.ttf",
        "fonts/NewCMMath-Regular.otf",
        "fonts/JetBrainsMono-Regular.ttf",
        "packages/preview/mitex/0.2.8/typst.toml",
        "packages/preview/mitex/0.2.8/mitex.wasm",
        typst_relative(),
    }
    if (llama_variant or fetch_export_tools.default_llama_variant()) != "none":
        required.add(
            "tools/llama/llama-server.exe"
            if sys.platform == "win32"
            else "tools/llama/llama-server"
        )
    return required


def resources(llama_variant=None):
    # Re-stage from checksummed cache to avoid mixing CUDA and Vulkan binaries.
    fetch_export_tools.main(llama_variant=llama_variant)
    current = resource_manifest.hashes(ROOT)
    missing = required_resources(llama_variant) - current.keys()
    if missing:
        raise ValueError(f"Missing required export resources: {sorted(missing)}")
    # Only include the current platform's typst binary in expected bundle hashes.
    other_typst = "tools/typst" if sys.platform == "win32" else "tools/typst.exe"
    return {k: v for k, v in current.items() if k != other_typst}


def stage(target: Path):
    target = target.resolve()
    if target.is_relative_to(BUNDLE) or BUNDLE.is_relative_to(target):
        raise ValueError("Stage directory must be separate from the build")
    if target.exists():
        entries = {p.name for p in target.iterdir()}
        if entries and entries != {exe_name(), "_internal"}:
            raise ValueError("Stage into an empty directory or a previous sidecar bundle")
    target.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=target.parent) as temp:
        # Never mix stale shared libraries with the new runtime or remove the old copy on error.
        replacement = Path(temp) / "new"
        shutil.copytree(BUNDLE, replacement)
        if target.exists():
            target.rename(Path(temp) / "old")
        replacement.rename(target)


def portable(target: Path, release: Path):
    """Assemble into a fresh directory. Never replace an existing user's data."""
    target, release = target.resolve(), release.resolve()
    if any(target.is_relative_to(src) for src in (release, BUNDLE)):
        raise ValueError("Portable folder must be outside build outputs")
    if target.exists() and any(target.iterdir()):
        raise ValueError("Use an empty portable folder; existing data will not be overwritten")
    target.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=target.parent) as temp:
        new = Path(temp) / "portable"
        data = new / "data"
        data.mkdir(parents=True)
        # Flutter loads these files relative to its executable. Do not copy a
        # previously staged sidecar or any settings, logs or DBs from Release.
        for name in ("ai_translator.exe", "flutter_windows.dll"):
            shutil.copy2(release / name, new)
        for dll in release.glob("*.dll"):
            if dll.name.lower() != "flutter_windows.dll":
                shutil.copy2(dll, new)
        if (release / "native_assets.json").is_file():
            shutil.copy2(release / "native_assets.json", new)
        for name in ("app.so", "icudtl.dat"):
            shutil.copy2(release / "data" / name, data)
        shutil.copytree(release / "data/flutter_assets", data / "flutter_assets")
        shutil.copytree(BUNDLE, new / "backend")
        (new / "portable.flag").touch()
        (new / "README.txt").write_text(
            f"文鳐 (Wenyao) {APP_VERSION} - Windows x64 Portable\n"
            "==================================================\n"
            "1. 解压或复制整个文件夹至本地可写目录后，双击 ai_translator.exe 即可运行。\n"
            "2. 请保留 portable.flag 与 data/ 目录（包含运行资源、配置、数据库、工作区与日志）。\n"
            "3. 若删除 portable.flag 或置于只读目录，应用将自动切换至系统 AppData 目录存储数据。\n"
            "4. API Key 仅保存于 Windows 凭据管理器，不以明文存入便携目录；更换电脑需重新填入。\n"
            "5. 复制或迁移便携目录前请先关闭软件。\n",
            encoding="utf-8",
        )
        if target.exists():
            target.rmdir()
        new.rename(target)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--llama-variant",
        choices=fetch_export_tools.LLAMA_VARIANTS,
        default=fetch_export_tools.default_llama_variant(),
    )
    parser.add_argument("--stage-dir", type=Path, help="Copy the complete onedir bundle here")
    parser.add_argument("--portable-dir", type=Path, help="Assemble a new Windows portable folder")
    parser.add_argument(
        "--flutter-release", type=Path, default=FLUTTER, help="Flutter Release path"
    )
    args = parser.parse_args()
    if sys.platform not in ("win32", "darwin") and not sys.platform.startswith("linux"):
        parser.error(f"Unsupported platform: {sys.platform}")
    if args.portable_dir and sys.platform != "win32":
        parser.error("--portable-dir is only supported on Windows")
    expected = resources(args.llama_variant)
    sep = ";" if sys.platform == "win32" else ":"
    typst_path = ROOT / typst_relative()
    command = [
        sys.executable,
        "-m",
        "PyInstaller",
        "--noconfirm",
        "--clean",
        "--onedir",
        "--console",  # stdin token, stdout ready line, stderr diagnostics
        "--noupx",
        "--name",
        NAME,
        "--specpath",
        "build",
        "--paths",
        str(ROOT),
        "--collect-submodules",
        "uvicorn",
        "--collect-submodules",
        "app.documents.parsers",
        "--collect-submodules",
        "fontTools.ttLib.tables",
        "--add-data",
        f"{ROOT / 'assets'}{sep}assets",
        "--add-data",
        f"{ROOT / 'migrations/env.py'}{sep}migrations",
        "--add-data",
        f"{ROOT / 'migrations/versions/*.py'}{sep}migrations/versions",
    ]
    if sys.platform != "darwin":
        command.extend(["--add-data", f"{typst_path}{sep}tools"])
    for module in EXCLUDES:
        command.extend(["--exclude-module", module])
    hidden = COMMON_HIDDEN_IMPORTS + {
        "win32": WINDOWS_HIDDEN_IMPORTS,
        "darwin": MACOS_HIDDEN_IMPORTS,
    }.get(sys.platform, LINUX_HIDDEN_IMPORTS)
    for module in hidden:
        command.extend(["--hidden-import", module])
    command.append("app/main.py")
    subprocess.run(command, cwd=ROOT, check=True)
    if sys.platform == "darwin":
        # Keep the verified standalone Mach-O intact (no PyInstaller relinking/signing).
        tools = BUNDLE / "_internal/tools"
        tools.mkdir(exist_ok=True)
        shutil.copy2(typst_path, tools)
    if args.llama_variant != "none":
        shutil.copytree(ROOT / "tools/llama", BUNDLE / "_internal/tools/llama")
    # Hash the actual onedir payload at sys._MEIPASS, not a development checkout.
    actual = resource_manifest.build(BUNDLE / "_internal")
    if actual != expected:
        raise ValueError(
            f"Bundled resources differ from build inputs: "
            f"missing={sorted(expected.keys() - actual.keys())} "
            f"extra={sorted(actual.keys() - expected.keys())}"
        )
    print("Built", BUNDLE / exe_name())
    if args.stage_dir:
        stage(args.stage_dir)
        print("Staged", args.stage_dir)
    if args.portable_dir:
        portable(args.portable_dir, args.flutter_release)
        print("Assembled", args.portable_dir)


if __name__ == "__main__":
    main()
