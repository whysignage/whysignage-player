#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-2.28.0}"
ARCH="${2:-amd64}"
BUNDLE_DIR="${3:-build/linux/x64/release/bundle}"
OUT_DIR="dist"
PKG_ROOT="$(mktemp -d)"
trap 'rm -rf "${PKG_ROOT}"' EXIT

if [[ ! -d "${BUNDLE_DIR}" ]]; then
  echo "ERROR: Linux Flutter release bundle not found at ${BUNDLE_DIR}. Run 'flutter build linux --release' first."
  exit 1
fi

mkdir -p "${PKG_ROOT}/DEBIAN" \
  "${PKG_ROOT}/opt/whysignage-player" \
  "${PKG_ROOT}/usr/bin" \
  "${PKG_ROOT}/usr/share/applications" \
  "${OUT_DIR}"

cp -a "${BUNDLE_DIR}/." "${PKG_ROOT}/opt/whysignage-player/"
ln -sf /opt/whysignage-player/whysignage_player "${PKG_ROOT}/usr/bin/whysignage-player"
cp packaging/flatpak/com.whysignage.Player.desktop "${PKG_ROOT}/usr/share/applications/"
for size in 64 128 256 512; do
  install -Dm644 "packaging/icons/com.whysignage.Player-${size}.png" "${PKG_ROOT}/usr/share/icons/hicolor/${size}x${size}/apps/com.whysignage.Player.png"
done
install -Dm644 packaging/icons/com.whysignage.Player.svg "${PKG_ROOT}/usr/share/icons/hicolor/scalable/apps/com.whysignage.Player.svg"

cat > "${PKG_ROOT}/DEBIAN/control" <<EOF
Package: whysignage-player
Version: ${VERSION}
Section: video
Priority: optional
Architecture: ${ARCH}
Maintainer: WhySignage Team <maintainers@whysignage.com>
Depends: libgtk-3-0, libmpv2 | libmpv1, libwebkit2gtk-4.1-0 | libwebkit2gtk-4.0-37
Description: WhySignage Multi-Zone Open-Source Digital Signage Player
 Native Flutter & libmpv digital signage player with Zero-Trust Ed25519 pairing,
 offline CAS SHA-256 verification, and deterministic Epoch sync.
EOF

dpkg-deb --build "${PKG_ROOT}" "${OUT_DIR}/whysignage-player_${VERSION}_${ARCH}.deb"
echo "Built ${OUT_DIR}/whysignage-player_${VERSION}_${ARCH}.deb"
