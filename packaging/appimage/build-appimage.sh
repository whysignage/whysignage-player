#!/usr/bin/env bash
set -euo pipefail

# Build Linux release bundle and package as AppImage (requires appimagetool on PATH)
flutter build linux --release

APPDIR="build/AppDir"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib" "$APPDIR/usr/share/applications"

cp -r build/linux/x64/release/bundle/* "$APPDIR/usr/bin/" || cp -r build/linux/arm64/release/bundle/* "$APPDIR/usr/bin/"
cp packaging/flatpak/com.whysignage.Player.desktop "$APPDIR/com.whysignage.Player.desktop"

cat > "$APPDIR/AppRun" <<'EOF'
#!/usr/bin/env bash
HERE="$(dirname "$(readlink -f "${0}")")"
export LD_LIBRARY_PATH="${HERE}/usr/bin/lib:${LD_LIBRARY_PATH:-}"
exec "${HERE}/usr/bin/whysignage_player" "$@"
EOF
chmod +x "$APPDIR/AppRun"

if command -v appimagetool >/dev/null 2>&1; then
  appimagetool "$APPDIR" "build/WhySignage-Player.AppImage"
else
  echo "AppDir prepared at $APPDIR (install appimagetool to produce .AppImage)"
fi
