"""Connection-scoped repositories. Parameters never enter SQL text or logging."""

import json
from uuid import uuid4

from sqlalchemy.ext.asyncio import AsyncConnection

from app.core.errors import AppError, ErrorCode


class Repository:
    def __init__(self, connection: AsyncConnection):
        self.connection = connection
        self.execute = connection.exec_driver_sql

    async def one(self, sql, args=()):
        row = (await self.execute(sql, args)).mappings().one_or_none()
        if row is None:
            raise AppError(ErrorCode.E_SYSTEM_NOT_FOUND)
        return dict(row)

    async def rows(self, sql, args=()):
        return [dict(r) for r in (await self.execute(sql, args)).mappings()]


class SettingsRepository(Repository):
    async def bootstrap(self, defaults, now):
        await self.execute("INSERT OR IGNORE INTO app_settings VALUES(1,1,?,1,?)", (defaults, now))

    async def get(self):
        return (await self.one("SELECT settings_json FROM app_settings WHERE id=1"))[
            "settings_json"
        ]

    async def revision(self):
        return (await self.one("SELECT revision FROM app_settings WHERE id=1"))["revision"]

    async def save(self, data, now):
        await self.execute(
            "UPDATE app_settings SET settings_json=?, revision=revision+1,updated_at=? WHERE id=1",
            (data, now),
        )


class CleanupRepository(Repository):
    async def queue(self, ref, now):
        await self.execute("INSERT OR IGNORE INTO credential_cleanup VALUES(?,?)", (ref, now))

    async def release(self, ref):
        await self.execute("DELETE FROM credential_cleanup WHERE credential_ref=?", (ref,))

    async def unreferenced(self):
        return (
            (
                await self.execute("""SELECT credential_ref FROM credential_cleanup c WHERE NOT EXISTS
          (SELECT 1 FROM providers p WHERE p.credential_ref=c.credential_ref)""")
            )
            .scalars()
            .all()
        )


class ProviderRepository(Repository):
    async def all(self):
        providers = await self.rows(
            """SELECT p.*, c.config_json FROM providers p
            LEFT JOIN local_provider_configs c ON c.provider_id=p.id
            ORDER BY p.created_at DESC,p.id DESC"""
        )
        profiles = {}
        for model in await self.rows("SELECT * FROM model_profiles ORDER BY rowid"):
            model.pop("id")
            model["model_id"] = model.pop("model_name")
            for k in ("supports_stream", "stream_enabled", "include_usage"):
                model[k] = bool(model[k])
            profiles.setdefault(model.pop("provider_id"), []).append(model)
        result = {}
        for row in providers:
            uid = row.pop("id")
            row.pop("updated_at")
            config = row.pop("config_json")
            row["local_engine"] = json.loads(config) if config is not None else None
            proxy = {"mode": row.pop("proxy_mode"), "url": row.pop("proxy_url")}
            result[uid] = dict(
                row,
                provider_id=uid,
                models=profiles.get(uid, []),
                proxy=proxy if proxy["mode"] else None,
                is_local=bool(row["is_local"]),
                enabled=bool(row["enabled"]),
            )
        return result

    async def save(self, uid, provider, ref, now):
        proxy = provider.proxy
        await self.execute(
            """INSERT INTO providers VALUES(?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET name=excluded.name,adapter_type=excluded.adapter_type,
            base_url=excluded.base_url,credential_ref=excluded.credential_ref,proxy_mode=excluded.proxy_mode,
            proxy_url=excluded.proxy_url,is_local=excluded.is_local,enabled=excluded.enabled,updated_at=excluded.updated_at""",
            (
                uid,
                provider.name,
                provider.adapter_type,
                provider.base_url,
                ref,
                proxy and proxy.mode,
                proxy and proxy.url,
                provider.is_local,
                provider.enabled,
                now,
                now,
            ),
        )
        # Bundles omit machine-local paths; importing one must not clear an
        # existing local engine, or attach it to a different adapter.
        if provider.adapter_type != "llama_cpp_local":
            await self.execute("DELETE FROM local_provider_configs WHERE provider_id=?", (uid,))
        elif config := getattr(provider, "local_engine", None):
            await self.execute(
                """INSERT INTO local_provider_configs VALUES(?,?)
                ON CONFLICT(provider_id) DO UPDATE SET config_json=excluded.config_json""",
                (uid, config.model_dump_json()),
            )
        await self.execute("DELETE FROM model_profiles WHERE provider_id=?", (uid,))
        if provider.models:
            await self.execute(
                "INSERT INTO model_profiles VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                [
                    (
                        str(uuid4()),
                        uid,
                        m.model_id,
                        m.context_window,
                        m.temperature,
                        m.top_p,
                        m.max_tokens,
                        m.timeout_seconds,
                        m.supports_stream,
                        m.stream_enabled,
                        m.include_usage,
                    )
                    for m in provider.models
                ],
            )

    async def delete(self, uid):
        await self.execute("DELETE FROM providers WHERE id=?", (uid,))


