import hashlib
import re
from collections import Counter
from typing import Annotated, Literal

from pydantic import Field, NonNegativeInt, PositiveInt, model_validator

from app.api.schemas.documents import Format, Section, Stats
from app.core.types import DTO


class Inline(DTO):
    kind: Literal[
        "text", "math_inline", "code_inline", "reference", "link", "image", "macro", "break"
    ]
    raw: str
    display: str | None


class Cell(DTO):
    rowspan: PositiveInt
    colspan: PositiveInt
    content: list[Inline]


class Item(DTO):
    depth: NonNegativeInt
    ordinal: PositiveInt | None
    content: list[Inline]


class Block(DTO):
    id: PositiveInt
    page: PositiveInt | None
    end_page: PositiveInt | None = None
    bbox: Annotated[list[float], Field(min_length=4, max_length=4)] | None
    section_path: list[str]


class Heading(Block):
    kind: Literal["heading"]
    level: int = Field(ge=1, le=6)
    content: list[Inline]


class Paragraph(Block):
    kind: Literal["paragraph"]
    content: list[Inline]


class List(Block):
    kind: Literal["list"]
    ordered: bool
    items: list[Item] = Field(min_length=1)


class Table(Block):
    kind: Literal["table"]
    columns: PositiveInt
    header_rows: NonNegativeInt
    rows: list[list[Cell]] = Field(min_length=1)

    def grid(self):
        if self.header_rows > len(self.rows) or self.columns * len(self.rows) > 1_000_000:
            raise ValueError("invalid grid")
        occupied = [0] * self.columns
        for i, row in enumerate(self.rows):
            line = [None] * self.columns
            x = 0
            for cell in row:
                while x < self.columns and occupied[x] > i:
                    x += 1
                end = x + cell.colspan
                if (
                    end > self.columns
                    or i + cell.rowspan > len(self.rows)
                    or any(y > i for y in occupied[x:end])
                ):
                    raise ValueError("overlapping cells")
                line[x] = cell
                occupied[x:end] = [i + cell.rowspan] * cell.colspan
                x = end
            if min(occupied) <= i:
                raise ValueError("ragged grid")
            yield line

    @model_validator(mode="after")
    def validate_grid(self):
        for _ in self.grid():
            pass
        return self


class Code(Block):
    kind: Literal["code_block"]
    language: str | None
    raw: str


class Math(Block):
    kind: Literal["math_block"]
    raw: str
    label: str | None


class Caption(Block):
    kind: Literal["caption"]
    target: str | None
    content: list[Inline]


class Footnote(Block):
    kind: Literal["footnote"]
    label: str
    content: list[Inline]


class Raw(Block):
    kind: Literal["raw"]
    raw: str


Node = Annotated[
    Heading | Paragraph | List | Table | Code | Math | Caption | Footnote | Raw,
    Field(discriminator="kind"),
]


class DocumentIR(DTO):
    version: Literal[1]
    format: Format
    file_hash: str = Field(pattern="^[a-f0-9]{64}$")
    page_count: PositiveInt | None
    frontmatter: str | None
    macros: list[str]
    blocks: list[Node] = Field(min_length=1)

    @model_validator(mode="after")
    def ordered(self):
        if any(b.id != i for i, b in enumerate(self.blocks, 1)):
            raise ValueError("discontinuous IR")
        return self

    def sections(self, refs):
        indices = {}
        for i, group in enumerate(refs):
            for r in group:
                indices.setdefault(r["block_id"], i)
        roots = []
        stack = []
        for block in self.blocks:
            if isinstance(block, Heading):
                while stack and stack[-1].level >= block.level:
                    stack.pop()
                node = Section(
                    title=inline_text(block.content),
                    level=block.level,
                    first_chunk=indices[block.id],
                    children=[],
                )
                (stack[-1].children if stack else roots).append(node)
                stack.append(node)
        return roots

    def stats(self):
        from .protection import pieces

        counts = Counter(
            kind
            for b in self.blocks
            for _, _, kind, _ in pieces(b, compact=False)
            if kind and kind != "CELL"
        )
        return Stats(
            math_inline=counts.pop("MATH_INLINE", 0),
            math_block=counts.pop("MATH_BLOCK", 0),
            code=counts.pop("CODE_INLINE", 0) + counts.pop("CODE_BLOCK", 0),
            other=sum(counts.values()) + len(self.macros) + int(self.frontmatter is not None),
        )


