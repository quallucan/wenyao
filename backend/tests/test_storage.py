import json
import sqlite3
from contextlib import closing
from uuid import uuid4

import pytest
from conftest import BASE
from keyring.backends.fail import Keyring as Failed
from keyring.backends.null import Keyring as Null

from app.core.errors import AppError, ErrorCode
from app.platform.secrets import Credentials, KeyringSecretStore
from app.storage import engine
from app.storage.unit_of_work import Database, UnitOfWork


async def test_schema_and_lock(paths):
    db = Database(paths.db)
    await db.start()
    try:
        async with db.engine.connect() as conn:
            for key, value in {
                "journal_mode": "wal",
                "foreign_keys": 1,
                "busy_timeout": 3000,
                "synchronous": 2,
                "wal_autocheckpoint": 1000,
            }.items():
                assert (await conn.exec_driver_sql("PRAGMA " + key)).scalar() == value
            tables = (await conn.exec_driver_sql("PRAGMA table_list")).all()
            assert len([r for r in tables if r.strict]) == 10
            assert (
                await conn.exec_driver_sql("SELECT version_num FROM alembic_version")
            ).scalar() == "0003_local_llama"
        assert not paths.db.with_suffix(".migration-backup").exists()
        with pytest.raises(AppError) as exc:
            await Database(paths.db).start()
        assert exc.value.code == ErrorCode.E_SYSTEM_DB_LOCKED
        with closing(sqlite3.connect(paths.db)) as external:
            external.execute("BEGIN IMMEDIATE")
            with pytest.raises(AppError) as exc:
                async with UnitOfWork(db)(write=True):
                    pytest.fail("write unexpectedly acquired")
            assert exc.value.code == ErrorCode.E_SYSTEM_DB_LOCKED
            external.rollback()
        async with UnitOfWork(db)(write=True) as tx:
            await tx.settings.bootstrap("{}", "now")
    finally:
        await db.close()


async def test_upgrade_preserves_provider_and_dependents(paths):
    from alembic import command

    db = Database(paths.db)
    async with db.engine.begin() as conn:
        await conn.run_sync(lambda c: command.upgrade(engine._config(c), "0001_initial"))
        await conn.exec_driver_sql("""INSERT INTO providers VALUES
            ('p','name','gemini','https://example.org','cred',NULL,NULL,0,1,'now','now')""")
        await conn.exec_driver_sql("""INSERT INTO model_profiles VALUES
            ('m','p','demo',8192,0.15,1,4096,60,1,1,0)""")
        await conn.exec_driver_sql("""INSERT INTO translation_history VALUES
            ('h','rid','text','a','zh',NULL,'b','p','demo',1,0,'now')""")
        tables = ["providers", "model_profiles", "translation_history"]
        before = [(await conn.exec_driver_sql(f"SELECT * FROM {t}")).all() for t in tables]
    await db.start()
    try:
        async with db.engine.begin() as conn:
            assert [
                (await conn.exec_driver_sql(f"SELECT * FROM {t}")).all() for t in tables
            ] == before
            for kind in ("mineru_ocr", "mistral_ocr", "llama_cpp_local"):
                await conn.exec_driver_sql("UPDATE providers SET adapter_type=?", (kind,))
            assert (await conn.exec_driver_sql("PRAGMA foreign_keys")).scalar_one() == 1
            assert not (await conn.exec_driver_sql("PRAGMA foreign_key_check")).all()
            assert (await conn.exec_driver_sql("PRAGMA integrity_check")).all() == [("ok",)]
        assert engine._current(paths.db)
    finally:
        await db.close()


async def test_current_schema_skips_alembic(paths, monkeypatch):
    from alembic.script import ScriptDirectory

    assert (
        ScriptDirectory.from_config(engine._config(None)).get_current_head() == engine.SCHEMA_HEAD
    )
    db = Database(paths.db)
    await db.start()
    await db.close()
    assert engine._current(paths.db)
    monkeypatch.setattr(engine, "_pending", lambda _: pytest.fail("unexpected Alembic check"))
    await db.start()
    await db.close()
    with closing(sqlite3.connect(paths.db)) as conn:
        conn.execute("DROP TABLE providers")
        with pytest.raises(RuntimeError, match="STRICT"):
            await db.start()
        conn.execute("UPDATE alembic_version SET version_num='older'")
        conn.commit()
    assert not engine._current(paths.db)


