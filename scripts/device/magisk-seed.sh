#!/system/bin/sh
# Seed a minimal policy for this session:
#   root_access=3  (apps + ADB)
#   uid 2000 (shell) -> ALLOW (policy=2)
#   the Magisk app's uid -> ALLOW
# Magisk policy values: DENY=0, QUERY=1, ALLOW=2.
M=/debug_ramdisk/magisk
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('root_access',3);"
$M --sqlite "INSERT OR REPLACE INTO policies (uid,policy,until,logging,notification) VALUES (2000,2,0,1,1);"
APP=$(pm list packages -U 2>/dev/null | sed -n 's/^package:com\.topjohnwu\.magisk uid:\([0-9][0-9]*\).*/\1/p')
if [ -n "$APP" ]; then
    $M --sqlite "INSERT OR REPLACE INTO policies (uid,policy,until,logging,notification) VALUES ($APP,2,0,1,1);"
fi
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('bootloop',0);"
