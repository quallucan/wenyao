import hmac
import json
import logging
import re
from uuid import uuid4

from fastapi.exceptions import RequestValidationError
from starlette.datastructures import Headers, MutableHeaders
from starlette.exceptions import HTTPException
from starlette.responses import JSONResponse

from app.api.schemas.common import Error
from app.core.config import Config
from app.core.errors import AppError, invalid
from app.core.errors import ErrorCode as E
from app.core.types import UUID_PATTERN

STATUS = {
    404: E.E_SYSTEM_NOT_FOUND,
    405: E.E_SYSTEM_METHOD,
    413: E.E_VALIDATION_BODY_TOO_LARGE,
    415: E.E_VALIDATION_MEDIA_TYPE,
    400: E.E_VALIDATION_SCHEMA_ERROR,
    422: E.E_VALIDATION_SCHEMA_ERROR,
    403: E.E_AUTH_FORBIDDEN,
}


def failure(exc, rid):
    return JSONResponse(
        Error.from_exception(exc, rid).model_dump(mode="json"), status_code=exc.status
    )


async def http_error(request, exc: HTTPException):
    return failure(
        AppError(STATUS.get(exc.status_code, E.E_SYSTEM_INTERNAL_ERROR)), request.state.request_id
    )


async def validation_error(request, exc: RequestValidationError):
    line = None
    for error in exc.errors():
        loc = error.get("loc", ())
        if len(loc) > 2 and loc[:2] == ("body", "terms") and isinstance(loc[2], int):
            line = loc[2] + 1
            break
    return failure(invalid(line=line), request.state.request_id)


def authorize(headers, scope, config):
    local = config.mode == "sidecar"
    host = config.host
    if ":" in host:
        host = "[" + host + "]"
    peer = (scope.get("client") or ("", 0))[0]
    hosts = {f"{host}:{config.port}"}
    # No CLI listener uses port zero after binding. These names are ASGI test-only.
    if config.port == 0:
        hosts.add("testserver")
    if (
        len(headers.getlist("host")) != 1
        or headers["host"] not in hosts
        or (local and peer != "127.0.0.1" and not (config.port == 0 and peer == "testclient"))
        or "origin" in headers
        or "access-control-request-method" in headers
    ):
        raise AppError(E.E_AUTH_FORBIDDEN)
    auth = headers.getlist("authorization")
    sessions = headers.getlist("x-session-token")
    if local:
        if (
            auth
            or len(sessions) != 1
            or not re.fullmatch("[a-f0-9]{64}", sessions[0])
            or not hmac.compare_digest(sessions[0], config.token or "")
        ):
            raise AppError(E.E_AUTH_SESSION_INVALID)
    elif (
        sessions
        or len(auth) != 1
        or not hmac.compare_digest(auth[0].encode(), f"Bearer {config.remote_bearer}".encode())
    ):
        raise AppError(E.E_AUTH_BEARER_INVALID)


def accepts(headers, media):
    options = {}
    for value in headers.getlist("accept"):
        for token in value.lower().split(","):
            name, *params = token.split(";")
            quality = 1.0
            for param in params:
                if param.strip().startswith("q="):
                    try:
                        quality = float(param.strip()[2:])
                    except ValueError:
                        quality = 0
            options[name.strip()] = quality
    for name in (media, media.split("/")[0] + "/*", "*/*"):
        if name in options:
            return 0 < options[name] <= 1
    return not options


def response_media(path, body):
    if re.fullmatch(r"/api/v1/documents/[^/]+/pages/[^/]+", path):
        return "image/png"
    if path.endswith("/stream"):
        return "text/event-stream"
    if (
        path in ("/api/v1/translate/text", "/api/v1/translate/word")
        or path.startswith("/api/v1/documents/")
        and path.endswith("/export")
    ):
        try:
            obj = json.loads(body)
        except (ValueError, RecursionError):
            raise invalid() from None
        if isinstance(obj, dict):
            if path.endswith("/export"):
                return "application/pdf" if obj.get("format") == "pdf" else "text/markdown"
            if obj.get("stream", True):
                return "text/event-stream"
    return "application/json"


async def guard_body(scope, headers, receive, config):
    path = scope["path"]
    content = headers.get("content-type", "").partition(";")[0].lower().strip()
    multipart = content == "multipart/form-data" and path in (
        "/api/v1/documents",
        "/api/v1/glossaries",
    )
    document = multipart and path == "/api/v1/documents"
    limit = config.max_upload_bytes + 65536 if document else config.max_body_bytes
    too_large = E.E_DOC_FILE_TOO_LARGE if document else E.E_VALIDATION_BODY_TOO_LARGE
    lengths = headers.getlist("content-length")
    if lengths:
        if len(lengths) > 1 or not re.fullmatch("[0-9]{1,20}", lengths[0]):
            raise invalid()
        if int(lengths[0]) > limit:
            raise AppError(too_large)
    data = bytearray()
    while True:
        message = await receive()
        if message["type"] == "http.disconnect":
            return None
        chunk = message.get("body", b"")
        if len(data) + len(chunk) > limit:
            raise AppError(too_large)
        data.extend(chunk)
        if not message.get("more_body"):
            break
    if data:
        if len(headers.getlist("content-type")) != 1 or (
            not multipart and content != "application/json"
        ):
            raise AppError(E.E_VALIDATION_MEDIA_TYPE)
        if scope["method"] in ("GET", "DELETE") or path in (
            "/api/v1/system/shutdown",
            "/api/v1/settings/export",
            "/api/v1/local-runtime/unload",
        ):
            raise invalid()
        if not multipart:
            try:
                data.decode("utf-8")
            except UnicodeError:
                raise invalid() from None
    if not accepts(headers, response_media(path, data)):
        raise AppError(E.E_VALIDATION_ACCEPT)
    sent = False

    async def replay():
        nonlocal sent
        if sent:
            return await receive()
        sent = True
        return {"type": "http.request", "body": bytes(data), "more_body": False}

    return replay


class RequestGuard:
    """Pure ASGI: no response buffering or extra receive consumer on SSE disconnect."""

    def __init__(self, app, config: Config):
        self.app = app
        self.config = config

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        headers = Headers(scope=scope)
        values = headers.getlist("x-request-id")
        valid = len(values) == 1 and re.fullmatch(UUID_PATTERN, values[0])
        rid = values[0] if valid else str(uuid4())
        scope.setdefault("state", {})["request_id"] = rid
        started = False

        async def respond(message):
            nonlocal started
            if message["type"] == "http.response.start":
                started = True
                out = MutableHeaders(scope=message)
                out["X-Request-Id"] = rid
                out["Cache-Control"] = "no-store"
            await send(message)

        try:
            if not valid:
                raise invalid("X-Request-Id")
            authorize(headers, scope, self.config)
            guarded = await guard_body(scope, headers, receive, self.config)
            if guarded:
                await self.app(scope, guarded, respond)
            return
        except AppError as exc:
            error = exc
        except Exception:  # noqa: BLE001 - last boundary before sending an HTTP response
            error = AppError(E.E_SYSTEM_INTERNAL_ERROR)
            logging.getLogger(__name__).error(
                "failure", extra={"code": error.code, "request_id": rid}
            )
        if started:
            # Streaming producers own their terminal frame; never append HTTP JSON.
            raise RuntimeError("response already started") from None
        await failure(error, rid)(scope, receive, respond)
