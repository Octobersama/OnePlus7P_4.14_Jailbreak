#!/system/bin/sh
# Seed a minimal policy for this session:
#   root_access=3  (apps + ADB)
#   uid 2000 (shell) -> ALLOW (policy=2)
# Magisk policy values: DENY=0, QUERY=1, ALLOW=2.
M=/debug_ramdisk/magisk
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES ('root_access',3);"
$M --sqlite "INSERT OR REPLACE INTO policies (uid,policy,until,logging,notification) VALUES (2000,2,0,1,1);"
