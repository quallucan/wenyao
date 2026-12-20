"""Run against the final onedir resource root before signing, not at runtime."""

import argparse
import hashlib
import json
from pathlib import Path


def hashes(root: Path) -> dict[str, str]:
    files = {}
    for directory in ("assets", "tools"):
        base = root / directory
        for path in sorted(base.rglob("*")):
            if not path.is_file():
                continue
            if not path.resolve().is_relative_to(root.resolve()):
                raise ValueError("resource outside installation")
            name = path.relative_to(base if directory == "assets" else root).as_posix()
            with path.open("rb") as stream:
                files[name] = hashlib.file_digest(stream, "sha256").hexdigest()
    if "languages.json" not in files:
        raise ValueError("missing language catalog")
    return files


def build(root: Path):
    files = hashes(root)
    (root / "manifest.json").write_text(json.dumps(files, indent=2) + "\n", encoding="utf-8")
    return files


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    build(parser.parse_args().root)
