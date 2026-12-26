import json
import logging
from uuid import UUID, uuid4

from conftest import BASE, ROOT, TOKEN, headers
from fastapi.testclient import TestClient

from app.api.schemas.common import Error
from app.core.config import Config
from app.core.errors import DEFAULTS, ErrorCode, WarningCode
from app.core.logging import RedactionFilter
from app.main import create_app
from app.platform.secrets import MemorySecretStore


def test_catalog_and_system(client, samples, paths):
    shared = (ROOT / "shared/languages.json").read_bytes()
    assert (
        shared
        == paths.resource("languages.json").read_bytes()
        == (ROOT / "backend/assets/languages.json").read_bytes()
    )
    catalog = client.get(BASE + "/languages/catalog").json()
    assert catalog == json.loads(shared)
    items = catalog["items"]
    codes = {x["code"] for x in items}
    assert len(items) == len(codes) >= 100 and "auto" not in codes
    assert [x["code"] for x in items if x["pinned"]] == [
        "zh",
        "en",
        "ja",
        "de",
        "fr",
        "ru",
        "ko",
        "es",
        "it",
        "pt",
    ]
    assert client.get(BASE + "/languages/catalog?q=dEutSch").json() == samples[4]["response"]
    for q in ("日本語", "日语", "Japanese"):
        assert (
            client.get(BASE + "/languages/catalog", params={"q": q}).json()["items"][0]["code"]
            == "ja"
        )
    for q in ("", " " * 5, "x" * 65):
        assert client.get(BASE + "/languages/catalog", params={"q": q}).status_code == 422
    installed = client.app.state.container.fonts.typst_available
    assert client.get(BASE + "/health").json() == dict(
        samples[1]["response"],
        app_version=Config().app_version,
        status="ready" if installed else "degraded",
        typst_available=installed,
    )
    info = client.get(BASE + "/system/info").json()
    assert info["platform"] in ("windows", "linux", "macos")
    assert info == dict(
        samples[2]["response"],
        platform=info["platform"],
        formats=["pdf", "docx", "markdown", "txt", "latex"],
        pdf_parsers=["local_text", "vlm", "ocr"],
        export_engines=["markdown", "typst"] if installed else ["markdown"],
    )
    response = client.post(BASE + "/system/shutdown")
    assert response.status_code == 202 and response.json() == samples[3]["response"]
    assert client.app.state.container.shutdown.is_set()
    assert client.get(BASE + "/health").status_code == 503


def test_request_id(client):
    for rid in ("", "123", str(uuid4()).upper(), str(UUID(int=0))):
        r = client.get(BASE + "/health", headers={"X-Request-Id": rid})
        assert r.status_code == 422 and UUID(r.headers["x-request-id"]).version == 4
        assert r.json()["details"] == {"field": "X-Request-Id"}
    client.headers.clear()
    r = client.get(BASE + "/health")
    assert r.status_code == 422 and r.headers["x-request-id"] == r.json()["request_id"]


