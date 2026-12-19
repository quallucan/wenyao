from typing import Annotated

from fastapi import Depends, Request
from pydantic import BaseModel

from .container import Container
from .errors import AppError, ErrorCode, invalid


async def get_container(request: Request) -> Container:
    return request.app.state.container


async def available(request: Request):
    if request.app.state.container.shutdown.is_set():
        raise AppError(ErrorCode.E_SYSTEM_UNAVAILABLE)
    query = request.query_params
    if query:
        allowed = set()
        for field in request.scope["route"].dependant.query_params:
            annotation = field.field_info.annotation
            if isinstance(annotation, type) and issubclass(annotation, BaseModel):
                allowed.update(annotation.model_fields)
            else:
                allowed.add(field.alias)
        if len(query.multi_items()) != len(query) or not set(query) <= allowed:
            raise invalid("query")


Services = Annotated[Container, Depends(get_container)]
