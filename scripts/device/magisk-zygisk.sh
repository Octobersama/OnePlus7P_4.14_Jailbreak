#!/system/bin/sh
# Enable Zygisk for the current session (run as root, magiskd active).
# Zygisk injects through ART's native bridge: the magisk binary is
# magic-mounted as /system/lib64/libzygisk.so, the bridge prop points at it,
# and zygote loads it on start. Requires the policy to be loaded and the
# daemon's zygisk flag to be set by a post-fs-data run.
M=/debug_ramdisk/magisk
$M --sqlite "UPDATE settings SET value=1 WHERE key='zygisk';"
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('bootloop',0);"
$M --post-fs-data
sleep 2
$M resetprop ro.dalvik.vm.native.bridge libzygisk.so
ls -l /system/lib64/libzygisk.so
getprop ro.dalvik.vm.native.bridge
# zygote is restarted by init; apps restart and see ZYGISK_ENABLED=1
kill -9 $(pidof zygote) 2>/dev/null
