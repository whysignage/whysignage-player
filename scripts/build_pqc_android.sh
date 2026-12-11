#!/usr/bin/env bash
set -euo pipefail

# Cross-compiles native/whysignage_pqc_ffi (Ed25519 + NIST FIPS 204 ML-DSA-65)
# for all Android ABIs and installs libwhysignage_pqc_ffi.so into android/app/src/main/jniLibs/.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
MANIFEST_PATH="${ROOT_DIR}/native/whysignage_pqc_ffi/Cargo.toml"
JNILIBS_DIR="${ROOT_DIR}/android/app/src/main/jniLibs"

find_ndk() {
  for cand in "${ANDROID_NDK_HOME:-}" "${ANDROID_NDK_ROOT:-}" "${ANDROID_NDK:-}"; do
    if [ -n "${cand}" ] && [ -d "${cand}/toolchains/llvm/prebuilt" ]; then
      echo "${cand}"
      return 0
    fi
  done
  for sdk in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$HOME/Library/Android/sdk" "$HOME/Android/Sdk"; do
    if [ -n "${sdk}" ] && [ -d "${sdk}/ndk" ]; then
      local latest
      latest="$(ls -1 "${sdk}/ndk" | sort -V | tail -n 1)"
      if [ -n "${latest}" ] && [ -d "${sdk}/ndk/${latest}/toolchains/llvm/prebuilt" ]; then
        echo "${sdk}/ndk/${latest}"
        return 0
      fi
    fi
  done
  return 1
}

NDK_DIR="$(find_ndk)" || {
  echo "ERROR: Android NDK not found. Set ANDROID_NDK_HOME or install NDK under ANDROID_HOME/ndk." >&2
  exit 1
}

HOST_TAG="$(ls -1 "${NDK_DIR}/toolchains/llvm/prebuilt" | head -n 1)"
TOOLCHAIN_BIN="${NDK_DIR}/toolchains/llvm/prebuilt/${HOST_TAG}/bin"
if [ ! -d "${TOOLCHAIN_BIN}" ]; then
  echo "ERROR: NDK LLVM toolchain bin dir not found at ${TOOLCHAIN_BIN}" >&2
  exit 1
fi

pick_clang() {
  local prefix="$1"
  for api in 24 23 22 21 26 28; do
    if [ -x "${TOOLCHAIN_BIN}/${prefix}${api}-clang" ]; then
      echo "${TOOLCHAIN_BIN}/${prefix}${api}-clang"
      return 0
    fi
  done
  echo "ERROR: No ${prefix}*-clang found in ${TOOLCHAIN_BIN}" >&2
  exit 1
}

AARCH64_CC="$(pick_clang "aarch64-linux-android")"
ARMV7_CC="$(pick_clang "armv7a-linux-androideabi")"
X86_64_CC="$(pick_clang "x86_64-linux-android")"
LLVM_AR="${TOOLCHAIN_BIN}/llvm-ar"

echo "[build_pqc_android] Using NDK=${NDK_DIR} (${HOST_TAG})"

export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="${AARCH64_CC}"
export CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER="${ARMV7_CC}"
export CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER="${X86_64_CC}"
if [ -x "${LLVM_AR}" ]; then
  export CARGO_TARGET_AARCH64_LINUX_ANDROID_AR="${LLVM_AR}"
  export CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_AR="${LLVM_AR}"
  export CARGO_TARGET_X86_64_LINUX_ANDROID_AR="${LLVM_AR}"
fi

build_abi() {
  local target="$1"
  local abi="$2"
  echo "[build_pqc_android] Building ${target} -> jniLibs/${abi}/libwhysignage_pqc_ffi.so"
  cargo build --manifest-path "${MANIFEST_PATH}" --release --target "${target}"
  local src="${ROOT_DIR}/native/whysignage_pqc_ffi/target/${target}/release/libwhysignage_pqc_ffi.so"
  if [ ! -f "${src}" ]; then
    echo "ERROR: Expected compiled shared library at ${src}" >&2
    exit 1
  fi
  mkdir -p "${JNILIBS_DIR}/${abi}"
  cp -f "${src}" "${JNILIBS_DIR}/${abi}/libwhysignage_pqc_ffi.so"
}

build_abi "aarch64-linux-android" "arm64-v8a"
build_abi "armv7-linux-androideabi" "armeabi-v7a"
build_abi "x86_64-linux-android" "x86_64"

echo "[build_pqc_android] Installed PQC native libraries:"
ls -lh "${JNILIBS_DIR}"/*/libwhysignage_pqc_ffi.so
