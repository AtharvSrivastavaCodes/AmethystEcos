#!/usr/bin/env bash
# Rebuilds the release artifacts and writes SHA-256 checksums.
#
# Usage:
#   tool/release.sh             # Linux packages + Android APK (when SDK exists)
#   tool/release.sh linux       # Linux RPM and DEB only
#   tool/release.sh android     # Android APK only
#
# Windows builds need a Windows host or the GitHub Actions workflow; run
# tool/package_windows.ps1 there. Output: dist/<version>/{linux,android}/ and
# dist/<version>/SHA256SUMS.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(sed -n 's/^version:[[:space:]]*\([0-9][^+]*\).*/\1/p' pubspec.yaml | head -1)"
OUT="$ROOT/dist/$VERSION"
TARGET="${1:-all}"

mkdir -p "$OUT/linux" "$OUT/android" "$OUT/windows"

build_linux() {
  flutter build linux --release
  bash "$ROOT/tool/package_linux.sh"
}

build_android() {
  if [[ -z "${ANDROID_HOME:-}" && -z "${ANDROID_SDK_ROOT:-}" ]]; then
    echo "ANDROID_HOME / ANDROID_SDK_ROOT is not set; skipping Android APK." >&2
    return 0
  fi
  if [[ ! -f "$ROOT/android/key.properties" ]]; then
    echo "Release signing is not configured: missing android/key.properties." >&2
    echo "Create it with storeFile, storePassword, keyAlias and keyPassword." >&2
    return 1
  fi
  local key_store
  key_store="$(sed -n 's/^storeFile[[:space:]]*=[[:space:]]*//p' "$ROOT/android/key.properties" | tr -d '\r')"
  if [[ -z "$key_store" || ! -f "$ROOT/android/app/$key_store" ]]; then
    echo "Release keystore not found: $key_store" >&2
    return 1
  fi
  flutter build apk --release
  local apk="$ROOT/build/app/outputs/flutter-apk/app-release.apk"
  if [[ ! -f "$apk" ]]; then
    echo "Android build did not produce $apk" >&2
    return 1
  fi
  cp "$apk" "$OUT/android/AmethystEcos-$VERSION-android.apk"
  echo "APK: $OUT/android/AmethystEcos-$VERSION-android.apk"
}

case "$TARGET" in
  all)
    build_linux
    build_android
    ;;
  linux) build_linux ;;
  android) build_android ;;
  *)
    echo "Usage: $0 [all|linux|android]" >&2
    exit 2
    ;;
esac

(
  cd "$OUT"
  find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS
)
echo "Checksums: $OUT/SHA256SUMS"
