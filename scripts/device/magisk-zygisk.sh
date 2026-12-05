#!/system/bin/sh
# Generic Zygisk activation for the current session (run as root, magiskd up).
# It does NOT toggle Magisk's Zygisk switch and does NOT install/remove any
# module. It only performs the runtime steps a boot would do, and only when
# something actually needs Zygisk:
#   - built-in Zygisk enabled (magisk --sqlite settings.zygisk=1), or
#   - an enabled Zygisk-related module (a module with a zygisk/ directory, or
#     the Zygisk Next provider).
# LSPosed recovery runs only when LSPosed is installed. FORCE_Z=1 / FORCE_LSP=1
# (the -z / -lsp flags) skip those checks and always run the steps.
#
# Steps: apply sepolicy.rule -> restart magiskd (a boot stage runs once per
# daemon) -> post-fs-data -> zygote-restart trigger -> restart zygote ->
# wait for the new system_server -> service stage (LSPosed's lspd attaches to
# the fresh system_server) -> optional bridge check + one more zygote kick.
M=/debug_ramdisk/magisk
MP=/data/adb/magisk/magiskpolicy
FORCE_Z=${FORCE_Z:-0}
FORCE_LSP=${FORCE_LSP:-0}

builtin=0
[ "$($M --sqlite "SELECT value FROM settings WHERE key='zygisk';" 2>/dev/null)" = "1" ] && builtin=1
mods=0
for d in /data/adb/modules/*; do
    [ -d "$d" ] || continue
    [ -f "$d/disable" ] && continue
    if [ -d "$d/zygisk" ] || grep -q '^id=zygisksu' "$d/module.prop" 2>/dev/null; then
        mods=1
        break
    fi
done
lsp=0
for d in /data/adb/modules/*lsposed*; do
    [ -d "$d" ] || continue
    [ -f "$d/disable" ] && continue
    lsp=1
    break
done

echo "==> zygisk: builtin=$builtin modules=$mods lsp=$lsp force_z=$FORCE_Z force_lsp=$FORCE_LSP"
if [ "$FORCE_Z" != 1 ] && [ "$builtin" != 1 ] && [ "$mods" != 1 ]; then
    echo "==> no Zygisk provider/module; skip (Enforcing unchanged)"
    exit 0
fi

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
# system_server forked from an already-injected zygote. If the bridge did not
# land, one more zygote kick lets lspd re-register.
if [ "$FORCE_LSP" = 1 ] || [ "$lsp" = 1 ]; then
    sleep 8
    logf=$(ls -t /data/adb/lspd/log/verbose_*.log 2>/dev/null | head -1)
    if [ -z "$logf" ] || ! grep -aq "sent service to bridge" "$logf"; then
        kill -9 $(pidof zygote) 2>/dev/null
        sleep 10
    fi
fi
