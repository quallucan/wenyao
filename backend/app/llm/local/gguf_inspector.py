"""Bounded GGUF v2/v3 metadata inspection. Never deserialize tensors or run templates."""

import math
import re
import stat
import struct
from collections import Counter
from itertools import islice
from pathlib import Path

from app.api.schemas.local_runtime import (
    ComputeDeviceDto,
    GgufInspectResponse,
    GgufScanDirectoryItem,
    GgufScanDirectoryResponse,
)
from app.core.errors import AppError, ErrorCode, invalid
from app.core.types import MAX_SAFE
from app.platform.local_file import local_stat, open_local, validate_local_dir

_MIB = 1 << 20
_STRING, _ARRAY = 8, 9
_SCALARS = {
    kind: struct.Struct("<" + fmt) for kind, fmt in enumerate("BbHhIif?  Qqd") if fmt != " "
}
_U32, _U64 = _SCALARS[4], _SCALARS[10]
_FTYPES = {
    0: "F32",
    1: "F16",
    2: "Q4_0",
    3: "Q4_1",
    7: "Q8_0",
    8: "Q5_0",
    9: "Q5_1",
    10: "Q2_K",
    11: "Q3_K_S",
    12: "Q3_K_M",
    13: "Q3_K_L",
    14: "Q4_K_S",
    15: "Q4_K_M",
    16: "Q5_K_S",
    17: "Q5_K_M",
    18: "Q6_K",
    19: "IQ2_XXS",
    20: "IQ2_XS",
    21: "IQ3_XXS",
    22: "IQ1_S",
    23: "IQ4_NL",
    24: "IQ3_S",
    25: "IQ3_M",
    26: "IQ2_S",
    27: "IQ2_M",
    28: "IQ4_XS",
    29: "IQ1_M",
    30: "BF16",
    36: "TQ1_0",
    37: "TQ2_0",
    38: "MXFP4",
}


def _skip_strings(stream, size, key, count, last):
    start = stream.tell()
    minimum = start + count * _U64.size
    if minimum > size:
        raise ValueError
    if key.startswith("tokenizer.ggml.") and count >= 4096:
        # GGUF vocabulary/merge arrays have no aggregate byte length. The next
        # tokenizer key normally follows immediately. Look for its length-prefixed
        # marker in bounded windows, rather than issuing 150k tiny seeks.
        if last:
            return  # No more metadata of interest; never read tensor data.
        pos = minimum
        while pos < min(size, start + 16 * _MIB):
            stream.seek(pos)
            data = stream.read(512 * 1024 + 256)
            index = data.find(b"tokenizer.", 8)
            while index != -1:
                length = _U64.unpack_from(data, index - 8)[0]
                end = index + length
                if (
                    10 < length <= 128
                    and end + 4 <= len(data)
                    and re.fullmatch(rb"tokenizer\.[a-zA-Z0-9_.-]+", data[index:end])
                    and _U32.unpack_from(data, end)[0] <= 12
                ):
                    stream.seek(pos + index - 8)
                    return
                index = data.find(b"tokenizer.", index + 1)
            pos += 512 * 1024
        stream.seek(start)
    # Nonstandard key order or small array: follow the actual per-element lengths.
    pos = start
    data = b""
    base = start
    for _ in range(count):
        if pos + 8 > base + len(data):
            stream.seek(pos)
            base, data = pos, stream.read(min(65536, (count + 1) * 32))
        pos += 8 + _U64.unpack_from(data, pos - base)[0]
        if pos > size:
            raise ValueError
    stream.seek(pos)


def _metadata(stream, size):
    magic, version, _, count = struct.unpack("<4sIQQ", stream.read(24))
    if magic != b"GGUF" or version not in (2, 3) or count > 65536:
        raise ValueError

    def scalar(fmt):
        return fmt.unpack(stream.read(fmt.size))[0]

    def string(limit):
        length = scalar(_U64)
        if length > limit:
            raise ValueError
        raw = stream.read(length)
        if len(raw) != length:
            raise ValueError
        return raw.decode("utf-8")

    def skip(length):
        if length > size - stream.tell():
            raise ValueError
        stream.seek(length, 1)

    values = {}
    string_budget = 2_000_000
    for index in range(count):
        key = string(1024)
        kind = scalar(_U32)
        if kind == _ARRAY:
            item, length = scalar(_U32), scalar(_U64)
            if item == _STRING:
                # Token strings have individual byte lengths and can contain invalid UTF-8.
                string_budget -= length
                if string_budget < 0:
                    raise ValueError
                _skip_strings(stream, size, key, length, index == count - 1)
            else:
                skip(_SCALARS[item].size * length)
        elif kind == _STRING:
            if key in ("general.architecture", "general.name", "general.size_label"):
                values[key] = string(4096)
            elif key == "tokenizer.chat_template":
                values[key] = string(_MIB)
            else:
                skip(scalar(_U64))
        else:
            values[key] = scalar(_SCALARS[kind])
    return version, values


