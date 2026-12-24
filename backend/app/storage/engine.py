import asyncio
import os
import sqlite3
import sys
from contextlib import closing
from pathlib import Path

from sqlalchemy import URL, event
from sqlalchemy.ext.asyncio import create_async_engine

from app.core.errors import AppError, ErrorCode
from app.platform.paths import ROOT

# Keep in sync with the migration scripts (enforced by test_storage).
SCHEMA_HEAD = "0003_local_llama"
REQUIRED_TABLES = {
    "providers",
    "local_provider_configs",
    "credential_cleanup",
    "model_profiles",
    "app_settings",
    "glossaries",
    "glossary_terms",
    "translation_history",
    "document_jobs",
    "document_chunks",
}


def _current(path):
    with closing(sqlite3.connect(path, timeout=3)) as db:
        db.execute("PRAGMA foreign_keys=ON")
        if db.execute("PRAGMA journal_mode=WAL").fetchone() != ("wal",) or db.execute(
            "PRAGMA foreign_keys"
        ).fetchone() != (1,):
            raise RuntimeError("WAL and foreign keys required")
        tables = {row[1]: row[5] for row in db.execute("PRAGMA main.table_list")}
        if "alembic_version" not in tables or db.execute(
            "SELECT version_num FROM alembic_version"
        ).fetchmany(2) != [(SCHEMA_HEAD,)]:
            return False
        if not all(tables.get(table) for table in REQUIRED_TABLES):
            raise RuntimeError("Incomplete STRICT schema")
        return True


def _private(path):
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise ValueError("unsafe database path")
    path.touch(mode=0o600, exist_ok=True)
    if os.name == "posix":
        path.chmod(0o600)


def _connect(dbapi, record):
    cursor = dbapi.cursor()
    try:
        cursor.execute("PRAGMA busy_timeout=3000")
        cursor.execute("PRAGMA journal_mode=WAL")
        if cursor.fetchone()[0] != "wal":
            raise RuntimeError("WAL required")
        for pragma in ["foreign_keys=ON", "synchronous=FULL", "wal_autocheckpoint=1000"]:
            cursor.execute("PRAGMA " + pragma)
    finally:
        cursor.close()


def _check(execute):
    if (
        execute("PRAGMA integrity_check").fetchall() != [("ok",)]
        or execute("PRAGMA foreign_key_check").fetchone()
    ):
        raise RuntimeError("Database verification failed")


def _copy(source: Path, target: Path):
    _private(target)
    with closing(sqlite3.connect(source)) as src, closing(sqlite3.connect(target)) as dst:
        src.backup(dst)
        _check(dst.execute)


def _config(connection):
    from alembic.config import Config

    config = Config()
    migrations = Path(getattr(sys, "_MEIPASS", ROOT)) / "migrations"
    config.set_main_option("script_location", str(migrations).replace("%", "%%"))
    config.attributes["connection"] = connection
    return config


def _pending(connection):
    from alembic.runtime.migration import MigrationContext
    from alembic.script import ScriptDirectory

    script = ScriptDirectory.from_config(_config(connection))
    current = MigrationContext.configure(connection).get_current_revision()
    if current is not None and not script.get_revision(current):
        raise RuntimeError("Unknown schema revision")
    return current != script.get_current_head()


def _snapshot(connection):
    sql = connection.exec_driver_sql
    tables = {row.name for row in sql("PRAGMA table_list") if row.strict}
    if not REQUIRED_TABLES <= tables:
        raise RuntimeError("Incomplete STRICT schema")
    counts = {name: sql(f"SELECT count(*) FROM {name}").scalar_one() for name in REQUIRED_TABLES}
    checkpoints = sql("SELECT id,completed_chunks FROM document_jobs ORDER BY id").all()
    return counts, checkpoints


def _upgrade(connection):
    from alembic import command

    command.upgrade(_config(connection), "head")
    if _pending(connection):
        raise RuntimeError("Incomplete migration")
    _check(connection.exec_driver_sql)
    return _snapshot(connection)


class Database:
    def __init__(self, path: Path):
        self.path = path
        self.writer = asyncio.Lock()
        self.lock = None
        self.engine = create_async_engine(
            URL.create("sqlite+aiosqlite", database=str(path)), hide_parameters=True
        )
        event.listen(self.engine.sync_engine, "connect", _connect)

    def _claim(self):
        # One supervisor per data directory; hold across backup, restore and recovery.
        lock = self.path.with_suffix(".lock")
        _private(lock)
        handle = lock.open("r+b")
        try:
            if os.name == "nt":
                import msvcrt

                msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl

                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            handle.close()
            raise AppError(ErrorCode.E_SYSTEM_DB_LOCKED) from None
        self.lock = handle

    async def start(self):
        self._claim()
        backup = self.path.with_suffix(".migration-backup")
        try:
            _private(self.path)
            if await asyncio.to_thread(_current, self.path):
                backup.unlink(missing_ok=True)
                return
            async with self.engine.connect() as conn:
                if not await conn.run_sync(_pending):
                    backup.unlink(missing_ok=True)
                    return
            await asyncio.to_thread(_copy, self.path, backup)
            try:
                async with self.engine.connect() as conn:
                    # Disable only on this locked migration connection. Rebuilding
                    # providers with enforcement on would delete child models.
                    await conn.exec_driver_sql("PRAGMA foreign_keys=OFF")
                    try:
                        await conn.exec_driver_sql("BEGIN EXCLUSIVE")
                        expected = await conn.run_sync(_upgrade)
                        await conn.commit()
                    finally:
                        await conn.rollback()
                        await conn.exec_driver_sql("PRAGMA foreign_keys=ON")
                    if not (await conn.exec_driver_sql("PRAGMA foreign_keys")).scalar_one():
                        raise RuntimeError("Foreign keys required")
                    await conn.run_sync(lambda c: _check(c.exec_driver_sql))
                    if expected != await conn.run_sync(_snapshot):
                        raise RuntimeError("Migration verification failed")
            except Exception:
                await self.engine.dispose()
                await asyncio.to_thread(_copy, backup, self.path)
                raise
            backup.unlink()
        except BaseException:
            await self.close(checkpoint=False)
            raise

    async def close(self, checkpoint=True):
        try:
            if self.lock and checkpoint:
                async with self.engine.connect() as conn:
                    await conn.exec_driver_sql("PRAGMA wal_checkpoint(PASSIVE)")
        finally:
            await self.engine.dispose()
            if self.lock:
                self.lock.close()
                self.lock = None
