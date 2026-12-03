# CVE-2026-43499 → OnePlus 7 Pro porting checklist

Status: **P0/P1 complete; P2 in progress**.

## P0 — identify the build

- [x] Device: GM1910 / OnePlus7Pro, Android 11, 4.14.190-perf+.
- [x] Exact OTA: `OnePlus7ProOxygen_21.P.45_OTA_0450_all_2206171138_fa345ce5f997412d.zip`.
- [x] Download and verify SHA-256; extract `payload.bin` → `boot` → `Image`.
- [x] `linux_banner` matches device; `remove_waiter` disassembly confirms
      `mrs sp_el0` and a store to `current+0x910`.

Evidence: `evidence/static-image-sha256.txt`, `evidence/static-disasm.txt`.

## P1 — prove reachability

- [x] Three-thread futex cycle; `FUTEX_CMP_REQUEUE_PI` returns `EDEADLK`.
- [x] Preserve raw log under `evidence/`.
- [x] Confirm device returns to `Enforcing` and clean `/data/local/tmp`.

Evidence: `evidence/reach-dryrun-*.log`, `evidence/reach-probe-*.log`.

## P2 — reclaim the waiter

- [x] Measure pselect: not usable (`stack_fds` at `E-0x210`, waiter at
      `E-0x190`).
- [x] Measure sigreturn: usable, `SIGRETURN_WAITER_OFF=0x100`.
- [ ] Replace the fake waiter beyond the zeroed probe with the full bridge
      (`tree_parent/right/left`, `pi_*`, `task`, `lock`). **Draft done** in
      `research/cve-2026-43499/attempt/exploit/src/sigreturn.c`; runtime still
      blocked on KASLR.
- [ ] Trigger the PI walk from a thread that reads `W->pi_blocked_on` while
      the sigreturn copy is still on W's stack; use `sched_setattr`/`FUTEX_LOCK_PI`
      and verify with a named oracle, not just "no panic".

## P3 — write primitive

- [ ] Reclaim a kernel page with the fake `rt_mutex` / `file_operations`
      objects (socket spray or the public page-spray path). The copied OPPO
      exploit has this stage; KASLR leak currently fails before it.
- [ ] Turn the rb-tree unlink into one controlled 8-byte write.
- [ ] Prove read-back on a harmless target before touching SELinux.

## P4 — root and KernelSU

- [ ] Single-byte `selinux_state.enforcing` write (preserve `initialized`).
- [ ] `cred` replacement or equivalent root identity.
- [ ] `ksud late-load` with a 4.14-compatible `kernelsu.ko` / KMI.
- [ ] `su -c id` → `uid=0`, context as expected; reboot restores stock state.
- [ ] Clean `/data/local/tmp`; record `Enforcing` and `sys.boot_completed`.

## Reference deltas

- `JoinChang/ghostlock-oneplus` is the closest compact-waiter implementation,
  but its route is pselect. Reuse its page/root scaffolding only after the
  4.14 offsets are derived.
- `jingmatrix/pixel-ksu-root` supplies the sigreturn vehicle and the
  `_sigreturn_delta` derivation. Its target set starts at qgki-5.4; 4.14 needs
  a new target, not a copied offset table.
- `guysrd.github.io/rtmutex` is the clearest explanation of the stack UAF and
  the `pi_blocked_on->lock` read; it reports no code execution.
