"""DESIGN-02 §9.1. Alembic manages its version table; the runner sets PRAGMAs."""

from alembic import op

revision = "0001_initial"
down_revision = None

DDL = """
CREATE TABLE providers (
  id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE,
  adapter_type TEXT NOT NULL CHECK(adapter_type IN ('openai_compatible','anthropic','gemini')),
  base_url TEXT NOT NULL, credential_ref TEXT UNIQUE,
  proxy_mode TEXT CHECK(proxy_mode IN ('direct','system','manual')), proxy_url TEXT,
  is_local INTEGER NOT NULL CHECK(is_local IN (0,1)),
  enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
  CHECK((proxy_mode IS 'manual') = (proxy_url IS NOT NULL))
) STRICT;

CREATE TABLE credential_cleanup (
  credential_ref TEXT PRIMARY KEY, created_at TEXT NOT NULL
) STRICT;

CREATE TABLE model_profiles (
  id TEXT PRIMARY KEY, provider_id TEXT NOT NULL REFERENCES providers(id) ON DELETE CASCADE,
  model_name TEXT NOT NULL, context_window INTEGER NOT NULL CHECK(context_window BETWEEN 1024 AND 10000000),
  temperature REAL NOT NULL DEFAULT 0.15 CHECK(temperature BETWEEN 0 AND 2),
  top_p REAL NOT NULL DEFAULT 1 CHECK(top_p>0 AND top_p<=1),
  max_tokens INTEGER NOT NULL CHECK(max_tokens BETWEEN 1 AND 1000000 AND max_tokens<context_window),
  timeout_seconds INTEGER NOT NULL CHECK(timeout_seconds BETWEEN 5 AND 600),
  supports_stream INTEGER NOT NULL CHECK(supports_stream IN (0,1)),
  stream_enabled INTEGER NOT NULL CHECK(stream_enabled IN (0,1)),
  include_usage INTEGER NOT NULL CHECK(include_usage IN (0,1)),
  UNIQUE(provider_id,model_name)
) STRICT;

CREATE TABLE app_settings (
  id INTEGER PRIMARY KEY CHECK(id=1), schema_version INTEGER NOT NULL CHECK(schema_version>=1),
  settings_json TEXT NOT NULL CHECK(json_valid(settings_json)),
  revision INTEGER NOT NULL CHECK(revision>=1), updated_at TEXT NOT NULL
) STRICT;

CREATE TABLE glossaries (
  id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
) STRICT;
CREATE TABLE glossary_terms (
  id TEXT PRIMARY KEY, glossary_id TEXT NOT NULL REFERENCES glossaries(id) ON DELETE CASCADE,
  source TEXT NOT NULL, target TEXT NOT NULL, note TEXT NOT NULL DEFAULT '',
  position INTEGER NOT NULL CHECK(position>=0),
  UNIQUE(glossary_id,source), UNIQUE(glossary_id,position)
) STRICT;

CREATE TABLE translation_history (
  id TEXT PRIMARY KEY, request_id TEXT NOT NULL UNIQUE,
  task_type TEXT NOT NULL CHECK(task_type IN ('word','text')),
  source_text TEXT NOT NULL, target_language TEXT NOT NULL, detected_language TEXT,
  result_text TEXT NOT NULL, provider_id TEXT REFERENCES providers(id) ON DELETE SET NULL,
  model_name TEXT NOT NULL, tokens_used INTEGER CHECK(tokens_used>=0),
  is_pinned INTEGER NOT NULL DEFAULT 0 CHECK(is_pinned IN (0,1)), created_at TEXT NOT NULL
) STRICT;
CREATE INDEX history_time ON translation_history(created_at DESC,id DESC);
CREATE INDEX history_kind ON translation_history(task_type,created_at DESC,id DESC);
CREATE INDEX history_pin ON translation_history(is_pinned,created_at DESC,id DESC);
CREATE INDEX history_provider ON translation_history(provider_id);

CREATE TABLE document_jobs (
  id TEXT PRIMARY KEY, file_name TEXT NOT NULL,
  file_format TEXT NOT NULL CHECK(file_format IN ('pdf','docx','markdown','txt','latex')),
  file_hash TEXT NOT NULL CHECK(length(file_hash)=64),
  status TEXT NOT NULL CHECK(status IN
    ('ready','running','waiting','pausing','paused','cancelled','failed','completed')),
  run_id TEXT, source_language TEXT NOT NULL DEFAULT 'auto', target_language TEXT NOT NULL DEFAULT 'auto',
  detected_language_label TEXT, total_chunks INTEGER NOT NULL CHECK(total_chunks BETWEEN 1 AND 10000),
  completed_chunks INTEGER NOT NULL DEFAULT 0 CHECK(completed_chunks BETWEEN 0 AND total_chunks),
  ir_json_path TEXT, ir_json TEXT NOT NULL CHECK(json_valid(ir_json)),
  config_json TEXT CHECK(config_json IS NULL OR json_valid(config_json)),
  memory_json TEXT NOT NULL DEFAULT '[]' CHECK(json_valid(memory_json)),
  warnings_json TEXT NOT NULL DEFAULT '[]' CHECK(json_valid(warnings_json)),
  error_json TEXT CHECK(error_json IS NULL OR json_valid(error_json)),
  retry_at TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
) STRICT;
CREATE INDEX jobs_time ON document_jobs(created_at DESC,id DESC);
CREATE INDEX jobs_status ON document_jobs(status,updated_at);
CREATE UNIQUE INDEX jobs_run ON document_jobs(run_id) WHERE run_id IS NOT NULL;

CREATE TABLE document_chunks (
  id TEXT PRIMARY KEY, doc_id TEXT NOT NULL REFERENCES document_jobs(id) ON DELETE CASCADE,
  chunk_index INTEGER NOT NULL CHECK(chunk_index>=0),
  section_path TEXT NOT NULL CHECK(json_valid(section_path)),
  block_refs_json TEXT NOT NULL CHECK(json_valid(block_refs_json)),
  source_markdown TEXT NOT NULL,
  protected_placeholders_json TEXT NOT NULL CHECK(json_valid(protected_placeholders_json)),
  translated_markdown TEXT,
  status TEXT NOT NULL CHECK(status IN
    ('pending','running','waiting','completed','preserved','failed','cancelled')),
  run_id TEXT, retry_count INTEGER NOT NULL DEFAULT 0 CHECK(retry_count>=0),
  error_code TEXT, usage_json TEXT CHECK(usage_json IS NULL OR json_valid(usage_json)),
  backup_json TEXT CHECK(backup_json IS NULL OR json_valid(backup_json)),
  updated_at TEXT NOT NULL,
  CHECK(status NOT IN ('completed','preserved') OR translated_markdown IS NOT NULL),
  UNIQUE(doc_id,chunk_index)
) STRICT;
CREATE INDEX chunks_queue ON document_chunks(doc_id,status,chunk_index);
"""


def upgrade():
    for statement in DDL.strip().rstrip(";").split(";"):
        op.get_bind().exec_driver_sql(statement)


def downgrade():
    raise RuntimeError("Downgrades are not supported")
