#!/system/bin/sh
# Activate Zygisk Next (zygisksu module) for the current session.
# The module must be installed in /data/adb/modules/zygisksu and Magisk's
# built-in Zygisk must be off. Runs as root with magiskd active.
M=/debug_ramdisk/magisk
$M --sqlite "UPDATE settings SET value=0 WHERE key='zygisk';"
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('bootloop',0);"
$M resetprop ro.dalvik.vm.native.bridge 0
# module scripts: post-fs-data starts zn-daemon, service runs service-stage
$M --post-fs-data
sleep 1
$M --service
sleep 2
# zygote restart makes Zygisk Next attach; apps restart, daemons survive
kill -9 $(pidof zygote) 2>/dev/null
