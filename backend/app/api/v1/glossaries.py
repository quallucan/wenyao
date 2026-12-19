import csv
import io

from fastapi import APIRouter, Request
from pydantic import ValidationError
from starlette.datastructures import UploadFile

from app.api.schemas.preferences import Glossary, GlossaryWrite, Term
from app.core.deps import Services
from app.core.errors import invalid
from app.core.types import U

router = APIRouter(prefix="/glossaries")
BODY = {
    "requestBody": {
        "required": True,
        "content": {
            "application/json": {"schema": {"$ref": "#/components/schemas/GlossaryWrite"}},
            "multipart/form-data": {
                "schema": {
                    "type": "object",
                    "additionalProperties": False,
                    "required": ["name", "file"],
                    "properties": {
                        "name": {"type": "string", "minLength": 1, "maxLength": 128},
                        "file": {"type": "string", "format": "binary"},
                    },
                }
            },
        },
    }
}


def parse_csv(raw):
    try:
        text = raw.decode("utf-8-sig")
    except UnicodeDecodeError as exc:
        raise invalid("file", line=raw[: exc.start].count(b"\n") + 1) from None
    reader = csv.reader(io.StringIO(text, newline=""), strict=True)
    seen = set()
    terms = []
    line = 1
    try:
        if next(reader, None) != ["source", "target", "note"]:
            raise invalid("file", line=1)
        while True:
            line = reader.line_num + 1
            record = next(reader, None)
            if record is None:
                return terms
            if len(record) != 3 or len(terms) >= 10000:
                raise invalid("file", line=line)
            term = Term(source=record[0], target=record[1], note=record[2])
            if term.source in seen:
                raise invalid("file", line=line)
            seen.add(term.source)
            terms.append(term)
    except (ValidationError, csv.Error):
        raise invalid("file", line=line) from None


async def body(request):
    try:
        if request.headers.get("content-type", "").lower().startswith("multipart/form-data"):
            async with request.form(max_fields=1, max_files=1) as form:
                if not isinstance(form.get("file"), UploadFile) or not isinstance(
                    form.get("name"), str
                ):
                    raise invalid("file")
                return GlossaryWrite(name=form["name"], terms=parse_csv(await form["file"].read()))
        return GlossaryWrite.model_validate_json(await request.body())
    except ValidationError as exc:
        loc = exc.errors(include_input=False)[0]["loc"]
        if len(loc) > 1 and loc[0] == "terms" and type(loc[1]) is int:
            raise invalid("terms", line=loc[1] + 1) from None
        raise invalid() from None
    except ValueError:
        # Malformed multipart boundaries/encodings must not escape as a 500.
        raise invalid("file") from None


@router.get("")
async def all_glossaries(c: Services, glossary_id: U = None) -> list[Glossary]:
    async with c.uow() as tx:
        return await tx.glossaries.all(glossary_id)


@router.post("", status_code=201, openapi_extra=BODY)
async def create(c: Services, request: Request) -> Glossary:
    data = await body(request)
    async with c.uow(write=True) as tx:
        return await tx.glossaries.write(None, data, c.preferences.now())


@router.put("", openapi_extra=BODY)
async def replace(c: Services, request: Request, glossary_id: U) -> Glossary:
    data = await body(request)
    async with c.uow(write=True) as tx:
        return await tx.glossaries.write(glossary_id, data, c.preferences.now())


@router.delete("", status_code=204)
async def delete(c: Services, glossary_id: U):
    async with c.uow(write=True) as tx:
        await tx.glossaries.delete(glossary_id)
