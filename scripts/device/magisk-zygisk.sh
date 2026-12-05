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
$M --zygote-restart
sleep 1
old_ss=$(pidof system_server)
kill -9 $(pidof zygote) 2>/dev/null
# wait for the new system_server, then start the service stage so lspd
# (LSPosed) attaches to the fresh system_server instead of the dying one
i=0
while [ "$i" -lt 60 ]; do
    new_ss=$(pidof system_server)
    if [ -n "$new_ss" ] && [ "$new_ss" != "$old_ss" ]; then
        break
    fi
    sleep 1
    i=$((i + 1))
done
sleep 8
$M --service
# LSPosed starts lspd at the service stage; its bridge only reaches a
# system_server that was forked from an already-injected zygote. If the
# bridge did not land, one more zygote kick lets lspd re-register.
if [ -d /data/adb/modules/zygisk_lsposed ]; then
    sleep 8
    logf=$(ls -t /data/adb/lspd/log/verbose_*.log 2>/dev/null | head -1)
    if [ -z "$logf" ] || ! grep -aq "sent service to bridge" "$logf"; then
        kill -9 $(pidof zygote) 2>/dev/null
        sleep 10
    fi
fi
