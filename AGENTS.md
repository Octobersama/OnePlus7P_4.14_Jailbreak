# AGENTS.md — OnePlus 7 Pro (4.14) jailbreak research

Research repo for temporary root and KernelSU loading on the OnePlus 7 Pro
(`GM1910`, `OnePlus7Pro`, codename `guacamole`, Android 11, Linux 4.14.190).
This is a standalone research project. Do not modify the sibling LSPrivilege
repo while working here.

## Target

```text
Device:   OnePlus 7 Pro, GM1910 ("guacamole")
Build:    OnePlus7ProOxygen_21.P.45_GLO_0450_2206171138
          OxygenOS 11, RKQ1.201022.002, 2206171030
Kernel:   4.14.190-perf+ #1 SMP PREEMPT aarch64
          4.14.190-perf+ (clang 10.0.7 for Android NDK)
SPL:      2022-06-01
SELinux:  Enforcing
ABI:      arm64-v8a
State:    bootloader locked, verified boot green, no root manager
```

Official kernel source for the matching family:

```text
https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150
branch: oneplus/SM8150_R_10.0   (Makefile VERSION=4 PATCHLEVEL=14 SUBLEVEL=190)
```

The device's `uname -r` is exactly `4.14.190-perf+`; every exploit/profile
must be matched against that release. Do not assume another OnePlus kernel
image has the same layout.

## Research priority

| CVE | State |
|---|---|
| **CVE-2026-43499 GhostLock** | **Primary target.** Official 4.14.190 source still has the `current`-based `remove_waiter()`; live unprivileged `FUTEX_CMP_REQUEUE_PI` reaches `EDEADLK` and the rollback path. No write primitive yet. |
| CVE-2026-98260 | Fallback, only after GhostLock is ruled out; 4.14 has POSIX timers but the route/geometry must be re-derived. |
| CVE-2026-64560 | Fallback; 4.14 timer code differs from the 6.6 route. |
| CVE-2026-43049 / 93189 | Check source before claiming applicability. |

The immediate goal is a non-escalating, repeatable proof of the GhostLock
primitive on this exact build, then a minimal temporary-root path and a
KernelSU late-load. Do not call a profile/route supported until it has a
device-gate record.

## Hard constraints

- Preserve user data and app data. Do not wipe, relabel destructively, or
  rewrite app data to fix a diagnostic.
- Keep the bootloader locked. Never flash or write `boot`, `init_boot`,
  `vbmeta`, `system`, `vendor`, `product`, `system_ext`, `odm`, or other
  verified partitions.
- Runtime changes are RAM-only and end with a reboot. Files may be placed only
  under `/data/local/tmp` and must be removed afterward.
- Before any command that can trigger a UAF, race, overflow, or panic, state:
  exact command, target, expected result, worst case, and rollback. The user
  has approved UAF research on this device for this project; that approval
  does not extend to flashing, unlocking, or data destruction.
- Check the target source and, when available, the matching `boot.img`
  disassembly before claiming a CVE applies. SPL and build dates are not proof.
- A kernel panic/reboot is a failed run, not a result. Recover, verify
  `Enforcing` and `sys.boot_completed`, then re-run only with a changed
  hypothesis.

## Layout

```text
research/<cve>/       source, harnesses, notes, run logs
profiles/oneplus7p/   symbol/struct constants and profile-generation notes
tooling/              image/OTA/kallsyms/BTF helpers
scripts/device/       device-side helpers
docs/                 design, porting checklist, report
evidence/             selected logs quoted by notes
artifacts/            git-ignored: OTA, boot/vmlinux, built ELFs
references/           git-ignored: cloned upstream/PoC repos and source snapshots
```

Build and run the current reachability harness:

```sh
cd research/cve-2026-43499
./build-reach.sh
adb -s 82c9e320 push build/ghostlock-reach /data/local/tmp/ghostlock-reach
adb -s 82c9e320 shell 'chmod 755 /data/local/tmp/ghostlock-reach && /data/local/tmp/ghostlock-reach --dry-run'
```

`--probe` is a single, optional post-timeout `FUTEX_LOCK_PI` and may panic.
Use it only with the stated worst case and be ready to reboot.

## Rules for this project

- Write notes as findings, not narratives: claim, source, command, observed
  output, uncertainty.
- Keep `references/` as a reference only. When adapting code, record the
  upstream path and the delta in `research/<cve>/`.
- Prefer the official OnePlus source and the exact OTA over forum snippets.
- Do not add LSPrivilege files, profiles, or commits here. Integration is a
  separate later step.
- Before marking a run as evidence, save the raw output under `evidence/` and
  quote the exact command in the note.

## Current blockers

1. OTA and `boot.img` are extracted (`artifacts/`, git-ignored); the `Image`
   banner matches the device and `remove_waiter` is confirmed current-based.
2. pselect cannot reach the waiter on this build (`stack_fds` at `E-0x210`,
   waiter at `E-0x190`, task word 22). Use the sigreturn vehicle:
   `vregs` at `E-0x290`, `SIGRETURN_WAITER_OFF=0x100`.
3. 4.14 uses the compact `rt_mutex_waiter` layout and an old `task_struct`;
   the public 6.x/5.x offset tables cannot be reused blindly.
4. `CONFIG_DEBUG_INFO=y` does not imply BTF; derive struct offsets from the
   matching image/source and verify with disassembly.
5. The fake-waiter write bridge (fake lock page, rb-tree unlink target, and
   the remaining 4.14 task/cred/fops offsets) is not implemented yet.

## 执行规程

1. 禁止经常汇报进度 只允许汇报重大突破和发现
2. 禁止非必须需要用户配合操作/决策事件的情况下停止和暂停工作
3. 工作重点不止是整合现有PoC和CVE相关项目 主要是在设备上跑通利用链并提权Root
4. 你应该自己根据情况组织策略进行测试 已知信息 结论 研究进度要落盘记录