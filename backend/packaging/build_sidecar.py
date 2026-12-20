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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage-dir", type=Path, help="Copy the complete onedir bundle here")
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


if __name__ == "__main__":
    main()
