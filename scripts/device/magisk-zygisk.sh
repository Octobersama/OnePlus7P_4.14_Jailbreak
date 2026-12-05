#!/system/bin/sh
# Enable Magisk's built-in Zygisk for the current session.
# The boot stage only runs once per daemon, so restart magiskd before
# sending --post-fs-data; zygote is then restarted on its own.
M=/debug_ramdisk/magisk
$M --sqlite "UPDATE settings SET value=1 WHERE key='zygisk';"
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('bootloop',0);"
# fresh daemon so the boot stage is not skipped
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
sleep 1
$M resetprop ro.dalvik.vm.native.bridge libzygisk.so
getprop ro.dalvik.vm.native.bridge
# zygote restart makes ART load the loader; apps restart
kill -9 $(pidof zygote) 2>/dev/null
