#!/usr/bin/env bash
set -euo pipefail

# Build macOS .dmg installer for Wenyao (文鳐).
# Usage: ./packaging/macos/build_dmg.sh [VERSION] [arm64|x64]

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="${1:-0.1.0-beta1}"
HOST_ARCH="$(uname -m)"
if [[ -n "${2:-}" ]]; then
  ARCH_LABEL="$2"
elif [[ "${HOST_ARCH}" == "arm64" ]]; then
  ARCH_LABEL="arm64"
else
  ARCH_LABEL="x64"
fi

if [[ "${ARCH_LABEL}" == "arm64" ]]; then
  EXPECTED_MACHO="arm64"
elif [[ "${ARCH_LABEL}" == "x64" ]]; then
  EXPECTED_MACHO="x86_64"
else
  echo "ERROR: Unsupported macOS arch '${ARCH_LABEL}'. Use arm64 or x64." >&2
  exit 1
fi

FLUTTER_RELEASE="${FLUTTER_RELEASE:-${ROOT}/frontend/build/macos/Build/Products/Release}"
BACKEND_BUNDLE="${BACKEND_BUNDLE:-${ROOT}/backend/dist/ai-translator-backend}"
OUT_DIR="${OUT_DIR:-${ROOT}/dist/release/${VERSION}}"

if [[ -x "${ROOT}/backend/.venv/bin/python" ]]; then
  PYTHON_BIN="${ROOT}/backend/.venv/bin/python"
else
  PYTHON_BIN="python3"
fi

SOURCE_APP=""
for candidate in "${FLUTTER_RELEASE}/Wenyao.app" "${FLUTTER_RELEASE}/ai_translator.app" "${FLUTTER_RELEASE}/文鳐.app"; do
  if [[ -d "${candidate}" ]]; then
    SOURCE_APP="${candidate}"
    break
  fi
done
if [[ -z "${SOURCE_APP}" ]]; then
  SOURCE_APP="$(find "${FLUTTER_RELEASE}" -maxdepth 1 -name '*.app' -print -quit 2>/dev/null || true)"
fi
if [[ -z "${SOURCE_APP}" || ! -d "${SOURCE_APP}" ]]; then
  echo "ERROR: Missing Flutter macOS Release .app under ${FLUTTER_RELEASE}" >&2
  exit 1
fi
if [[ ! -x "${BACKEND_BUNDLE}/ai-translator-backend" ]]; then
  echo "ERROR: Missing frozen macOS backend bundle at ${BACKEND_BUNDLE}" >&2
  exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT

DMG_STAGE="${STAGE}/dmg-root"
APP_BUNDLE="${DMG_STAGE}/Wenyao.app"
mkdir -p "${DMG_STAGE}"
cp -a "${SOURCE_APP}" "${APP_BUNDLE}"

BACKEND_DEST="${APP_BUNDLE}/Contents/Resources/backend"
rm -rf "${BACKEND_DEST}"
mkdir -p "${APP_BUNDLE}/Contents/Resources"
cp -a "${BACKEND_BUNDLE}" "${BACKEND_DEST}"

INTERNAL_DIR="${BACKEND_DEST}/_internal"
chmod 0755 "${BACKEND_DEST}/ai-translator-backend"
if [[ -f "${INTERNAL_DIR}/tools/typst" ]]; then
  chmod 0755 "${INTERNAL_DIR}/tools/typst"
fi

# Verify bundled backend architecture & llama.cpp expectations.
if ! file "${BACKEND_DEST}/ai-translator-backend" | grep -q "${EXPECTED_MACHO}"; then
  echo "ERROR: ai-translator-backend does not match expected arch ${EXPECTED_MACHO}:" >&2
  file "${BACKEND_DEST}/ai-translator-backend" >&2
  exit 1
fi
if [[ -f "${INTERNAL_DIR}/tools/typst" ]] && ! file "${INTERNAL_DIR}/tools/typst" | grep -q "${EXPECTED_MACHO}"; then
  echo "ERROR: typst does not match expected arch ${EXPECTED_MACHO}:" >&2
  file "${INTERNAL_DIR}/tools/typst" >&2
  exit 1
fi

if [[ "${ARCH_LABEL}" == "arm64" ]]; then
  if [[ ! -f "${INTERNAL_DIR}/tools/llama/llama-server" ]]; then
    echo "ERROR: arm64 macOS build must include tools/llama/llama-server (Metal)" >&2
    exit 1
  fi
  chmod 0755 "${INTERNAL_DIR}/tools/llama/llama-server"
  if ! find "${INTERNAL_DIR}/tools/llama" -maxdepth 1 -name '*ggml-metal*.dylib' | grep -q .; then
    echo "ERROR: arm64 macOS build is missing Metal library (libggml-metal*.dylib)" >&2
    exit 1
  fi
else
  # Intel x64 macOS build intentionally omits bundled llama.cpp to stay lightweight.
  rm -rf "${INTERNAL_DIR}/tools/llama"
fi

# Strip quarantine metadata if any.
xattr -cr "${APP_BUNDLE}" 2>/dev/null || true

# 1) Ad-hoc sign all nested Mach-O binaries inside Contents/Resources/backend BEFORE hashing manifest.json,
#    because codesign updates Mach-O load commands and changes SHA-256 digests!
while IFS= read -r -d '' bin; do
  if file -b "${bin}" | grep -q "Mach-O"; then
    codesign --force --sign - "${bin}"
  fi