class DocumentRepository(Repository):
    fields = "id AS doc_id,file_name,file_format,status,total_chunks,completed_chunks,target_language,detected_language_label,run_id,created_at,updated_at"

    async def page(self, status, offset, limit):
        where = " WHERE (? IS NULL OR status=?)"
        total = (
            await self.one("SELECT count(*) AS n FROM document_jobs" + where, (status, status))
        )["n"]
        rows = await self.rows(
            "SELECT "
            + self.fields
            + " FROM document_jobs"
            + where
            + " ORDER BY created_at DESC,id DESC LIMIT ? OFFSET ?",
            (status, status, limit, offset),
        )
        return rows, total

    async def load(self, uid):
        doc = await self.one(
            "SELECT "
            + self.fields
            + ",ir_json,file_hash,config_json,memory_json,warnings_json,error_json FROM document_jobs WHERE id=?",
            (uid,),
        )
        for name in ("config", "memory", "warnings", "error"):
            doc[name] = json.loads(doc.pop(name + "_json") or "null")
        chunks = await self.rows(
            "SELECT id AS chunk_id,chunk_index,section_path,source_markdown,translated_markdown,status,retry_count,error_code,block_refs_json,protected_placeholders_json,usage_json,backup_json FROM document_chunks WHERE doc_id=? ORDER BY chunk_index",
            (uid,),
        )
        for c in chunks:
            for key in (
                "section_path",
                "block_refs_json",
                "protected_placeholders_json",
                "usage_json",
                "backup_json",
            ):
                c[key] = json.loads(c[key] or "null")
        return doc, chunks

    async def create(self, uid, name, ir, chunks, warnings, now):
        await self.execute(
            """INSERT INTO document_jobs(id,file_name,file_format,file_hash,ir_json,status,total_chunks,warnings_json,created_at,updated_at)
        VALUES(?,?,?,?,?,'ready',?,?,?,?)""",
            (
                uid,
                name,
                ir.format,
                ir.file_hash,
                ir.model_dump_json(),
                len(chunks),
                json.dumps(warnings),
                now,
                now,
            ),
        )
        await self.replace(uid, chunks, now)

    async def replace(self, uid, chunks, now):
        await self.execute("DELETE FROM document_chunks WHERE doc_id=?", (uid,))
        await self.execute(
            """INSERT INTO document_chunks(id,doc_id,chunk_index,section_path,block_refs_json,source_markdown,protected_placeholders_json,status,updated_at)
        VALUES(?,?,?,?,?,?,?,'pending',?)""",
            [
                (
                    c["chunk_id"],
                    uid,
                    c["chunk_index"],
                    json.dumps(c["section_path"]),
                    json.dumps(c["block_refs_json"]),
                    c["source_markdown"],
                    json.dumps(c["protected_placeholders_json"], ensure_ascii=False),
                    now,
                )
                for c in chunks
            ],
        )

    async def save_job(self, d, expected, now):
        config = d["config"]
        result = await self.execute(
            """UPDATE document_jobs SET status=?,run_id=?,total_chunks=?,completed_chunks=?,source_language=?,target_language=?,detected_language_label=?,config_json=?,memory_json=?,warnings_json=?,error_json=?,updated_at=? WHERE id=? AND run_id IS ? AND status IN ('ready','paused','failed','completed','running','waiting','pausing')""",
            (
                d["status"],
                d["run_id"],
                d["total_chunks"],
                d["completed_chunks"],
                config["source"],
                d["target_language"],
                d["detected_language_label"],
                json.dumps(config, ensure_ascii=False),
                json.dumps(d["memory"]),
                json.dumps(d["warnings"]),
                json.dumps(d["error"]) if d["error"] else None,
                now,
                d["doc_id"],
                expected,
            ),
        )
        if not result.rowcount:
            raise AppError(ErrorCode.E_SYSTEM_CONFLICT)

    async def save_chunk(self, c, doc, now):
        result = await self.execute(
            """UPDATE document_chunks SET status=?,run_id=?,translated_markdown=?,retry_count=?,error_code=?,usage_json=?,backup_json=?,updated_at=?
        WHERE id=? AND doc_id=? AND EXISTS(SELECT 1 FROM document_jobs WHERE id=? AND run_id=?)""",
            (
                c["status"],
                doc["run_id"],
                c["translated_markdown"],
                c["retry_count"],
                c["error_code"],
                json.dumps(c["usage_json"]) if c["usage_json"] else None,
                json.dumps(c["backup_json"]) if c["backup_json"] else None,
                now,
                c["chunk_id"],
                doc["doc_id"],
                doc["doc_id"],
                doc["run_id"],
            ),
        )
        if not result.rowcount:
            raise AppError(ErrorCode.E_SYSTEM_CONFLICT)

    async def active_routes(self):
        rows = await self.rows("""SELECT json_extract(config_json,'$.route.provider_id') AS provider_id,
            json_extract(config_json,'$.route.model_id') AS model_id FROM document_jobs
            WHERE status NOT IN ('cancelled','completed') AND config_json IS NOT NULL""")
        return [(r["provider_id"], r["model_id"]) for r in rows]

    async def recover(self, now):
        # A retry may have displaced committed content. Restore it before resetting in-flight chunks.
        await self.execute(
            """UPDATE document_chunks SET
            status=json_extract(backup_json,'$.status'), translated_markdown=json_extract(backup_json,'$.translated_markdown'),
            usage_json=json_extract(backup_json,'$.usage'),error_code=json_extract(backup_json,'$.error_code'),
            backup_json=NULL,updated_at=? WHERE backup_json IS NOT NULL""",
            (now,),
        )
        await self.execute(
            "UPDATE document_chunks SET status='pending',run_id=NULL,updated_at=? WHERE status IN ('running','waiting')",
            (now,),
        )
        await self.execute(
            """UPDATE document_jobs SET status='paused',retry_at=NULL,updated_at=?,
            completed_chunks=(SELECT count(*) FROM document_chunks WHERE doc_id=document_jobs.id AND status IN ('completed','preserved'))
            WHERE status IN ('running','waiting','pausing')""",
            (now,),
        )


