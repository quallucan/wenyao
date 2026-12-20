"""Numbered PDF captions, shared by text extraction, OCR and export."""

import re

# Match the number, not references such as “Figure 2B plots ...”. OCR often
# retains Markdown decoration around only the label, including in headings.
_PREFIX = (
    r"^[ \t>]*(?:#{1,6}[ \t]+)?[*_]{0,3}"
    r"((?:(?:Extended Data|Supplementary)\s+)?Fig(?:ure)?\.?|Table|图|表)"
    r"[ \t]*(S?\d+[A-Za-z]?)(?![\dA-Za-z])"
)
_SUFFIX = r"[*_]{0,3}(?:[ \t]*[.:：。—–|｜│-][*_]{0,3}|(?=[ \t]*$|[ \t]+\([A-Za-z]\)))"
CAPTION = re.compile(_PREFIX + _SUFFIX, re.IGNORECASE)
# A distinct captions section also permits an unpunctuated label and title.
NUMBER = re.compile(_PREFIX + r"[*_]{0,3}(?=\s|$)", re.IGNORECASE)
PANEL = re.compile(r"^[ \t>*_]*(?:[（(][A-Za-z][)）]|[a-z]\.\s)")


def caption_match(text, *, explicit=False):
    match = CAPTION.match(text)
    if not match and (explicit or text.lstrip(" >#*_").startswith(("图", "表"))):
        match = NUMBER.match(text)
    return match


def caption_label(text, *, explicit=False):
    if not (match := caption_match(text, explicit=explicit)):
        return None
    prefix = re.sub(r"Fig(?:ure)?\.?$", "Fig.", match[1], flags=re.IGNORECASE)
    if prefix.lower() == "table":
        prefix = "Table"
    return f"{prefix} {match[2]}"
