"""Final manuscript ordering only; retain the source chunk of every moved line."""

import re
from dataclasses import dataclass

ENTRY = re.compile(r"^(\d{1,9})\.[ \t]+\S")
CITATION = re.compile(
    r"(?<!\d)(?:19|20)\d{2}(?!\d)|https?://|\b(?:doi|arxiv|preprint|zenodo)\b|预印本|"
    r"(?:et al\.|等[.。]|\*[^*\n]+\*).{0,300}?\d+\D{1,12}\d+",
    re.IGNORECASE,
)
HEADING = re.compile(r"references|bibliography|参考文献|引用文献", re.IGNORECASE)
BOUNDARY = re.compile(
    r"^(?:#|>|\*\*|__|---|```|~~~|\$\$|[-+*] |Publisher['’]s note|Open Access|"
    r"Acknowledgements|Author contributions|Competing interests|致谢|作者贡献|利益冲突)"
)


@dataclass
class Run:
    start: int
    stop: int
    first: int
    last: int
    headed: bool


def citation_runs(lines):
    """Verify whole consecutive runs, not just the first item of a list."""
    i = 0
    fence = None
    while i < len(lines):
        line = lines[i]
        if fence:
            if line.strip().startswith(fence):
                fence = None
            i += 1
            continue
        if match := re.match(r"^ {0,3}(`{3,}|~{3,}|\$\$\s*$)", line):
            fence = match[1].strip()
        if line.strip() in ("## 图表说明", "## 翻译说明"):
            break
        if not (entry := ENTRY.match(line)):
            i += 1
            continue
        prev = i - 1
        while prev >= 0 and not lines[prev].strip():
            prev -= 1
        headed = prev >= 0 and bool(HEADING.fullmatch(lines[prev].strip(" #*_：:\t")))
        start = i
        first = int(entry[1])
        expected = first
        valid = True
        while entry:
            begin = i
            i += 1
            while (
                i < len(lines)
                and lines[i].strip()
                and not ENTRY.match(lines[i])
                and not BOUNDARY.match(lines[i])
            ):
                i += 1
            text = " ".join(lines[begin:i])
            if int(entry[1]) != expected or not CITATION.search(text):
                valid = False
            expected += 1
            stop = i
            # One blank line frequently separates chunks or PDF pages.
            if i < len(lines) and not lines[i].strip():
                i += 1
            entry = ENTRY.match(lines[i]) if i < len(lines) else None
        if valid:
            yield Run(start, stop, first, expected - 1, headed)


def consolidate(parts):
    if not parts:
        return
    text = "".join(part for _, part in parts)
    if not re.search(r"^1\.[ \t]+", text, re.MULTILINE):
        yield from parts
        return
    lines = text.split("\n")
    runs = citation_runs(lines)
    main = next((r for r in runs if r.first == 1 and r.last >= 3), None)
    if not main:
        yield from parts
        return
    last = main.last
    moved = []
    removed = set()
    for run in runs:
        if run.first != last + 1:
            continue
        if run.headed:
            break
        last = run.last
        moved.extend(range(run.start, run.stop))
        removed.update(range(run.start, run.stop))
        if (
            not lines[run.start - 1].strip()
            and run.stop < len(lines)
            and not lines[run.stop].strip()
        ):
            removed.add(run.stop)
    if main.headed and not moved:
        yield from parts
        return

    # A chunk's leading separator belongs to the new chunk. Keep this mapping
    # through reordering so Typst diagnostics point to the original translation.
    owners = [parts[0][0]]
    for number, part in parts:
        if part and not part.startswith("\n"):
            owners[-1] = number
        owners.extend([number] * part.count("\n"))
    order = [*range(main.stop), *moved]
    order.extend(i for i in range(main.stop, len(lines)) if i not in removed)
    for pos, i in enumerate(order):
        if i == main.start and not main.headed:
            prose = re.sub(r"\A【[^】\n]+】\n\n", "", text)
            title = "参考文献" if re.search(r"[\u3400-\u9fff]", prose) else "References"
            gap = "\n" if i and lines[i - 1].strip() else ""
            yield owners[i], f"{gap}## {title}\n\n"
        yield owners[i], lines[i] + ("\n" if pos + 1 < len(order) else "")
