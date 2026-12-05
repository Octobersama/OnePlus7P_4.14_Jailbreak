# GhostLock 4.14 blockers

Current route: CVE-2026-43499 proxy-lock rollback on OnePlus 7 Pro 4.14.190.

## Confirmed

- `FUTEX_CMP_REQUEUE_PI` with the three-futex cycle returns `EDEADLK`.
- `reach.c` proves the rollback `remove_waiter()` path is reachable.
- Exact-image frame arithmetic says the futex waiter is at `E-0x190` and the
  sigreturn fpsimd copy starts at `E-0x290`, so the waiter is at vregs+0x100.

## Runtime failure

Signalling before `CMP_REQUEUE_PI`:
- keeps the waiter blocked, but the restarted futex reinitializes the waiter
  slot and the fake sigreturn payload is gone before rollback.

Signalling after `CMP_REQUEUE_PI`:
- the signal wakes the waiter; the rollback leaves the stale pointer, but the
  waiter has left the futex wait, so `sched_setattr` cannot consume it.

Sweeps of `LSPRIV_SIG_OFF` (0x00..0x140, 8-byte aligned near 0x100) never
change `/proc/self/comm`. The CFI route also fails at:

```text
cfi step4 rb=0
```

## Required next design

The fake waiter must be installed while W is blocked on `f_pi_target` and then
a rollback must be forced **without waking W**. A single CMP_REQUEUE_PI cannot
do both on this kernel. The likely design is a second requeue/deadlock race
against the same waiter while the first wait is still active, or a different
overlay vehicle that writes W's kernel stack without delivering a signal to W.

## 2026-12-04 latest isolation

- fake_lock moved to `empty_zero_page` (`0x25b1000` image offset); device
  still reboots in the PI path.
- fake_task is the payload-page fake task; `FAKE_TASK_PI_BLOCKED_ON_OFF`
  now points to `fake_w0`.
- owner-unlock-only route (consumer disabled) also reboots after
  `owner signal ret=0`.
- `perf_find_task` returns the KernelSnitch `mm_struct`-adjacent candidate
  (`...e080`), not a distinct waiter `task_struct`; direct cred writes via
  that address are invalid.
- `init_thread_union + 0x100` was also tried as fake lock; same reboot,
  so the fault is not limited to the lock page.
- No `uid=0`; `/data/local/modprobe` cannot be created by shell
  (`Permission denied`).

## 2026-12-04 栈覆盖结论（替代此前 pselect 路线）

详细推导见 `research/STACK_OVERLAY_ANALYSIS.md`。要点：

- 失效 waiter 固定在入口栈顶 `E-0x190`（do_futex 精确偏移，已用 vmlinux 反汇编核对）。
- `pselect6` 的 `stack_fds` 在 `E-0x210`，waiter 起点是用户 fd_set 的第 16 个 word；
  `select` 是第 12 个。`core_sys_select` 在 `n>320` 时改用 `kvmalloc`。
  因此：
  - 此前 `NFDS=640` 的所有 shift 扫描都在堆上，**与内核栈无重叠**，必然无写入；
  - `NFDS≤320` 时 waiter 也落在 result bitmap（内核清零）或最多只有 tree_entry 的 3 个 word，
    `task/lock/prio` 不在用户可控区 → 链路必然空指针。
  **pselect/select 路线废弃，不再扫 shift。**
- `sigreturn` 路线几何正确：vregs 拷贝覆盖 `E-0x290..E-0x90`，waiter 在 vregs+0x100。
- 写原语 = `*(tree_left) = tree_parent`（4.14 rb_erase only-left-child case）。
  第一发只能打 CFI（value=fake_fops 非 0，root 不被破坏）；直接写 0
  （selinux_state）会把 `root->rb_node` 改成目标并在 enqueue 时回写，不可用。
- 窗口保持：rt_sigreturn 返回后不要进入 `pause/read/nanosleep` 等深栈 syscall；
  W 用户态自旋 + consumer 连续 `sched_setattr(W)`。
