"""Build the Windows console sidecar: uv run python packaging/build_sidecar.py."""

import argparse
import json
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
HIDDEN_IMPORTS = (
    "aiosqlite",
    "sqlalchemy.dialects.sqlite.aiosqlite",
    "keyring.backends.Windows",
    "win32ctypes",
    "pywintypes",
    "win32api",
    "win32security",
    "win32file",
    "win32event",
    "win32job",
    "ntsecuritycon",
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


def resources():
    # Use the checked-in release inventory even if provisioning rewrites manifest.json.
    manifest = json.loads((ROOT / "manifest.json").read_bytes())
    expected = {
        key: digest
        for key, digest in manifest.items()
        if key.startswith(("fonts/", "packages/", "tools/"))
    }
    current = resource_manifest.hashes(ROOT)
    if expected.keys() - current.keys():
        fetch_export_tools.main()
        current = resource_manifest.hashes(ROOT)
    for key, digest in expected.items():
        if current.get(key) != digest:
            raise ValueError(f"Unexpected release resource: {key}")
    return current


def stage(target: Path):
    target = target.resolve()
    if target.is_relative_to(BUNDLE) or BUNDLE.is_relative_to(target):
        raise ValueError("Stage directory must be separate from the build")
    if target.exists():
        entries = {p.name for p in target.iterdir()}
        if entries and entries != {NAME + ".exe", "_internal"}:
            raise ValueError("Stage into an empty directory or a previous sidecar bundle")
    target.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=target.parent) as temp:
        # Never mix stale DLLs with the new runtime or remove the old copy on a copy error.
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
            "AI Translator Portable - Windows x64\n"
            "Copy this entire folder to a writable local drive and run ai_translator.exe.\n"
            "Keep portable.flag and data/ (Flutter runtime, settings, db, workspace, logs).\n"
            "Remove portable.flag or use a read-only folder to use normal AppData storage.\n"
            "API keys stay in Windows Credential Manager. Re-enter them on another PC.\n"
            "Close the app before copying. Protect the folder: it may contain private text.\n",
            encoding="utf-8",
        )
        if target.exists():
            target.rmdir()
        new.rename(target)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage-dir", type=Path, help="Copy the complete onedir bundle here")
    parser.add_argument("--portable-dir", type=Path, help="Assemble a new Windows portable folder")
    parser.add_argument(
        "--flutter-release", type=Path, default=FLUTTER, help="Flutter Release path"
    )
    args = parser.parse_args()
    if sys.platform != "win32":
        parser.error("Build the Windows sidecar on Windows")
    expected = resources()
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
        f"{ROOT / 'assets'}:assets",
        "--add-data",
        f"{ROOT / 'tools/typst.exe'}:tools",
        "--add-data",
        f"{ROOT / 'migrations/env.py'}:migrations",
        "--add-data",
        f"{ROOT / 'migrations/versions/*.py'}:migrations/versions",
    ]
    for module in EXCLUDES:
        command.extend(["--exclude-module", module])
    for module in HIDDEN_IMPORTS:
        command.extend(["--hidden-import", module])
    command.append("app/main.py")
    subprocess.run(command, cwd=ROOT, check=True)
    # Hash the actual onedir payload at sys._MEIPASS, not a development checkout.
    if resource_manifest.build(BUNDLE / "_internal") != expected:
        raise ValueError("Bundled resources differ from build inputs")
    print("Built", BUNDLE / (NAME + ".exe"))
    if args.stage_dir:
        stage(args.stage_dir)
        print("Staged", args.stage_dir)
    if args.portable_dir:
        portable(args.portable_dir, args.flutter_release)
        print("Assembled", args.portable_dir)


if __name__ == "__main__":
    main()
