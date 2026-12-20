from typing import Annotated

from fastapi import APIRouter, Query

from app.api.schemas.common import Page
from app.api.schemas.preferences import Deleted, DeleteQuery, History, HistoryQuery, Pin
from app.core.deps import Services
from app.core.errors import invalid
from app.core.types import U

router = APIRouter(prefix="/history")


@router.get("")
async def history(c: Services, query: Annotated[HistoryQuery, Query()]) -> Page[History]:
    filters = query.model_dump(exclude={"offset", "limit"})
    async with c.uow() as tx:
        return await tx.history.page(filters, query.offset, query.limit)


@router.get("/{history_id}")
async def detail(c: Services, history_id: U) -> History:
    async with c.uow() as tx:
        return await tx.history.get(history_id)


@router.patch("/{history_id}")
async def pin(c: Services, history_id: U, body: Pin) -> History:
    async with c.uow(write=True) as tx:
        return await tx.history.pin(history_id, body.is_pinned)


@router.delete("/{history_id}", status_code=204)
async def delete(c: Services, history_id: U):
    async with c.uow(write=True) as tx:
        await tx.history.delete(history_id)


@router.delete("")
async def delete_many(c: Services, query: Annotated[DeleteQuery, Query()]) -> Deleted:
    filters = query.model_dump(exclude={"confirm_all"})
    if not filters and not query.confirm_all:
        raise invalid("confirm_all")
    async with c.uow(write=True) as tx:
        return Deleted(deleted=await tx.history.delete_many(filters))
