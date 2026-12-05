#!/system/bin/sh
# Activate Zygisk Next (zygisksu module) for the current session.
# Built-in Zygisk must be off. Module sepolicy rules are normally applied at
# boot by magiskinit, so apply them here explicitly. The boot stage only runs
# once per daemon: restart magiskd before --post-fs-data.
M=/debug_ramdisk/magisk
MP=/data/adb/magisk/magiskpolicy
$M --sqlite "UPDATE settings SET value=0 WHERE key='zygisk';"
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('bootloop',0);"
$M resetprop ro.dalvik.vm.native.bridge 0
for rule in /data/adb/modules/zygisksu/sepolicy.rule /data/adb/modules/zygisk_lsposed/sepolicy.rule; do
    [ -f "$rule" ] && $MP --live --apply "$rule" 2>/dev/null
done
kill -9 $(pidof magiskd) 2>/dev/null
sleep 1
setsid $M --daemon >/data/local/tmp/magiskd.log 2>&1 < /dev/null &
i=0
while [ "$i" -lt 30 ]; do
    $M -v >/dev/null 2>&1 && break
    sleep 1
    i=$((i + 1))
done
$M --post-fs-data
sleep 2
$M --service
sleep 2
# zygote restart makes Zygisk Next attach; apps restart
kill -9 $(pidof zygote) 2>/dev/null
