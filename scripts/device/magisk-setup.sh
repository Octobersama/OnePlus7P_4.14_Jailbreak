#!/system/bin/sh
# Start Magisk's daemon from a rooted shell (the LD_PRELOAD exploit already
# applied) without a patched boot image. Magisk normally starts magiskd from
# its own tmpfs, so recreate that layout:
#   - tmpfs on /debug_ramdisk (needed by get_magisk_tmp())
#   - the binary itself under the tmpfs (daemon start requires /proc/self/exe
#     to live there)
#   - the device socket dir
#   - a temporary policy so the ADB shell (uid 2000) is allowed
cd /data/local/tmp || exit 1

mount -t tmpfs magisk /debug_ramdisk 2>/dev/null || true
mkdir -p /debug_ramdisk/.magisk/device || exit 1
cp -f ./magisk /debug_ramdisk/magisk || exit 1
chmod 755 /debug_ramdisk/magisk

setsid /debug_ramdisk/magisk --daemon >/data/local/tmp/magiskd.log 2>&1 < /dev/null &

i=0
while [ "$i" -lt 50 ]; do
    /debug_ramdisk/magisk -v >/dev/null 2>&1 && break
    sleep 1
    i=$((i + 1))
done

sh /data/local/tmp/magisk-seed.sh