def test_unified(client):
    marker = "secret-test-body-never-echo"
    cases = [
        ("GET", "/health", {"headers": {"Origin": ""}}, 403, "E_AUTH_FORBIDDEN"),
        (
            "OPTIONS",
            "/health",
            {"headers": {"Access-Control-Request-Method": "GET"}},
            403,
            "E_AUTH_FORBIDDEN",
        ),
        ("GET", "/health", {"headers": {"Host": "attacker.example"}}, 403, "E_AUTH_FORBIDDEN"),
        (
            "GET",
            "/health",
            {"headers": {"Authorization": "Bearer " + marker}},
            401,
            "E_AUTH_SESSION_INVALID",
        ),
        (
            "GET",
            "/health",
            {"headers": {"X-Session-Token": "0" * 64}},
            401,
            "E_AUTH_SESSION_INVALID",
        ),
        ("GET", "/health/", {}, 404, "E_SYSTEM_NOT_FOUND"),
        ("POST", "/health", {}, 405, "E_SYSTEM_METHOD"),
        ("GET", "/absent", {}, 404, "E_SYSTEM_NOT_FOUND"),
        ("POST", "/providers", {"content": "bad"}, 415, "E_VALIDATION_MEDIA_TYPE"),
        (
            "GET",
            "/health",
            {"headers": {"Accept": "application/json;q=0,*/*"}},
            406,
            "E_VALIDATION_ACCEPT",
        ),
        ("POST", "/providers", {"json": {"api_key": marker}}, 422, "E_VALIDATION_SCHEMA_ERROR"),
        (
            "PATCH",
            "/settings",
            {"content": marker, "headers": {"Content-Type": "application/json"}},
            422,
            "E_VALIDATION_SCHEMA_ERROR",
        ),
        (
            "PATCH",
            "/settings",
            {"json": {"custom_prompt": "x" * (8 * 1024**2)}},
            413,
            "E_VALIDATION_BODY_TOO_LARGE",
        ),
    ]
    for method, path, kwargs, status, code in cases:
        r = client.request(method, BASE + path, **kwargs)
        assert r.status_code == status, (path, r.text[:150])
        err = Error.model_validate_json(r.content)
        assert (
            err.code == code
            and err.request_id == client.headers["X-Request-Id"] == r.headers["X-Request-Id"]
        )
        assert marker not in r.text and "input" not in r.json()["details"]
        assert r.headers["Cache-Control"] == "no-store"
    assert client.get("/openapi.json").status_code == client.get("/docs").status_code == 404
    r = client.get(BASE + "/health", headers=[("X-Session-Token", TOKEN)] * 2)
    assert r.status_code == 401
    client.headers.pop("X-Session-Token")
    assert client.get(BASE + "/health").status_code == 401


def test_remote(paths):
    remote = create_app(
        Config(mode="remote", remote_bearer="demo"), paths=paths, secrets=MemorySecretStore()
    )
    with TestClient(remote, headers={"X-Request-Id": str(uuid4())}) as c:
        assert c.get(BASE + "/health").json()["code"] == "E_AUTH_BEARER_INVALID"
        c.headers["Authorization"] = "Bearer demo"
        assert c.get(BASE + "/health").status_code == 200
        assert c.get(BASE + "/health", headers={"X-Session-Token": TOKEN}).status_code == 401
        assert c.post(BASE + "/system/shutdown").status_code == 403
        assert not remote.state.container.shutdown.is_set()


def test_internal_and_untrusted_peer(app):
    @app.get("/test")
    async def crash():
        raise RuntimeError("private-marker")

    with TestClient(app, headers=headers()) as client:
        response = client.get("/test")
        assert response.status_code == 500 and "private-marker" not in response.text
        assert response.json()["code"] == "E_SYSTEM_INTERNAL_ERROR"
    with TestClient(app, headers=headers(), client=("192.168.2.1", 100)) as client:
        assert (
            client.get(BASE + "/health", headers={"X-Forwarded-For": "127.0.0.1"}).status_code
            == 403
        )


def test_closed_enums_and_openapi(app):
    assert len(DEFAULTS) == len(ErrorCode) == 40 and len(WarningCode) == 11
    doc = (ROOT / "docs/design/02-backend-design.md").read_text(encoding="utf8")
    for code, (status, retryable, _) in DEFAULTS.items():
        assert f"|`{code}`|{status}|{str(retryable).lower()}|" in doc
    schema = app.openapi()
    assert (
        len(
            {
                operation["operationId"]
                for path in schema["paths"].values()
                for operation in path.values()
            }
        )
        == 43
    )
    assert schema["components"]["schemas"]["ErrorDetails"]["additionalProperties"] is False
    assert schema["paths"][BASE + "/settings"]["patch"]["requestBody"]["required"]


def test_redaction():
    secret = "sk-example-marker"
    record = logging.LogRecord(
        "httpx",
        40,
        "C:/private/file",
        9,
        "Bearer %s",
        (secret,),
        (ValueError, ValueError(secret), None),
    )
    record.input = {"api_key": secret, "headers": {"X-Session-Token": secret}, "text": "manuscript"}
    record.path = "https://example.org/?key=" + secret
    record.request_id = str(uuid4())
    record.status = 401
    assert RedactionFilter().filter(record)
    for x in (secret, "private", "manuscript", "https://", "input"):
        assert x not in repr(vars(record))
    assert json.loads(record.getMessage())["status"] == 401
