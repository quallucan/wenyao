import codecs
import re

from charset_normalizer import from_bytes

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.ir import Builder, inline


def decode(data):
    encoding = "utf-8-sig"
    if data.startswith((codecs.BOM_UTF32_LE, codecs.BOM_UTF32_BE)):
        encoding = "utf-32"
    elif data.startswith((codecs.BOM_UTF16_BE, codecs.BOM_UTF16_LE)):
        encoding = "utf-16"
    try:
        text = data.decode(encoding)
    except UnicodeDecodeError:
        if encoding != "utf-8-sig" or data.startswith(codecs.BOM_UTF8):
            raise
        matches = from_bytes(data, cp_isolation=["gb18030", "cp932", "shift_jis"])
        best = matches.best()
        if not best or best.chaos > 0.15:
            raise AppError(E.E_DOC_PARSE_FAILED)
        text = data.decode(best.encoding)
        if not re.search("[一-鿿ぁ-ヿ]", text):
            raise AppError(E.E_DOC_PARSE_FAILED)
    if re.search("[\x00-\x08\x0b\x0e-\x1f\x7f-\x9f\ufffd]", text):
        raise AppError(E.E_DOC_PARSE_FAILED)
    return text.replace("\r\n", "\n").replace("\r", "\n")


def parse(source, limits):
    b = Builder()
    for part in re.split(r"\n[ \t]*\n+", decode(source).strip()):
        if not part.strip():
            continue
        lines = part.splitlines()
        items = [re.fullmatch(r"(\s*)(?:[-*•]|([1-9]\d{0,6})[.)])\s+(.+)", s) for s in lines]
        if all(items) and (len(lines) > 1 or not items[0][2]):
            b.add(
                "list",
                ordered=bool(items[0][2]),
                items=[
                    {
                        "depth": len(m[1]) // 2,
                        "ordinal": int(m[2]) if m[2] else None,
                        "content": [inline(m[3])],
                    }
                    for m in items
                ],
            )
        elif (
            len(part) < 100
            and len(lines) == 1
            and (m := re.match(r"^(#{1,6}\s+|\d+(?:\.\d+)*\.?\s+|第\S+[章节])", part))
        ):
            b.add(
                "heading",
                level=min(
                    6,
                    len(m[1].strip()) if m[1].startswith("#") else 1 + m[1].rstrip(" .").count("."),
                ),
                content=[inline(part.lstrip("# "))],
            )
        else:
            b.add("paragraph", content=[inline(part)])
    return b.finish(source, "txt")
