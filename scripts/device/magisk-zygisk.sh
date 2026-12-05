#!/system/bin/sh
# Generic Zygisk activation for the current session (run as root, magiskd up).
# It does NOT toggle Magisk's Zygisk switch and does NOT install/remove any
# module. It only performs the runtime steps a boot would do:
#   1. apply every module's sepolicy.rule (normally done by magiskinit)
#   2. restart magiskd so the boot stage runs again (a stage runs once/daemon)
#   3. run post-fs-data and service stages (this runs provider module scripts,
#      e.g. Zygisk Next's zn-daemon; for built-in Zygisk it mounts the loader)
#   4. send the zygote-restart trigger (built-in Zygisk sets its bridge prop)
#   5. restart zygote on its own; apps restart, daemons survive
M=/debug_ramdisk/magisk
MP=/data/adb/magisk/magiskpolicy
for rule in /data/adb/modules/*/sepolicy.rule; do
    [ -f "$rule" ] && $MP --live --apply "$rule" 2>/dev/null
done
# drop earlier Zygisk Next generations before replaying the stage
for p in $(ps -A -o PID,NAME 2>/dev/null | awk '$2 ~ /^zn-/ {print $1}'); do
    kill -9 "$p" 2>/dev/null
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
sleep 1
$M --zygote-restart
sleep 1
kill -9 $(pidof zygote) 2>/dev/null
