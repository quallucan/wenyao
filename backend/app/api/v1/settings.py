from fastapi import APIRouter

from app.api.schemas.preferences import Bundle, Settings, SettingsPatch
from app.core.deps import Services

router = APIRouter(prefix="/settings")


@router.get("")
async def settings(c: Services) -> Settings:
    return await c.preferences.settings()


@router.patch("")
async def patch(c: Services, body: SettingsPatch) -> Settings:
    return await c.preferences.patch(body)


@router.post("/export")
async def export(c: Services) -> Bundle:
    return await c.preferences.export()


@router.post("/import")
async def import_bundle(c: Services, body: Bundle) -> Settings:
    return await c.preferences.import_bundle(body)
