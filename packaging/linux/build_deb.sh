#!/usr/bin/env bash
set -euo pipefail

# Build Debian/Ubuntu (.deb) package for Wenyao (文鳐).
# Usage: ./packaging/linux/build_deb.sh [VERSION]

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="${1:-0.1.0-alpha2}"
# Debian sorts ~alpha1 before final 0.1.0 cleanly.
DEB_VERSION="${VERSION//-/\~}"
ARCH="amd64"

FLUTTER_BUNDLE="${FLUTTER_BUNDLE:-${ROOT}/frontend/build/linux/x64/release/bundle}"
BACKEND_BUNDLE="${BACKEND_BUNDLE:-${ROOT}/backend/dist/ai-translator-backend}"
OUT_DIR="${OUT_DIR:-${ROOT}/dist/release/${VERSION}}"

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

PKG_ROOT="${STAGE}/wenyao_${VERSION}_${ARCH}"
mkdir -p \
  "${PKG_ROOT}/DEBIAN" \
  "${PKG_ROOT}/opt/wenyao" \
  "${PKG_ROOT}/usr/bin" \
  "${PKG_ROOT}/usr/share/applications" \
  "${PKG_ROOT}/usr/share/metainfo"

cp -a "${FLUTTER_BUNDLE}/." "${PKG_ROOT}/opt/wenyao/"
cp -a "${BACKEND_BUNDLE}" "${PKG_ROOT}/opt/wenyao/backend"
chmod 0755 "${PKG_ROOT}/opt/wenyao/ai_translator" "${PKG_ROOT}/opt/wenyao/backend/ai-translator-backend"
if [[ -f "${PKG_ROOT}/opt/wenyao/backend/_internal/tools/typst" ]]; then
  chmod 0755 "${PKG_ROOT}/opt/wenyao/backend/_internal/tools/typst"
fi

cat > "${PKG_ROOT}/usr/bin/wenyao" <<'EOF'
#!/usr/bin/env bash
exec /opt/wenyao/ai_translator "$@"
EOF
chmod 0755 "${PKG_ROOT}/usr/bin/wenyao"

cp "${ROOT}/packaging/linux/wenyao.desktop" "${PKG_ROOT}/usr/share/applications/wenyao.desktop"
cp "${ROOT}/packaging/linux/io.wenyao.translator.metainfo.xml" \
   "${PKG_ROOT}/usr/share/metainfo/io.wenyao.translator.metainfo.xml"

for sz in 16 32 48 64 128 256 512; do
  mkdir -p "${PKG_ROOT}/usr/share/icons/hicolor/${sz}x${sz}/apps"
  cp "${ROOT}/packaging/icons/hicolor/${sz}x${sz}/apps/wenyao.png" \
     "${PKG_ROOT}/usr/share/icons/hicolor/${sz}x${sz}/apps/wenyao.png"
done

INSTALLED_SIZE="$(du -sk "${PKG_ROOT}" | awk '{print $1}')"

cat > "${PKG_ROOT}/DEBIAN/control" <<EOF
Package: wenyao
Version: ${DEB_VERSION}
Section: science
Priority: optional
Architecture: ${ARCH}
Installed-Size: ${INSTALLED_SIZE}
Depends: libgtk-3-0t64 | libgtk-3-0, libblkid1, liblzma5, libsecret-tools
Recommends: gnome-keyring | kwalletmanager, libsecret-1-0
Maintainer: Wenyao Project <noreply@wenyao.local>
Description: 文鳐 (Wenyao) — LLM Academic Translator & Dictionary
 LLM-powered academic dictionary, text translator, and PDF/DOCX/LaTeX/Markdown
 document translator tailored for Physics and AI research.
EOF

cat > "${PKG_ROOT}/DEBIAN/postinst" <<'EOF'
#!/usr/bin/env bash
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
EOF
chmod 0755 "${PKG_ROOT}/DEBIAN/postinst"

cat > "${PKG_ROOT}/DEBIAN/postrm" <<'EOF'
#!/usr/bin/env bash
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
EOF
chmod 0755 "${PKG_ROOT}/DEBIAN/postrm"

mkdir -p "${OUT_DIR}"
DEB_OUT="${OUT_DIR}/wenyao_${VERSION}_${ARCH}.deb"
dpkg-deb --build --root-owner-group "${PKG_ROOT}" "${DEB_OUT}"
echo "Built Debian package: ${DEB_OUT} ($(stat -c%s "${DEB_OUT}") bytes)"
