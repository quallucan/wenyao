import asyncio
import importlib.util
import sys

import pytest
from conftest import ROOT

from app.storage.engine import Database


async def test_lightweight_entrypoint_and_existing_database(paths):
    db = Database(paths.db)
    await db.start()
    await db.close()
    script = """
import asyncio
import sys
from pathlib import Path
from app.main import create_app

assert not {'uvicorn', 'fastapi', 'sqlalchemy', 'app.core.container'} & sys.modules.keys()
from app.platform.paths import PlatformPaths

async def run():
    app = create_app(paths=PlatformPaths(Path(sys.argv[1])))
    async with app.router.lifespan_context(app):
        deferred = {'alembic', 'fontTools', 'httpcore', 'httpx', 'keyring', 'markdown_it',
                    'pymupdf', 'app.export.typst'}
        loaded = deferred & sys.modules.keys()
        assert not loaded, loaded

asyncio.run(run())
"""
    process = await asyncio.create_subprocess_exec(
        sys.executable, "-c", script, str(paths.db.parent), cwd=ROOT / "backend"
    )
    assert await process.wait() == 0


def test_assemble_clean_portable_folder(tmp_path, monkeypatch):
    packaging = ROOT / "backend/packaging"
    monkeypatch.syspath_prepend(str(packaging))
    spec = importlib.util.spec_from_file_location("build_sidecar", packaging / "build_sidecar.py")
    build = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(build)
    build.BUNDLE = tmp_path / "sidecar"
    release = tmp_path / "Release"
    target = tmp_path / "Portable"
    (build.BUNDLE / "_internal").mkdir(parents=True)
    (build.BUNDLE / "_internal/manifest.json").touch()
    (build.BUNDLE / "ai-translator-backend.exe").touch()
    (release / "data/flutter_assets").mkdir(parents=True)
    (release / "backend").mkdir()
    files = [
        "ai_translator.exe",
        "flutter_windows.dll",
        "plugin.dll",
        "native_assets.json",
        "data/icudtl.dat",
        "data/app.so",
        "data/flutter_assets/AssetManifest.bin",
    ]
    for name in [*files, "data/config.json", "backend/stale.dll"]:
        (release / name).touch()
    build.portable(target, release)
    for name in [
        *files,
        "portable.flag",
        "README.txt",
        "backend/ai-translator-backend.exe",
        "backend/_internal/manifest.json",
    ]:
        assert (target / name).is_file()
    assert not (target / "backend/stale.dll").exists()
    assert not (target / "data/config.json").exists()
    with pytest.raises(ValueError, match="empty"):
        build.portable(target, release)