class GlossaryRepository(Repository):
    async def all(self, uid=None):
        rows = await self.rows(
            "SELECT id AS glossary_id,name,created_at FROM glossaries WHERE (? IS NULL OR id=?) ORDER BY created_at DESC,id DESC",
            (uid, uid),
        )
        if uid and not rows:
            raise AppError(ErrorCode.E_SYSTEM_NOT_FOUND)
        for row in rows:
            row["terms"] = await self.rows(
                "SELECT source,target,note FROM glossary_terms WHERE glossary_id=? ORDER BY position",
                (row["glossary_id"],),
            )
        return rows

    async def write(self, uid, body, now):
        if uid:
            await self.one("SELECT id FROM glossaries WHERE id=?", (uid,))
            await self.execute(
                "UPDATE glossaries SET name=?,updated_at=? WHERE id=?", (body.name, now, uid)
            )
            await self.execute("DELETE FROM glossary_terms WHERE glossary_id=?", (uid,))
        else:
            uid = str(uuid4())
            await self.execute("INSERT INTO glossaries VALUES(?,?,?,?)", (uid, body.name, now, now))
        if body.terms:
            await self.execute(
                "INSERT INTO glossary_terms VALUES(?,?,?,?,?,?)",
                [
                    (str(uuid4()), uid, t.source, t.target, t.note, i)
                    for i, t in enumerate(body.terms)
                ],
            )
        return (await self.all(uid))[0]

    async def delete(self, uid):
        if not (await self.execute("DELETE FROM glossaries WHERE id=?", (uid,))).rowcount:
            raise AppError(ErrorCode.E_SYSTEM_NOT_FOUND)


