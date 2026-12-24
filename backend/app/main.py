from __future__ import annotations

import os
import sys
from contextlib import asynccontextmanager
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from fastapi import FastAPI

    from app.core.config import Config


def operation_id(route):
    path = route.path.removeprefix("/api/v1").replace("/", "_").replace("{", "").replace("}", "")
    return next(iter(route.methods)).lower() + path


def create_app(config: Config | None = None, **dependencies) -> FastAPI:
    from fastapi import Depends, FastAPI
    from fastapi.exceptions import RequestValidationError
    from starlette.exceptions import HTTPException

    from app.api.middleware import RequestGuard, http_error, validation_error
    from app.api.schemas.common import Error
    from app.api.schemas.documents import LocalFile
    from app.api.schemas.preferences import GlossaryWrite
    from app.api.sse import EVENTS
    from app.api.v1 import (
        documents,
        glossaries,
        history,
        local_runtime,
        providers,
        settings,
        system,
        translate,
    )
    from app.core.config import Config
    from app.core.container import Container
    from app.core.deps import available

    c = Container(config or Config(), **dependencies)

    @asynccontextmanager
    async def lifespan(app):
        try:
            await c.start()
            yield
        finally:
            await c.close()

    app = FastAPI(
        title="文鳐",
        version=c.config.app_version,
        docs_url=None,
        redoc_url=None,
        openapi_url=None,
        redirect_slashes=False,
        lifespan=lifespan,
        generate_unique_id_function=operation_id,
        dependencies=[Depends(available)],
        exception_handlers={HTTPException: http_error, RequestValidationError: validation_error},
    )
    app.state.container = c
    app.add_middleware(RequestGuard, config=c.config)
    common = {
        status: {"model": Error} for status in [401, 403, 404, 405, 406, 413, 415, 422, 500, 503]
    }
    for module in (
        system,
        translate,
        documents,
        providers,
        settings,
        glossaries,
        history,
        local_runtime,
    ):
        app.include_router(module.router, prefix="/api/v1", responses=common)
    base_schema = app.openapi

    def schema():
        result = base_schema()
        definition = GlossaryWrite.model_json_schema(ref_template="#/components/schemas/{model}")
        definition.pop("$defs", None)
        components = result["components"]
        components["schemas"]["GlossaryWrite"] = definition
        for model in (LocalFile, *EVENTS.values()):
            schema = model.model_json_schema(ref_template="#/components/schemas/{model}")
            for name, value in schema.pop("$defs", {}).items():
                components["schemas"].setdefault(name, value)
            components["schemas"].setdefault(model.__name__, schema)
        components["schemas"]["SettingsPatch"]["minProperties"] = 1
        components["securitySchemes"] = {
            "SessionToken": {"type": "apiKey", "in": "header", "name": "X-Session-Token"},
            "BearerAuth": {"type": "http", "scheme": "bearer"},
        }
        result["security"] = [{"SessionToken": []}, {"BearerAuth": []}]
        request_id = {
            "name": "X-Request-Id",
            "in": "header",
            "required": True,
            "schema": components["schemas"]["Error"]["properties"]["request_id"],
        }
        for path in result["paths"].values():
            for operation in path.values():
                parameters = operation.setdefault("parameters", [])
                if request_id not in parameters:
                    parameters.append(request_id)
                for response in operation["responses"].values():
                    response.setdefault("headers", {})["X-Request-Id"] = {
                        "schema": request_id["schema"]
                    }
                if operation["operationId"] in {
                    "post_providers",
                    "put_providers_provider_id",
                    "delete_providers_provider_id",
                    "patch_settings",
                    "post_settings_import",
                    "post_glossaries",
                    "put_glossaries",
                    "delete_glossaries",
                }:
                    operation["responses"]["409"] = {
                        "description": "Conflict",
                        "content": {
                            "application/json": {"schema": {"$ref": "#/components/schemas/Error"}}
                        },
                        "headers": {"X-Request-Id": {"schema": request_id["schema"]}},
                    }
        return result

    app.openapi = schema
    return app


def cli():
    if len(sys.argv) == 3 and sys.argv[1] == "--parse-document":
        from app.documents.parsers.worker import run

        return run(sys.argv[2])
    if os.name == "posix":
        os.umask(0o077)
    try:
        import asyncio

        from app.core.logging import configure
        from app.platform.paths import PlatformPaths
        from app.platform.supervisor import parse_args, supervise

        options = parse_args()
        paths = PlatformPaths()
        configure(paths.logs)
        asyncio.run(
            supervise(
                options, lambda config, shutdown: create_app(config, paths=paths, shutdown=shutdown)
            )
        )
    except Exception:  # noqa: BLE001 - never leak startup exception text to the parent
        print("文鳐: backend unavailable", file=sys.stderr, flush=True)
        raise SystemExit(1) from None


if __name__ == "__main__":
    cli()
