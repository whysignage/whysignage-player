#!/usr/bin/env bash
# Builds and verifies a local APK. This script never publishes anything.
set +x
set -euo pipefail
umask 077

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# == 2 ]] || fail "Usage: $0 /absolute/path/to/keystore /absolute/path/to/new-output-directory"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
key="$1"
output="$2"
[[ "$key" = /* && -f "$key" && ! -L "$key" ]] || fail 'Use an absolute, non-symlink keystore path.'
key="$(cd "$(dirname "$key")" && pwd -P)/$(basename "$key")"
[[ "$key" != "$root/"* ]] || fail 'Keep the keystore outside the checkout.'
[[ "$output" = /* && ! -e "$output" ]] || fail 'Use an absolute path for a new output directory.'
output="$(cd "$(dirname "$output")" && pwd -P)/$(basename "$output")"
[[ "$output" != "$root/"* ]] || fail 'Keep release output outside the checkout.'
mode="$(stat -f '%Lp' "$key" 2>/dev/null || stat -c '%a' "$key")"
[[ "$mode" == 400 || "$mode" == 600 ]] || fail 'Keystore permissions must be 0400 or 0600.'
expected="$(cat "$root/packaging/stores/google-play/direct-release-cert.sha256")"
[[ "$expected" =~ ^[0-9a-f]{64}$ ]] || fail 'The checked-in production certificate pin is missing.'
: "${ANDROID_HOME:?Set ANDROID_HOME to the trusted Android SDK}"
: "${WHYSIGNAGE_ANDROID_KEY_ALIAS:?Set the local signing key alias}"
: "${WHYSIGNAGE_ANDROID_STORE_PASSWORD:?Provide the local keystore password}"
: "${WHYSIGNAGE_ANDROID_KEY_PASSWORD:?Provide the local key password}"
tools="$ANDROID_HOME/build-tools/36.0.0"
for tool in apksigner zipalign aapt; do
  [[ -x "$tools/$tool" ]] || fail "Android SDK Build Tools 36.0.0 required ($tool)."
done
store_password=$WHYSIGNAGE_ANDROID_STORE_PASSWORD
key_password=$WHYSIGNAGE_ANDROID_KEY_PASSWORD
unset WHYSIGNAGE_ANDROID_STORE_PASSWORD WHYSIGNAGE_ANDROID_KEY_PASSWORD
unset KEYSTORE_PATH KEYSTORE_PASSWORD KEY_ALIAS KEY_PASSWORD
actual="$(
  LC_ALL=C WHYSIGNAGE_ANDROID_STORE_PASSWORD="$store_password" keytool -exportcert -alias "$WHYSIGNAGE_ANDROID_KEY_ALIAS" -keystore "$key" \
    -storepass:env WHYSIGNAGE_ANDROID_STORE_PASSWORD 2>/dev/null | shasum -a 256 | cut -d' ' -f1
)" || fail 'Cannot read public certificate from the expected signer.'
[[ "$actual" == "$expected" ]] || fail 'Local public certificate does not match the repository pin.'

cd "$root"
[[ -z "$(git status --porcelain --untracked-files=normal)" ]] || fail 'Build from a clean, reviewed checkout.'
version="$(sed -nE 's/^version: ([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$/\1/p' pubspec.yaml)"
version_code="$(sed -nE 's/^version: ([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$/\2/p' pubspec.yaml)"
[[ -n "$version" && -n "$version_code" ]] || fail 'Invalid player version.'
[[ "$version_code" -gt 34 ]] || fail 'Local direct signing starts after desktop-only v2.32.2.'
tag="$(git describe --exact-match --tags HEAD 2>/dev/null)" || fail 'Build from a reviewed version tag.'
[[ "$tag" == "v$version" ]] || fail 'Tag and pubspec version differ.'
flutter --version --machine | python3 -c 'import json,sys; sys.exit(json.load(sys.stdin)["frameworkVersion"] != "3.50.1")' ||
  fail 'Flutter 3.50.1 required.'

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
./scripts/build_pqc_android.sh
flutter pub get --enforce-lockfile
# Delete only known Gradle outputs from this checkout; verify the fresh output again below.
rm -f build/app/outputs/apk/release/app-release-unsigned.apk
WHYSIGNAGE_BUILD_UNSIGNED_APK=1 flutter build apk --release --no-pub \
  --dart-define="WHYSIGNAGE_PLAYER_VERSION=$version" --dart-define=WHYSIGNAGE_MIN_CORE_VERSION=2.52.0
apk='build/app/outputs/apk/release/app-release-unsigned.apk'
[[ -s "$apk" ]] || fail 'No fresh unsigned APK generated.'
"$tools/zipalign" -P 16 -f 4 "$apk" "$scratch/aligned.apk"
name="whysignage-player-android-$version.apk"
WHYSIGNAGE_ANDROID_STORE_PASSWORD="$store_password" WHYSIGNAGE_ANDROID_KEY_PASSWORD="$key_password" \
  "$tools/apksigner" sign --ks "$key" --ks-key-alias "$WHYSIGNAGE_ANDROID_KEY_ALIAS" \
  --ks-pass env:WHYSIGNAGE_ANDROID_STORE_PASSWORD --key-pass env:WHYSIGNAGE_ANDROID_KEY_PASSWORD \
  --out "$scratch/$name" "$scratch/aligned.apk"
unset store_password key_password
"$tools/zipalign" -c -P 16 4 "$scratch/$name"
verified="$("$tools/apksigner" verify --print-certs -Werr "$scratch/$name" |
  sed -n 's/^Signer #[0-9][0-9]* certificate SHA-256 digest: //p')"
[[ "$verified" == "$expected" ]] || fail 'Signed APK certificate differs from pin.'
badging="$("$tools/aapt" dump badging "$scratch/$name")"
[[ "$badging" == "package: name='com.whysignage.player' versionCode='$version_code' versionName='$version'"* ]] ||
  fail 'Unexpected signed APK application ID, version or version code.'
unzip -tq "$scratch/$name"
unzip -Z1 "$scratch/$name" > "$scratch/entries"
for abi in arm64-v8a armeabi-v7a x86_64; do
  grep -Fxq "lib/$abi/libwhysignage_pqc_ffi.so" "$scratch/entries" || fail "Missing PQC library: $abi"
done
mkdir "$output"
cp "$scratch/$name" "$output/"
(cd "$output" && shasum -a 256 "$name" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
printf 'Verified local artifact: %s/%s\nNot uploaded; check migration and channel compatibility before publishing.\n' "$output" "$name"
