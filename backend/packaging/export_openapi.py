"""Build the cross-client contract from the ASGI application, without starting it."""

import json
import re
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

import yaml

from app.main import create_app
from app.platform.paths import PlatformPaths

ROOT = Path(__file__).resolve().parents[2]


class Dumper(yaml.SafeDumper):
    def ignore_aliases(self, data):
        return True


def build():
    with TemporaryDirectory(dir=ROOT / "backend") as folder:
        schema = create_app(paths=PlatformPaths(Path(folder))).openapi()
    schema = json.loads(json.dumps(schema))
    doc = (ROOT / "docs/design/02-backend-design.md").read_text(encoding="utf-8")
    examples = {
        v["n"]: v for v in map(json.loads, doc.split("```jsonl\n")[1].split("```")[0].splitlines())
    }
    ids = set()
    for index, method, path in re.findall(
        r"^\|(\d\d) (GET|POST|PATCH|PUT|DELETE) (/api/v1/[^|]+)\|", doc, re.MULTILINE
    ):
        operation = schema["paths"][path][method.lower()]
        oid = method.lower() + path.removeprefix("/api/v1").replace("/", "_").replace(
            "{", ""
        ).replace("}", "")
        assert operation["operationId"] == oid
        ids.add(oid)
        sample = examples[int(index)]
        for p in operation.get("parameters", []):
            key = "headers" if p["in"] == "header" else p["in"]
            if p["name"] in sample.get(key, {}):
                p["example"] = sample[key][p["name"]]
        if "body" in sample:
            operation["requestBody"]["content"]["application/json"]["example"] = sample["body"]
        if "response" in sample:
            success = next(r for code, r in operation["responses"].items() if code.startswith("2"))
            success["content"]["application/json"]["example"] = sample["response"]
    assert len(ids) == 37  # Frozen DESIGN-02 examples.
    viewer = schema["paths"]["/api/v1/documents/{doc_id}/pages/{page_number}"]["get"]
    ids.add(viewer["operationId"])
    for action in ("status", "inspect-gguf", "scan-directory", "load", "unload"):
        method = "get" if action == "status" else "post"
        ids.add(schema["paths"][f"/api/v1/local-runtime/{action}"][method]["operationId"])
    assert len(ids) == sum(map(len, schema["paths"].values())) == 43
    return schema


def main():
    schema = build()
    path = ROOT / "shared/openapi.yaml"
    content = yaml.dump(schema, Dumper=Dumper, allow_unicode=True, sort_keys=False, width=120)
    if yaml.safe_load(content) != schema:
        sys.exit("OpenAPI YAML round-trip error")
    path.write_text(content, encoding="utf-8", newline="\n")
    print(f"Wrote {path}: OpenAPI {schema['openapi']}, 43 operations")


if __name__ == "__main__":
    main()
