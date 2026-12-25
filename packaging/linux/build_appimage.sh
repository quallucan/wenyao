#!/usr/bin/env bash
set -euo pipefail

# Build lightweight Linux x86_64 AppImage for Wenyao (文鳐) WITHOUT bundled llama.cpp runtime.
# Usage: ./packaging/linux/build_appimage.sh [VERSION]

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="${1:-0.1.0-alpha3}"
ARCH="x86_64"

FLUTTER_BUNDLE="${FLUTTER_BUNDLE:-${ROOT}/frontend/build/linux/x64/release/bundle}"
BACKEND_BUNDLE="${BACKEND_BUNDLE:-${ROOT}/backend/dist/ai-translator-backend}"
OUT_DIR="${OUT_DIR:-${ROOT}/dist/release/${VERSION}}"

if [[ -x "${ROOT}/backend/.venv/bin/python" ]]; then
  PYTHON_BIN="${ROOT}/backend/.venv/bin/python"
else
  PYTHON_BIN="python3"
fi

if [[ ! -x "${FLUTTER_BUNDLE}/ai_translator" ]]; then
  echo "ERROR: Missing Flutter Linux release bundle at ${FLUTTER_BUNDLE}" >&2
  exit 1
fi
if [[ ! -x "${BACKEND_BUNDLE}/ai-translator-backend" ]]; then
  echo "ERROR: Missing frozen Linux backend bundle at ${BACKEND_BUNDLE}" >&2
  exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT

APPDIR="${STAGE}/Wenyao.AppDir"
mkdir -p \
  "${APPDIR}/usr/bin" \
  "${APPDIR}/usr/lib/wenyao" \
  "${APPDIR}/usr/share/applications" \
  "${APPDIR}/usr/share/metainfo"

cp -a "${FLUTTER_BUNDLE}/." "${APPDIR}/usr/lib/wenyao/"
cp -a "${BACKEND_BUNDLE}" "${APPDIR}/usr/lib/wenyao/backend"

# Keep portable AppImage lightweight: strip bundled llama.cpp runtime and refresh manifest.json.
rm -rf "${APPDIR}/usr/lib/wenyao/backend/_internal/tools/llama"
"${PYTHON_BIN}" - "${ROOT}/backend/packaging" "${APPDIR}/usr/lib/wenyao/backend/_internal" <<'PY'
import sys
from pathlib import Path

pkg_dir, internal_dir = sys.argv[1], Path(sys.argv[2])
sys.path.insert(0, pkg_dir)
import resource_manifest

manifest = resource_manifest.build(internal_dir)
if any(k.startswith("tools/llama/") for k in manifest):
    raise RuntimeError("Portable AppImage must not contain llama.cpp runtime files")
PY

chmod 0755 "${APPDIR}/usr/lib/wenyao/ai_translator" "${APPDIR}/usr/lib/wenyao/backend/ai-translator-backend"
if [[ -f "${APPDIR}/usr/lib/wenyao/backend/_internal/tools/typst" ]]; then
  chmod 0755 "${APPDIR}/usr/lib/wenyao/backend/_internal/tools/typst"
fi

cat > "${APPDIR}/usr/bin/wenyao" <<'EOF'
#!/usr/bin/env bash
HERE="$(dirname "$(readlink -f "${0}")")"
exec "${HERE}/../lib/wenyao/ai_translator" "$@"
EOF
chmod 0755 "${APPDIR}/usr/bin/wenyao"

cp "${ROOT}/packaging/linux/AppRun" "${APPDIR}/AppRun"
chmod 0755 "${APPDIR}/AppRun"

cp "${ROOT}/packaging/linux/wenyao.desktop" "${APPDIR}/wenyao.desktop"
cp "${ROOT}/packaging/linux/wenyao.desktop" "${APPDIR}/usr/share/applications/wenyao.desktop"
cp "${ROOT}/packaging/linux/io.wenyao.translator.metainfo.xml" \
   "${APPDIR}/usr/share/metainfo/io.wenyao.translator.metainfo.xml"

cp "${ROOT}/packaging/icons/hicolor/256x256/apps/wenyao.png" "${APPDIR}/wenyao.png"
ln -sf "wenyao.png" "${APPDIR}/.DirIcon"
for sz in 16 32 48 64 128 256 512; do
  mkdir -p "${APPDIR}/usr/share/icons/hicolor/${sz}x${sz}/apps"
  cp "${ROOT}/packaging/icons/hicolor/${sz}x${sz}/apps/wenyao.png" \
     "${APPDIR}/usr/share/icons/hicolor/${sz}x${sz}/apps/wenyao.png"
done

APPIMAGETOOL="${APPIMAGETOOL:-$(command -v appimagetool || true)}"
if [[ -z "${APPIMAGETOOL}" ]]; then
  APPIMAGETOOL="${STAGE}/appimagetool-x86_64.AppImage"
  echo "Downloading appimagetool (x86_64)..."
  curl -fsSL --proto "=https" --retry 3 \
    -o "${APPIMAGETOOL}" \
    "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage"
  chmod 0755 "${APPIMAGETOOL}"
fi

mkdir -p "${OUT_DIR}"
OUT_APPIMAGE="${OUT_DIR}/Wenyao-${VERSION}-${ARCH}.AppImage"
ARCH="${ARCH}" APPIMAGE_EXTRACT_AND_RUN=1 "${APPIMAGETOOL}" --no-appstream "${APPDIR}" "${OUT_APPIMAGE}"
chmod 0755 "${OUT_APPIMAGE}"
echo "Built Lightweight Linux AppImage: ${OUT_APPIMAGE} ($(stat -c%s "${OUT_APPIMAGE}") bytes)"
