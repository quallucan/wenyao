from fastapi import APIRouter

from app.api.schemas.common import Error
from app.api.schemas.preferences import Diagnostic, Models, Provider, ProviderWrite, Test
from app.core.deps import Services
from app.core.types import U

router = APIRouter(prefix="/providers")


@router.get("")
async def providers(c: Services) -> list[Provider]:
    return await c.preferences.providers()


@router.post("", status_code=201)
async def create(c: Services, body: ProviderWrite) -> Provider:
    return await c.preferences.write_provider(body)


@router.put("/{provider_id}")
async def replace(c: Services, provider_id: U, body: ProviderWrite) -> Provider:
    return await c.preferences.write_provider(body, provider_id)


@router.delete("/{provider_id}", status_code=204)
async def delete(c: Services, provider_id: U):
    await c.preferences.delete_provider(provider_id)


@router.post("/{provider_id}/test", responses={s: {"model": Error} for s in (409, 429, 502, 504)})
async def diagnostic(c: Services, provider_id: U, body: Test) -> Diagnostic:
    return await c.gateway.test(provider_id, body.model_id)


@router.get("/{provider_id}/models", responses={s: {"model": Error} for s in (429, 502, 504)})
async def models(c: Services, provider_id: U) -> Models:
    return await c.gateway.models(provider_id)
