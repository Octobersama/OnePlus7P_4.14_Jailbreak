#!/bin/bash
set -e
cd ~/op7-kernel
python3 - <<'PY'
lines=[]
for l in open('/mnt/c/Users/35181/Documents/Work/LSPrivilege/other/OnePlus7P_4.14_Jailbreak/evidence/kernel-config.txt'):
    l=l.strip()
    if l.startswith('CONFIG_'):
        k,v=l.split('=',1)
        if v=='y': lines.append('#define %s 1'%k)
        elif v=='m': lines.append('#define %s_MODULE 1'%k)
        else: lines.append('#define %s %s'%(k,v))
open('include/generated/autoconf.h','w').write('\n'.join(lines)+'\n')
print('wrote',len(lines))
PY
clang --target=aarch64-linux-gnu -nostdinc -isystem /usr/lib/llvm-18/lib/clang/18/include -I./arch/arm64/include -I./arch/arm64/include/generated -I./include -I./arch/arm64/include/uapi -I./arch/arm64/include/generated/uapi -I./include/uapi -I./include/generated/uapi -include ./include/linux/kconfig.h -D__KERNEL__ -Qunused-arguments -mlittle-endian -std=gnu89 -mno-implicit-float -fno-strict-aliasing -fno-common -fshort-wchar -c offset_probe.c -o /tmp/offset_probe2.o 2>&1 | grep -E 'error:|warning:' | head -10 || true
ls -l /tmp/offset_probe2.o 2>/dev/null || true
readelf -x .rodata /tmp/offset_probe2.o 2>/dev/null | sed -n '3,12p'
