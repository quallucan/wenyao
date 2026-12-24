"""Extend the STRICT adapter check and store non-portable settings separately."""

from alembic import op

revision = "0003_local_llama"
down_revision = "0002_ocr_adapters"


def upgrade():
    sql = op.get_bind().exec_driver_sql
    # As in 0002, the locked startup runner disables FK actions before BEGIN.
    if sql("PRAGMA foreign_keys").scalar_one():
        raise RuntimeError("Provider rebuild requires the migration connection")
    sql("""CREATE TABLE providers_new (
      id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE,
      adapter_type TEXT NOT NULL CHECK(adapter_type IN
        ('openai_compatible','anthropic','gemini','mistral_ocr','mineru_ocr','llama_cpp_local')),
      base_url TEXT NOT NULL, credential_ref TEXT UNIQUE,
      proxy_mode TEXT CHECK(proxy_mode IN ('direct','system','manual')), proxy_url TEXT,
      is_local INTEGER NOT NULL CHECK(is_local IN (0,1)),
      enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
      created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
      CHECK((proxy_mode IS 'manual') = (proxy_url IS NOT NULL))
    ) STRICT""")
    sql("INSERT INTO providers_new SELECT * FROM providers")
    sql("DROP TABLE providers")
    sql("ALTER TABLE providers_new RENAME TO providers")
    sql("""CREATE TABLE local_provider_configs (
      provider_id TEXT PRIMARY KEY REFERENCES providers(id) ON DELETE CASCADE,
      config_json TEXT NOT NULL CHECK(json_valid(config_json))
    ) STRICT""")
    if sql("PRAGMA foreign_key_check").first() or sql("PRAGMA integrity_check").all() != [("ok",)]:
        raise RuntimeError("Provider migration verification failed")
