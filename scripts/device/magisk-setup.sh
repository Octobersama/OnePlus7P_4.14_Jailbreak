#!/system/bin/sh
# Activate a full Magisk environment from a rooted shell (the LD_PRELOAD
# exploit already applied). Session-scoped: no boot image change.
#
# The daemon normally relies on magiskinit to prepare the tmpfs, install the
# data dir, magic-mount the applets and load its sepolicy. This script does
# the same steps at runtime, loading the policy *before* the daemon starts so
# it comes up in the magisk domain with correctly labeled files:
#   1. tmpfs over /debug_ramdisk (get_magisk_tmp() needs .magisk)
#   2. env files in /data/magisk
#   3. load the built-in magisk policy (permissive window)
#   4. start the daemon -> it enters u:r:magisk:s0
#   5. --post-fs-data installs /data/adb and magic-mounts the applets
#   6. seed policy, then return SELinux to Enforcing
cd /data/local/tmp || exit 1
M=/debug_ramdisk/magisk

# 1. tmpfs layout
mount -t tmpfs magisk /debug_ramdisk 2>/dev/null || true
mkdir -p /debug_ramdisk/.magisk/device || exit 1
cp -f ./magisk "$M" || exit 1
chmod 755 "$M"

# 2. environment files (extracted from the Magisk APK by fetch-magisk.sh)
rm -rf /data/magisk
mkdir -p /data/magisk || exit 1
cp ./magisk-libs/libmagisk.so /data/magisk/magisk
cp ./magisk-libs/libbusybox.so /data/magisk/busybox
cp ./magisk-libs/libmagiskboot.so /data/magisk/magiskboot
cp ./magisk-libs/libmagiskinit.so /data/magisk/magiskinit
cp ./magisk-libs/libmagiskpolicy.so /data/magisk/magiskpolicy
cp ./magisk-assets/util_functions.sh /data/magisk/util_functions.sh
cp ./magisk-assets/boot_patch.sh /data/magisk/boot_patch.sh
cp ./magisk-assets/addon.d.sh /data/magisk/addon.d.sh
chmod 755 /data/magisk/*

# 3. load the built-in Magisk sepolicy first
/data/magisk/magiskpolicy --live --magisk 2>/dev/null

# 4. start the daemon; with the policy loaded it enters the magisk domain
rm -f /debug_ramdisk/.magisk/device/socket
setsid "$M" --daemon >/data/local/tmp/magiskd.log 2>&1 < /dev/null &
i=0
while [ "$i" -lt 50 ]; do
    "$M" -v >/dev/null 2>&1 && break
    sleep 1
    i=$((i + 1))
done

# 5. install the data dir and magic-mount the applets
"$M" --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('bootloop',0);" 2>/dev/null
"$M" --post-fs-data
sleep 2

# 6. preinit block device (env_check requires it on this version)
if [ ! -b /debug_ramdisk/.magisk/device/preinit ]; then
    U=/dev/block/by-name/userdata
    if [ -e "$U" ]; then
        set -- $(ls -lL "$U" | awk '{print $5, $6}')
        maj=${1%,}
        min=$2
        mknod /debug_ramdisk/.magisk/device/preinit b "$maj" "$min" 2>/dev/null
    fi
fi

# 7. policy: shell + the Magisk app may use su
sh /data/local/tmp/magisk-seed.sh

# 8. root is ready; keep Enforcing
setenforce 1 2>/dev/null
