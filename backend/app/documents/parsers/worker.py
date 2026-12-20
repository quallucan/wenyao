import json
import os
import sys
from contextlib import redirect_stdout

from app.core.errors import AppError

from . import Parser


def run(fmt):
    if os.name != "nt":
        import resource

        resource.setrlimit(resource.RLIMIT_AS, (1536 << 20,) * 2)
    try:
        with redirect_stdout(sys.stderr):
            ir, warnings = Parser(fmt).parse(sys.stdin.buffer.read())
        output = {"ir": ir.model_dump(), "warnings": warnings}
    except AppError as exc:
        output = {"error": exc.code.value}
    sys.stdout.buffer.write(json.dumps(output, ensure_ascii=False).encode())


if __name__ == "__main__":
    run(sys.argv[1])