def _estimate(values, architecture, size, device):
    def number(key, default=None):
        value = values.get(f"{architecture}.{key}")
        return value if type(value) is int and 0 < value <= 1 << 30 else default

    blocks = number("block_count")
    trained = number("context_length")
    ctx = max(1024, min(8192, trained or 8192))
    heads = number("attention.head_count", 32)
    kv_heads = number("attention.head_count_kv", heads)
    head_dim = max(1, number("embedding_length", 4096) // heads)
    # Two bytes per element for default fp16 K and V, accounting for grouped-query
    # attention and architectures with unequal key and value dimensions.
    dims = number("attention.key_length", head_dim) + number("attention.value_length", head_dim)
    cache = 2 * ctx * (blocks or 32) * kv_heads * dims
    # The GGUF already contains quantized weights. Reserve workspace for compute buffers.
    required = math.ceil((size + cache) / _MIB) + 256
    free = device.free_vram_mb if device else 0
    layers = -1 if free >= required else 0
    if not layers and blocks and free > 256:
        layers = min(999, (free - 256) * blocks // (required - 256))
    return {
        "block_count": blocks,
        "training_context_length": trained,
        "estimated_vram_mb": required,
        "recommended_ctx_size": ctx,
        "recommended_device_mode": "gpu" if layers else "cpu",
        "recommended_gpu_layers": layers,
    }


def inspect_gguf(model_path: str, device: ComputeDeviceDto | None = None) -> GgufInspectResponse:
    path = Path(model_path)
    if path.suffix.lower() != ".gguf":
        raise invalid("model_path")
    with open_local(model_path, MAX_SAFE) as (stream, size):
        try:
            version, values = _metadata(stream, size)
            arch = values.get("general.architecture") or "unknown"
            name = values.get("general.name") or path.stem
            template = values.get("tokenizer.chat_template") or ""
            quant = _FTYPES.get(values.get("general.file_type"))
            if not quant:
                match = re.search(
                    r"(?:^|[.-])((?:[IT]?Q\d[\w]*|B?F(?:16|32)))(?:$|[.-])",
                    path.stem,
                    re.IGNORECASE,
                )
                quant = match[1].upper() if match else "unknown"
            return GgufInspectResponse(
                file_name=path.name,
                file_path=str(path),
                file_size_bytes=size,
                gguf_version=version,
                architecture=arch,
                model_name=name,
                size_label=values.get("general.size_label") or None,
                quantization=quant,
                has_chat_template=bool(template),
                supports_thinking=bool(
                    re.search(
                        r"enable_thinking|</?think>|reasoning_content", template, re.IGNORECASE
                    )
                ),
                **_estimate(values, arch, size, device),
            )
        except (KeyError, ValueError, OverflowError, TypeError, struct.error):
            raise invalid("model_path") from None


def _gguf_files(directory: Path, depth: int):
    entries = []
    for path in directory.iterdir():
        if path.name.startswith("."):
            continue
        try:
            _, info = local_stat(str(path))  # Reject links, reparse points and network mounts.
        except AppError:
            continue
        if depth > 0 and stat.S_ISDIR(info.st_mode):
            entries.append((path.name + "/", path))
        elif stat.S_ISREG(info.st_mode) and path.suffix.lower() == ".gguf":
            entries.append((path.name, path))
    for key, path in sorted(entries):
        if key.endswith("/"):
            try:
                yield from _gguf_files(validate_local_dir(str(path)), depth - 1)
            except (AppError, OSError):
                continue  # Inaccessible or removed during the scan.
        else:
            yield path


def _unique_id(candidate: str, used: set[str]) -> str:
    base = re.sub(r"[\x00-\x1f\x7f-\x9f]", "_", candidate).strip() or "model"
    name = base[:128].rstrip()
    index = 1
    while name.casefold() in used:
        index += 1
        suffix = f"~{index}"
        name = base[: 128 - len(suffix)].rstrip() + suffix
    used.add(name.casefold())
    return name


def scan_gguf_directory(
    directory_path: str,
    device: ComputeDeviceDto | None = None,
    *,
    max_depth: int = 3,
    max_files: int = 256,
) -> GgufScanDirectoryResponse:
    root = validate_local_dir(directory_path)
    try:
        files = list(islice(_gguf_files(root, max_depth), max_files))
    except OSError:
        raise AppError(ErrorCode.E_AUTH_FORBIDDEN) from None
    valid = []
    skipped = []
    for path in files:
        shard = re.search(r"-(\d{5})-of-(\d{5})\.gguf$", path.name, re.IGNORECASE)
        if "mmproj" in path.name.lower() or (shard and int(shard[1]) != 1):
            continue
        relative = path.relative_to(root).as_posix()
        try:
            inspected = inspect_gguf(str(path), device)
        except AppError:
            skipped.append(relative)
            continue
        if inspected.architecture.casefold() not in {"clip", "mmproj"}:
            valid.append((path.stem, relative, inspected))

    counts = Counter(stem.casefold() for stem, _, _ in valid)
    used = set()
    items = []
    for stem, relative, inspected in valid:
        candidate = relative.rsplit(".", 1)[0] if counts[stem.casefold()] > 1 else stem
        items.append(
            GgufScanDirectoryItem(
                **inspected.model_dump(),
                relative_path=relative,
                model_id=_unique_id(candidate, used),
            )
        )
    items.sort(key=lambda item: (item.model_id.casefold(), item.relative_path))
    return GgufScanDirectoryResponse(
        directory_path=str(root), items=items, skipped_files=sorted(skipped)
    )


def resolve_model_file(
    model_path: str, model_id: str, device: ComputeDeviceDto | None = None
) -> tuple[Path, GgufInspectResponse]:
    path = Path(model_path)
    if path.suffix.lower() == ".gguf":
        return path, inspect_gguf(model_path, device)
    for item in scan_gguf_directory(model_path, device).items:
        if item.model_id.casefold() == model_id.casefold():  # IDs are unique even after folding.
            return Path(item.file_path), item
    raise invalid("model_id")
