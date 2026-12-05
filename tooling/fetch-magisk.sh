#!/usr/bin/env bash
# Download a Magisk release APK and extract the arm64 magisk binary.
#   tooling/fetch-magisk.sh [version] [outdir]
# Example: tooling/fetch-magisk.sh v31.1 artifacts/magisk
set -euo pipefail

VER=${1:-v31.1}
OUT=${2:-artifacts/magisk}
mkdir -p "$OUT"

APK="$OUT/Magisk-$VER.apk"
if [ ! -f "$APK" ]; then
    echo "downloading Magisk $VER ..." >&2
    curl -L -o "$APK" \
        "https://github.com/topjohnwu/Magisk/releases/download/$VER/Magisk-$VER.apk"
fi

rm -rf "$OUT/extract"
unzip -o -q "$APK" "lib/arm64-v8a/libmagisk.so" -d "$OUT/extract"
cp "$OUT/extract/lib/arm64-v8a/libmagisk.so" "$OUT/magisk"
chmod 755 "$OUT/magisk"
echo "$OUT/magisk"
