#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-2.28.0}"
APP_BUNDLE="${2:-build/macos/Build/Products/Release/WhySignage Player.app}"
OUT_DIR="dist"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

if [[ ! -d "${APP_BUNDLE}" ]]; then
  echo "ERROR: macOS app bundle not found at ${APP_BUNDLE}. Run 'flutter build macos --release' first."
  exit 1
fi

mkdir -p "${OUT_DIR}"
cp -R "${APP_BUNDLE}" "${STAGE_DIR}/WhySignage Player.app"
ln -sf /Applications "${STAGE_DIR}/Applications"

hdiutil create \
  -volname "WhySignage Player ${VERSION}" \
  -srcfolder "${STAGE_DIR}" \
  -ov \
  -format UDZO \
  "${OUT_DIR}/WhySignage-Player-${VERSION}-macOS.dmg"

echo "Built ${OUT_DIR}/WhySignage-Player-${VERSION}-macOS.dmg"