def inline(raw, kind="text", display=None):
    return Inline(kind=kind, raw=raw, display=display)


def inline_text(content):
    return "".join(item.raw for item in content)


class Builder:
    def __init__(self):
        self.stack = []
        self.blocks = []
        self.warnings = []
        self.macros = []
        self.frontmatter = None
        self.pages = None

    def warn(self, message):
        self.warnings.append({"code": "PARSE_UNCERTAIN", "message": message})

    def section_path(self, kind, values):
        if kind == "heading":
            level = values["level"]
            while self.stack and self.stack[-1][0] >= level:
                self.stack.pop()
            self.stack.append((level, inline_text(values["content"])))
        return [s for _, s in self.stack]

    def add(self, kind, *, page=None, bbox=None, **values):
        self.blocks.append(
            dict(
                kind=kind,
                id=len(self.blocks) + 1,
                page=page,
                bbox=bbox,
                section_path=self.section_path(kind, values),
                **values,
            )
        )

    def finish(self, source, fmt):
        return DocumentIR(
            version=1,
            format=fmt,
            file_hash=hashlib.sha256(source).hexdigest(),
            page_count=self.pages,
            frontmatter=self.frontmatter,
            macros=self.macros,
            blocks=self.blocks,
        ), self.warnings


def inlines(content, slot, cell=False):
    for item in content:
        raw = item.raw
        if cell:
            raw = re.sub(r"(?<!\\)\|", r"\\|", raw.replace("\n", "<br>"))
        if item.kind in ("link", "image") and item.display and "](" in raw:
            yield raw[: raw.index("[") + 1], None, slot
            label, url = raw[raw.index("[") + 1 :].rsplit("](", 1)
            yield label, None, slot
            yield "](" + url, "URL", slot
        else:
            yield (
                raw,
                {
                    "math_inline": "MATH_INLINE",
                    "code_inline": "CODE_INLINE",
                    "macro": "MACRO",
                    "reference": "REF",
                    "link": "URL",
                    "image": "URL",
                }.get(item.kind),
                slot,
            )


def segments(b):
    """One canonical serializer; protection and Unicode offsets share this traversal."""
    if isinstance(b, Table):
        for i, row in enumerate(b.grid()):
            if i:
                yield "\n", None, f"{i}:break"
            yield "| ", "CELL", f"{i}:open"
            for j, cell in enumerate(row):
                if cell:
                    yield from inlines(cell.content, f"{i}:{j}", True)
                yield " |" if j == b.columns - 1 else " | ", "CELL", f"{i}:{j}"
            if not i:
                yield "\n", None, "separator"
                yield "|" + " --- |" * b.columns, "CELL", "separator"
    elif isinstance(b, List):
        for i, item in enumerate(b.items):
            yield (
                ("\n" if i else "")
                + "    " * item.depth
                + (f"{item.ordinal}. " if item.ordinal else "- "),
                None,
                str(i),
            )
            yield from inlines(item.content, str(i))
    elif isinstance(b, Code):
        fence = "`" * max(3, 1 + max(map(len, re.findall("`+", b.raw)), default=0))
        yield (
            f"{fence}{b.language or ''}\n{b.raw}" + ("" if b.raw.endswith("\n") else "\n") + fence,
            "CODE_BLOCK",
            "",
        )
    elif isinstance(b, Math):
        yield "$$\n" + b.raw + "\n$$", "MATH_BLOCK", ""
    elif isinstance(b, Raw):
        yield b.raw, "RAW", ""
    else:
        if isinstance(b, Heading):
            yield "#" * b.level + " ", None, ""
        elif isinstance(b, Footnote):
            yield f"[^{b.label}]: ", "REF", ""
        elif isinstance(b, Caption):
            yield "*", None, ""
        yield from inlines(b.content, "")
        if isinstance(b, Caption):
            yield "*", None, ""


def markdown(block):
    return "".join(text for text, _, _ in segments(block))
