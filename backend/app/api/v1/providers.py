from fastapi import APIRouter

from app.api.schemas.preferences import Provider, ProviderWrite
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
