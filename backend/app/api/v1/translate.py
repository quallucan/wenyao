from fastapi import APIRouter, Request

from app.api.schemas.common import Accepted, Done, Error, Text, Word
from app.api.sse import EVENTS
from app.core.deps import Services
from app.core.errors import invalid
from app.core.types import U

router = APIRouter(prefix="/translate")
RESPONSES = {status: {"model": Error} for status in (409, 429, 502, 504)}
RESPONSES[200] = {
    "content": {
        "text/event-stream": {
            "schema": {"type": "string"},
            "x-sse-events": {
                event: {"$ref": f"#/components/schemas/{model.__name__}"}
                for event, model in EVENTS.items()
            },
        }
    }
}


async def instant(c, request, body):
    if "last-event-id" in request.headers:
        raise invalid("Last-Event-ID")
    return await c.translation.translate(request.state.request_id, body, request.receive)


@router.post("/word", response_model=Done, responses=RESPONSES)
async def word(c: Services, request: Request, body: Word):
    return await instant(c, request, body)


@router.post("/text", response_model=Done, responses=RESPONSES)
async def text(c: Services, request: Request, body: Text):
    return await instant(c, request, body)


@router.post("/cancel/{request_id}", status_code=202, responses={409: {"model": Error}})
async def cancel(c: Services, request_id: U) -> Accepted:
    c.translation.cancel(request_id)
    return Accepted(accepted=True)
