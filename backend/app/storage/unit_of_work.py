import asyncio
import sqlite3
from contextlib import asynccontextmanager, nullcontext

from sqlalchemy.exc import IntegrityError, OperationalError

from app.core.errors import AppError, ErrorCode

from .engine import Database
from .repositories import (
    CleanupRepository,
    DocumentRepository,
    GlossaryRepository,
    HistoryRepository,
    ProviderRepository,
    SettingsRepository,
)


class Repositories:
    def __init__(self, connection):
        self.providers = ProviderRepository(connection)
        self.settings = SettingsRepository(connection)
        self.cleanup = CleanupRepository(connection)
        self.documents = DocumentRepository(connection)
        self.history = HistoryRepository(connection)
        self.glossaries = GlossaryRepository(connection)


class UnitOfWork:
    def __init__(self, db: Database):
        self.db = db

    @asynccontextmanager
    async def _writer(self):
        try:
            await asyncio.wait_for(self.db.writer.acquire(), 3)
        except TimeoutError:
            raise AppError(ErrorCode.E_SYSTEM_DB_LOCKED) from None
        try:
            yield
        finally:
            self.db.writer.release()

    @asynccontextmanager
    async def __call__(self, *, write=False):
        try:
            guard = self._writer() if write else nullcontext()
            async with guard, self.db.engine.begin() as connection:
                await connection.exec_driver_sql("BEGIN IMMEDIATE" if write else "BEGIN")
                yield Repositories(connection)
        except OperationalError as exc:
            if getattr(exc.orig, "sqlite_errorcode", 0) & 255 in {
                sqlite3.SQLITE_BUSY,
                sqlite3.SQLITE_LOCKED,
            }:
                raise AppError(ErrorCode.E_SYSTEM_DB_LOCKED) from None
            raise AppError(ErrorCode.E_SYSTEM_INTERNAL_ERROR) from None
        except IntegrityError as exc:
            if getattr(exc.orig, "sqlite_errorcode", 0) in {
                sqlite3.SQLITE_CONSTRAINT_UNIQUE,
                sqlite3.SQLITE_CONSTRAINT_PRIMARYKEY,
            }:
                raise AppError(ErrorCode.E_SYSTEM_CONFLICT) from None
            raise AppError(ErrorCode.E_SYSTEM_INTERNAL_ERROR) from None