async def test_failed_migration_restores_online_backup(paths, monkeypatch):
    with closing(sqlite3.connect(paths.db)) as conn:
        conn.execute("CREATE TABLE saved(value TEXT)")
        conn.execute("INSERT INTO saved VALUES('unchanged')")
        conn.commit()

    def broken(config, revision):
        c = config.attributes["connection"]
        c.exec_driver_sql("DROP TABLE saved")
        c.commit()  # force a destructive partial commit to exercise actual restore
        raise RuntimeError("simulated upgrade failure")

    with monkeypatch.context() as patch:
        patch.setattr("alembic.command.upgrade", broken)
        with pytest.raises(RuntimeError, match="simulated"):
            await Database(paths.db).start()
    with closing(sqlite3.connect(paths.db)) as conn:
        assert conn.execute("SELECT * FROM saved").fetchall() == [("unchanged",)]
    db = Database(paths.db)
    await db.start()
    await db.close()
    assert not paths.db.with_suffix(".migration-backup").exists()


def seed_job(db, uid, status="running", route=None):
    db.execute(
        """INSERT INTO document_jobs(id,file_name,file_format,file_hash,status,total_chunks,ir_json,config_json,created_at,updated_at)
        VALUES(?,'a.txt','txt',?,?,3,'{}',?,'time','time')""",
        (uid, "f" * 64, status, json.dumps({"route": route}) if route else None),
    )
    for index, state in enumerate(("running", "waiting", "completed")):
        db.execute(
            """INSERT INTO document_chunks(id,doc_id,chunk_index,section_path,block_refs_json,source_markdown,protected_placeholders_json,status,translated_markdown,updated_at)
            VALUES(?,?,?,'[]','[]','src','[]',?,?,'time')""",
            (str(uuid4()), uid, index, state, "preserved" if state == "completed" else None),
        )


async def test_recovery_and_pending_secret_compensation(app, paths):
    c = app.state.container
    await c.db.start()
    await c.db.close()
    stale = "old"
    live = "current"
    await c.secrets.put(stale, Credentials("x"))
    await c.secrets.put(live, Credentials("y"))
    with closing(sqlite3.connect(paths.db)) as conn:
        for status in ["waiting", "pausing", "running"]:
            seed_job(conn, str(uuid4()), status)
        conn.execute(
            "INSERT INTO providers VALUES(?,'lab','gemini','https://public.example',?,NULL,NULL,0,1,'t','t')",
            (str(uuid4()), live),
        )
        for key in (stale, live):
            conn.execute("INSERT INTO credential_cleanup VALUES(?,'now')", (key,))
        conn.commit()
    await c.start()
    try:
        assert await c.secrets.get(stale) is None and await c.secrets.get(live) == Credentials("y")
        with closing(sqlite3.connect(paths.db)) as conn:
            assert (
                conn.execute("SELECT status,completed_chunks FROM document_jobs").fetchall()
                == [("paused", 1)] * 3
            )
            assert conn.execute(
                "SELECT count(*) FROM document_chunks WHERE status='pending'"
            ).fetchone() == (6,)
            assert conn.execute(
                "SELECT count(*) FROM document_chunks WHERE translated_markdown='preserved'"
            ).fetchone() == (3,)
            assert conn.execute("SELECT * FROM credential_cleanup").fetchall() == [(live, "now")]
            assert conn.execute("SELECT id,revision FROM app_settings").fetchall() == [(1, 1)]
    finally:
        await c.close()


def test_unfinished_job_locks_endpoint(client, samples, paths):
    body = samples[20]["body"]
    uid = client.post(BASE + "/providers", json=body).json()["provider_id"]
    url = BASE + "/providers/" + uid
    with closing(sqlite3.connect(paths.db)) as db:
        seed_job(db, str(uuid4()), "paused", {"provider_id": uid, "model_id": "lab-7b"})
        db.commit()
    assert client.delete(url).status_code == 409
    assert client.put(url, json=dict(body, base_url="http://127.0.0.1:4500")).status_code == 409
    assert client.put(url, json=dict(body, models=[])).status_code == 409


@pytest.mark.parametrize("backend", [Failed(), Null()])
async def test_insecure_store_rejected(backend):
    vault = KeyringSecretStore(backend)
    assert not await vault.probe()
    with pytest.raises(AppError) as err:
        await vault.put("ref", Credentials("never-stored"))
    assert err.value.code == ErrorCode.E_AUTH_STORE_UNAVAILABLE
    await vault.aclose()
