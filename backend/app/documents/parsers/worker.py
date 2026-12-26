import json
import sys
from contextlib import redirect_stdout

from app.core.errors import AppError

from . import Parser


def run(fmt):
    # Darwin's dyld_shared_cache reserves several GiB of virtual address space.
    # private_process still isolates the worker and kills its process group on timeout.
    if sys.platform.startswith("linux"):
        import resource

        resource.setrlimit(resource.RLIMIT_AS, (1536 << 20,) * 2)
    if fmt.startswith("pdf-page:"):
        from app.documents.pages import render_page

        _, number, dpi = fmt.split(":")
        with redirect_stdout(sys.stderr):
            png = render_page(sys.stdin.buffer.read(), int(number), int(dpi))
        sys.stdout.buffer.write(png)
        return
    if fmt in ("pdf-count", "pdf-images", "pdf-split"):
        from .vlm_ocr import render_pdf

        output = sys.stdout.buffer
        with redirect_stdout(sys.stderr):
            render_pdf(
                sys.stdin.buffer.read(),
                output,
                images=fmt == "pdf-images",
                split=fmt == "pdf-split",
            )
        return
    try:
        with redirect_stdout(sys.stderr):
            if fmt == "pdf-markdown":
                from .vlm_ocr import parse_pages

                ir, warnings = parse_pages(sys.stdin.buffer.read())
            else:
                ir, warnings = Parser(fmt).parse(sys.stdin.buffer.read())
        output = {"ir": ir.model_dump(), "warnings": warnings}
    except AppError as exc:
        output = {"error": exc.code.value}
    sys.stdout.buffer.write(json.dumps(output, ensure_ascii=False).encode())


if __name__ == "__main__":
    run(sys.argv[1])
