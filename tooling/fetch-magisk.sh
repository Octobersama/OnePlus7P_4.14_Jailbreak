#!/usr/bin/env bash
# Download a Magisk release APK and extract what the runtime setup needs:
#   $OUT/magisk                  the daemon/client binary
#   $OUT/stage/lib/arm64-v8a/    libmagisk/libbusybox/libmagiskboot/... .so
#   $OUT/stage/assets/           util_functions.sh, boot_patch.sh, addon.d.sh
# Usage: tooling/fetch-magisk.sh [version] [outdir]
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

rm -rf "$OUT/extract" "$OUT/stage"
unzip -o -q "$APK" \
    "lib/arm64-v8a/libmagisk.so" \
    "lib/arm64-v8a/libbusybox.so" \
    "lib/arm64-v8a/libmagiskboot.so" \
    "lib/arm64-v8a/libmagiskinit.so" \
    "lib/arm64-v8a/libmagiskpolicy.so" \
    "assets/util_functions.sh" \
    "assets/boot_patch.sh" \
    "assets/addon.d.sh" \
    -d "$OUT/stage"
cp "$OUT/stage/lib/arm64-v8a/libmagisk.so" "$OUT/magisk"
chmod 755 "$OUT/magisk"
echo "$OUT/magisk"