class HistoryRepository(Repository):
    SELECT = """SELECT id AS history_id,task_type,source_text,target_language,detected_language,
        result_text,provider_id,model_name,tokens_used,is_pinned,created_at FROM translation_history"""

    @staticmethod
    def where(filters):
        conditions = []
        params = []
        for key, condition in [
            ("task_type", "task_type=?"),
            ("created_from", "created_at>=?"),
            ("created_before", "created_at<?"),
            ("is_pinned", "is_pinned=?"),
        ]:
            if key in filters:
                conditions.append(condition)
                params.append(filters[key])
        if "q" in filters:
            q = "%" + filters["q"].replace("!", "!!").replace("%", "!%").replace("_", "!_") + "%"
            conditions.append("(source_text LIKE ? ESCAPE '!' OR result_text LIKE ? ESCAPE '!')")
            params.extend([q, q])
        return (" WHERE " + " AND ".join(conditions) if conditions else ""), tuple(params)

    async def page(self, filters, offset, limit):
        where, args = self.where(filters)
        total = (
            await self.execute("SELECT count(*) FROM translation_history" + where, args)
        ).scalar_one()
        items = await self.rows(
            self.SELECT + where + " ORDER BY created_at DESC,id DESC LIMIT ? OFFSET ?",
            args + (limit, offset),
        )
        for row in items:
            row["is_pinned"] = bool(row["is_pinned"])
        return {"items": items, "total": total, "offset": offset, "limit": limit}

    async def get(self, uid):
        row = await self.one(self.SELECT + " WHERE id=?", (uid,))
        row["is_pinned"] = bool(row["is_pinned"])
        return row

    async def pin(self, uid, pinned):
        await self.execute("UPDATE translation_history SET is_pinned=? WHERE id=?", (pinned, uid))
        return await self.get(uid)

    async def expire(self, cutoff):
        await self.execute(
            "DELETE FROM translation_history WHERE is_pinned=0 AND created_at<?", (cutoff,)
        )

    async def insert(self, request_id, item):
        if json.loads(await SettingsRepository(self.connection).get())["history_days"] == 0:
            return None
        await self.execute(
            "INSERT INTO translation_history VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
            (
                item.history_id,
                request_id,
                item.task_type,
                item.source_text,
                item.target_language,
                item.detected_language,
                item.result_text,
                item.provider_id,
                item.model_name,
                item.tokens_used,
                item.is_pinned,
                item.created_at,
            ),
        )
        return item.history_id

    async def delete(self, uid):
        if not (await self.execute("DELETE FROM translation_history WHERE id=?", (uid,))).rowcount:
            raise AppError(ErrorCode.E_SYSTEM_NOT_FOUND)

    async def delete_many(self, filters):
        where, args = self.where(filters)
        return (await self.execute("DELETE FROM translation_history" + where, args)).rowcount
