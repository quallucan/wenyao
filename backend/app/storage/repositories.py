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
        providers = await self.rows("SELECT * FROM providers ORDER BY created_at DESC,id DESC")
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
