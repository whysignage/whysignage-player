#!/usr/bin/env bash
set -euo pipefail

# Builds native/whysignage_pqc_ffi static libraries for macOS (universal arm64+x86_64 when both
# targets are installed, or host arch) and iOS (aarch64-apple-ios) for CocoaPods linking.

MODE="${1:-all}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
MANIFEST_PATH="${ROOT_DIR}/native/whysignage_pqc_ffi/Cargo.toml"
TARGET_ROOT="${ROOT_DIR}/native/whysignage_pqc_ffi/target"

has_target() {
  rustup target list --installed | grep -qx "$1"
}

build_macos() {
  local out_dir="${ROOT_DIR}/native/whysignage_pqc_ffi/macos"
  mkdir -p "${out_dir}"
  if has_target "aarch64-apple-darwin" && has_target "x86_64-apple-darwin"; then
    echo "[build_pqc_apple] Building universal macOS staticlib (aarch64 + x86_64)"
    cargo build --manifest-path "${MANIFEST_PATH}" --release --target aarch64-apple-darwin
    cargo build --manifest-path "${MANIFEST_PATH}" --release --target x86_64-apple-darwin
    lipo -create \
      "${TARGET_ROOT}/aarch64-apple-darwin/release/libwhysignage_pqc_ffi.a" \
      "${TARGET_ROOT}/x86_64-apple-darwin/release/libwhysignage_pqc_ffi.a" \
      -output "${out_dir}/libwhysignage_pqc_ffi.a"
  else
    echo "[build_pqc_apple] Building host macOS staticlib + dylib"
    cargo build --manifest-path "${MANIFEST_PATH}" --release
    cp -f "${TARGET_ROOT}/release/libwhysignage_pqc_ffi.a" "${out_dir}/libwhysignage_pqc_ffi.a"
  fi
  # Ensure host release dylib also exists for `flutter test` on macOS.
  cargo build --manifest-path "${MANIFEST_PATH}" --release
  ls -lh "${out_dir}/libwhysignage_pqc_ffi.a"
}

build_ios() {
  local out_dir="${ROOT_DIR}/native/whysignage_pqc_ffi/ios"
  mkdir -p "${out_dir}"
  echo "[build_pqc_apple] Building iOS staticlib (aarch64-apple-ios)"
  cargo build --manifest-path "${MANIFEST_PATH}" --release --target aarch64-apple-ios
  cp -f "${TARGET_ROOT}/aarch64-apple-ios/release/libwhysignage_pqc_ffi.a" "${out_dir}/libwhysignage_pqc_ffi.a"
  ls -lh "${out_dir}/libwhysignage_pqc_ffi.a"
}

case "${MODE}" in
  macos) build_macos ;;
  ios)   build_ios ;;
  all)   build_macos; build_ios ;;
  *)
    echo "Usage: $0 [macos|ios|all]" >&2
    exit 1
    ;;
esac
