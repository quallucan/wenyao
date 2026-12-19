import re

from app.api.schemas.common import Warning
from app.core.errors import WarningCode


def word_valid(text, balanced):
    lines = text.split("\n")
    if balanced:
        lines = [line.strip() for line in lines if line.strip()]
    if not lines:
        return False
    a1 = bool(re.fullmatch(r"【[^】]+】\S.*", lines[0]))
    a2 = bool(re.fullmatch(r".+ -> 【[^】]+】", lines[0]))
    if not (a1 or a2):
        return False
    i = 2 if a1 else 1
    if len(lines) <= i or (a1 and not lines[1].strip()):
        return False
    if not balanced:
        if lines[i] != "":
            return False
        i += 1
    if len(lines) <= i + 1 or lines[i] != ("**释义**：" if a1 else "**可能的翻译**："):
        return False
    i += 1
    index = 1
    space = r"\s*" if balanced else " "
    while i < len(lines):
        prefix = rf"{index}\." + space
        if a1:
            if not re.fullmatch(prefix + r"（[^）]+）" + space + r"\S.*", lines[i]):
                return False
            i += 1
        else:
            if not re.fullmatch(prefix + r"\S.*（[^）]+）", lines[i]) or i + 3 >= len(lines):
                return False
            indent = "" if balanced else "  "
            for n, pattern in enumerate((r"发音：\S.*", r"使用场景：（.+）", r"例句：（.+）"), 1):
                if not re.fullmatch(indent + "-" + space + pattern, lines[i + n]):
                    return False
            i += 4
        index += 1
    return True


def validate(text, task, strictness="strict"):
    warnings = []
    balanced = strictness == "balanced"
    body = text.replace("\r\n", "\n")
    note = re.search(r"\n+注：[\s\S]+$", body)
    if note:
        warnings.append(
            Warning(code=WarningCode.LANGUAGE_UNCERTAIN, message="模型在译文末尾提供了不确定性说明")
        )
        body = body[: note.start()]
    if balanced:
        body = body.strip()
    if task == "word":
        valid = word_valid(body, balanced)
    elif task == "text":
        valid = bool(re.match(r"^【[^】\n]+】" + (r"\s+" if balanced else " ") + r"\S", body))
    else:
        valid = bool(body.strip()) and not re.match(r"^【[^】\n]+】", body)
    if not valid:
        warnings.append(
            Warning(
                code=WarningCode.FORMAT_DEVIATION, message="输出格式与模板不一致，已保留完整内容"
            )
        )
    return warnings