done < <(find "${BACKEND_DEST}" -type f -print0)

# 2) Rebuild _internal/manifest.json AFTER inner codesign so runtime SHA-256 verification succeeds!
"${PYTHON_BIN}" - "${ROOT}/backend/packaging" "${INTERNAL_DIR}" "${ARCH_LABEL}" <<'PY'
import sys
from pathlib import Path

pkg_dir, internal_dir, arch = sys.argv[1], Path(sys.argv[2]), sys.argv[3]
sys.path.insert(0, pkg_dir)
import resource_manifest

manifest = resource_manifest.build(internal_dir)
if "tools/typst" not in manifest:
    raise RuntimeError("Missing tools/typst in macOS manifest.json")
has_llama = any(k.startswith("tools/llama/") for k in manifest)
if arch == "arm64" and not has_llama:
    raise RuntimeError("arm64 macOS manifest must include tools/llama/")
if arch == "x64" and has_llama:
    raise RuntimeError("x64 macOS manifest must NOT include tools/llama/")
print(f"Verified macOS ({arch}) post-sign manifest: {len(manifest)} resources")
PY

# 3) Sign Frameworks & outer .app WITHOUT --deep (so _internal/tools/* binaries keep their exact manifest hashes).
if [[ -d "${APP_BUNDLE}/Contents/Frameworks" ]]; then
  while IFS= read -r -d '' fw; do
    codesign --force --sign - "${fw}"
  done < <(find "${APP_BUNDLE}/Contents/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0)
fi
codesign --force --sign - "${APP_BUNDLE}"
codesign --verify --strict "${APP_BUNDLE}"

# 4) Smoke-test the signed frozen sidecar directly inside Wenyao.app!
"${PYTHON_BIN}" - "${BACKEND_DEST}/ai-translator-backend" "${ARCH_LABEL}" <<'PY'
import json, os, subprocess, sys, tempfile, urllib.request
from pathlib import Path

exe, arch = sys.argv[1], sys.argv[2]
tok = "c" * 64
with tempfile.TemporaryDirectory() as home:
    env = {**os.environ, "HOME": home}
    p = subprocess.Popen(
        [exe, "--mode", "sidecar", "--host", "127.0.0.1", "--port", "0", "--parent-pid", str(os.getpid()), "--token-stdin"],
        env=env,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    try:
        p.stdin.write((tok + "\n").encode())
        p.stdin.flush()
        line = p.stdout.readline().decode(errors="replace").strip()
        if not line:
            raise RuntimeError("Empty sidecar stdout; stderr=" + p.stderr.read().decode(errors="replace"))
        ready = json.loads(line)
        port = ready["port"]
        hdr = {"X-Session-Token": tok, "X-Request-Id": "22222222-2222-4222-8222-222222222222"}
        with urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/api/v1/health", headers=hdr), timeout=15) as r:
            h = json.loads(r.read())
        with urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/api/v1/system/info", headers=hdr), timeout=15) as r:
            si = json.loads(r.read())
        with urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/api/v1/local-runtime/status", headers=hdr), timeout=60) as r:
            lr = json.loads(r.read())
        print(f"macOS ({arch}) sidecar smoke OK: health={h['status']} typst={h['typst_available']} platform={si['platform']} runtime={lr['runtime_available']}/{lr['runtime_variant']} devices={len(lr['devices'])} recommended={lr['recommended_device_id']}", flush=True)
        assert h["status"] == "ready" and h["db"] == "ok" and h["typst_available"] is True
        assert si["platform"] == "macos"
        if arch == "arm64":
            if not (lr["runtime_available"] is True and lr["runtime_variant"] == "metal"):
                llama_dir = Path(exe).parent / "_internal/tools/llama"
                llama_bin = llama_dir / "llama-server"
                print("DEBUG tools/llama contents:", sorted(p.name for p in llama_dir.iterdir()) if llama_dir.is_dir() else "MISSING", flush=True)
                for flag in ("--version", "--list-devices"):
                    probe = subprocess.run(
                        [str(llama_bin), flag],
                        cwd=llama_dir,
                        env={**os.environ, "DYLD_LIBRARY_PATH": str(llama_dir)},
                        stdout=subprocess.PIPE,
                        stderr=subprocess.STDOUT,
                        text=True,
                        errors="replace",
                    )
                    print(f"DEBUG llama-server {flag} rc={probe.returncode}:\n{probe.stdout}", flush=True)
                raise AssertionError(f"Expected arm64 Metal runtime, got {lr}")
        else:
            assert lr["runtime_available"] is False and lr["runtime_variant"] == "missing"
    finally:
        p.kill()
        p.wait()
PY

ln -s /Applications "${DMG_STAGE}/Applications"
mkdir -p "${OUT_DIR}"
DMG_OUT="${OUT_DIR}/Wenyao-${VERSION}-macos-${ARCH_LABEL}.dmg"
rm -f "${DMG_OUT}"
hdiutil create \
  -volname "文鳐 ${VERSION}" \
  -srcfolder "${DMG_STAGE}" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "${DMG_OUT}"

echo "Built macOS DMG (${ARCH_LABEL}): ${DMG_OUT} ($(stat -f%z "${DMG_OUT}") bytes)"
