# Tooling

The image pipeline is intentionally reproducible; all large artifacts stay in
`artifacts/` (git-ignored).

## Matching OTA → boot → Image → symbols

```sh
# 1. Full OTA (exact build; ~2.6 GB)
curl -L -C - -o artifacts/OnePlus7ProOxygen_21.P.45_OTA_0450_all_2206171138_fa345ce5f997412d.zip \
  'https://gauss-otacostmanual-sg.allawnofs.com/ota/22/06/27/fc21c371-da9d-4a18-8bd9-914dcbc5e8b9.zip'

# 2. The zip stores payload.bin at offset 1836.  Carve it, then let
#    payload_dumper extract only the boot partition.
tail -c +1837 artifacts/OnePlus7ProOxygen_21.P.45_OTA_0450_all_2206171138_fa345ce5f997412d.zip \
  > artifacts/payload.partial
python - <<'PY'
from payload_dumper.dumper import Dumper
Dumper(open('artifacts/payload.partial','rb'), 'artifacts/bootdump',
       images='boot', workers=1).run()
PY

# 3. Android boot image → raw Image, then recover kallsyms.
python tooling/unpack_bootimg.py \
  artifacts/bootdump/boot.img artifacts/bootdump/unpacked
vmlinux-to-elf artifacts/bootdump/unpacked/kernel artifacts/bootdump/vmlinux.elf
```

`payload_dumper` and `vmlinux-to-elf` are Python packages. The `boot` data
range begins around payload offset 1.7 MB, so a partial payload is sufficient
once that range is present.

## Source

Use the official OnePlus tree for this family:

```text
https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150
branch oneplus/SM8150_R_10.0  (VERSION=4 PATCHLEVEL=14 SUBLEVEL=190)
```

Do not patch or rebuild the running kernel for the first proof; the OTA
`Image` is the reference binary.
