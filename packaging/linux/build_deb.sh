#!/usr/bin/env bash
set -euo pipefail

# Build Debian/Ubuntu (.deb) installer packages for Wenyao (文鳐).
# Usage: ./packaging/linux/build_deb.sh [VERSION] [standard|cuda|all]

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="${1:-0.1.0-beta1}"
EDITION="${2:-standard}"
# Debian sorts ~alpha1 before final 0.1.0 cleanly.
DEB_VERSION="${VERSION//-/\~}"
ARCH="amd64"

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

build_one() {
  local ed="$1"
  local pkg_name conflicts_line replaces_line provides_line desc_suffix xz_level deb_out
  if [[ "${ed}" == "standard" ]]; then
    pkg_name="wenyao"
    provides_line=""
    conflicts_line="Conflicts: wenyao-cuda"
    replaces_line="Replaces: wenyao-cuda"
    desc_suffix="(Standard: CPU + Vulkan GPU)"
    xz_level="6"
  elif [[ "${ed}" == "cuda" ]]; then
    pkg_name="wenyao-cuda"
    provides_line="Provides: wenyao"
    conflicts_line="Conflicts: wenyao"
    replaces_line="Replaces: wenyao"
    desc_suffix="(CUDA: CPU + NVIDIA CUDA 12 GPU)"
    xz_level="3"
  else
    echo "ERROR: Unsupported edition '${ed}'. Use standard, cuda, or all." >&2
    exit 1
  fi

  local stage
  stage="$(mktemp -d)"
  trap 'rm -rf "${stage}"' RETURN

  local pkg_root="${stage}/${pkg_name}_${VERSION}_${ARCH}"
  mkdir -p \
    "${pkg_root}/DEBIAN" \
    "${pkg_root}/opt/wenyao" \
    "${pkg_root}/usr/bin" \
    "${pkg_root}/usr/share/applications" \
    "${pkg_root}/usr/share/metainfo"

  cp -a "${FLUTTER_BUNDLE}/." "${pkg_root}/opt/wenyao/"
  cp -a "${BACKEND_BUNDLE}" "${pkg_root}/opt/wenyao/backend"

  # Provision exact llama.cpp runtime variant (standard Vulkan or CUDA 12.8) and rebuild manifest.json.
  "${PYTHON_BIN}" - "${ROOT}/backend/packaging" "${pkg_root}/opt/wenyao/backend/_internal" "${ed}" <<'PY'
import sys
from pathlib import Path

pkg_dir, internal_dir, edition = sys.argv[1], Path(sys.argv[2]), sys.argv[3]
sys.path.insert(0, pkg_dir)
import fetch_export_tools
import resource_manifest

tools = internal_dir / "tools"
tools.mkdir(parents=True, exist_ok=True)
fetch_export_tools._provision_llama(tools, "linux", edition)
manifest = resource_manifest.build(internal_dir)
if "tools/llama/llama-server" not in manifest:
    raise RuntimeError(f"Missing tools/llama/llama-server in manifest for {edition}")
has_cuda = any("ggml-cuda" in k.lower() for k in manifest)
if has_cuda != (edition == "cuda"):
    raise RuntimeError(f"Unexpected llama runtime libraries for {edition}")
PY

  chmod 0755 "${pkg_root}/opt/wenyao/ai_translator" "${pkg_root}/opt/wenyao/backend/ai-translator-backend"
  if [[ -f "${pkg_root}/opt/wenyao/backend/_internal/tools/typst" ]]; then
    chmod 0755 "${pkg_root}/opt/wenyao/backend/_internal/tools/typst"
  fi
  if [[ -f "${pkg_root}/opt/wenyao/backend/_internal/tools/llama/llama-server" ]]; then
    chmod 0755 "${pkg_root}/opt/wenyao/backend/_internal/tools/llama/llama-server"
  fi

  cat > "${pkg_root}/usr/bin/wenyao" <<'EOF'
#!/usr/bin/env bash
exec /opt/wenyao/ai_translator "$@"
EOF
  chmod 0755 "${pkg_root}/usr/bin/wenyao"

  cp "${ROOT}/packaging/linux/wenyao.desktop" "${pkg_root}/usr/share/applications/wenyao.desktop"
  cp "${ROOT}/packaging/linux/io.wenyao.translator.metainfo.xml" \
     "${pkg_root}/usr/share/metainfo/io.wenyao.translator.metainfo.xml"

  for sz in 16 32 48 64 128 256 512; do
    mkdir -p "${pkg_root}/usr/share/icons/hicolor/${sz}x${sz}/apps"
    cp "${ROOT}/packaging/icons/hicolor/${sz}x${sz}/apps/wenyao.png" \
       "${pkg_root}/usr/share/icons/hicolor/${sz}x${sz}/apps/wenyao.png"
  done

  local installed_size
  installed_size="$(du -sk "${pkg_root}" | awk '{print $1}')"

  {
    echo "Package: ${pkg_name}"
    echo "Version: ${DEB_VERSION}"
    echo "Section: science"
    echo "Priority: optional"
    echo "Architecture: ${ARCH}"
    echo "Installed-Size: ${installed_size}"
    echo "Depends: libgtk-3-0t64 | libgtk-3-0, libblkid1, liblzma5, libsecret-tools"
    if [[ "${ed}" == "standard" ]]; then
      echo "Recommends: gnome-keyring | kwalletmanager, libsecret-1-0, libvulkan1, libgl1-mesa-dri, libegl-mesa0"
    else
      echo "Recommends: gnome-keyring | kwalletmanager, libsecret-1-0, libgl1-mesa-dri, libegl-mesa0"
    fi
    if [[ -n "${provides_line}" ]]; then
      echo "${provides_line}"
    fi
    echo "${conflicts_line}"
    echo "${replaces_line}"
    echo "Maintainer: Wenyao Project <noreply@wenyao.local>"
    echo "Description: 文鳐 (Wenyao) — LLM Academic Translator & Dictionary ${desc_suffix}"
    echo " LLM-powered academic dictionary, text translator, and PDF/DOCX/LaTeX/Markdown"
    echo " document translator tailored for Physics and AI research, with built-in"
    echo " offline GGUF local model engine (llama.cpp)."
  } > "${pkg_root}/DEBIAN/control"

  cat > "${pkg_root}/DEBIAN/postinst" <<'EOF'
#!/usr/bin/env bash
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
EOF
  chmod 0755 "${pkg_root}/DEBIAN/postinst"

  cat > "${pkg_root}/DEBIAN/postrm" <<'EOF'
#!/usr/bin/env bash
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
EOF
  chmod 0755 "${pkg_root}/DEBIAN/postrm"

  mkdir -p "${OUT_DIR}"
  deb_out="${OUT_DIR}/${pkg_name}_${VERSION}_${ARCH}.deb"
  dpkg-deb --build --root-owner-group -Zxz "-z${xz_level}" "${pkg_root}" "${deb_out}"
  echo "Built Debian package (${ed}): ${deb_out} ($(stat -c%s "${deb_out}") bytes)"
}

if [[ "${EDITION}" == "all" ]]; then
  build_one "standard"
  build_one "cuda"
else
  build_one "${EDITION}"
fi
