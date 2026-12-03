# OnePlus 7 Pro (4.14.190) target constants

Everything here is measured from the exact matching OTA `boot` image, not copied
from another OnePlus device. The image is git-ignored under `artifacts/`.

## Identity

```text
uname -r: 4.14.190-perf+
fingerprint: OnePlus/OnePlus7Pro/OnePlus7Pro:11/RKQ1.201022.002/2206171030:user/release-keys
build: OnePlus7ProOxygen_21.P.45_GLO_0450_2206171138
```

## Image symbols (link-time, `_text = 0xffffff8008080000`)

```text
_text                         0xffffff8008080000
_stext                        0xffffff8008080800
remove_waiter                 0xffffff8008141890
rt_mutex_start_proxy_lock     0xffffff8008141800
rt_mutex_adjust_prio_chain    0xffffff8008140868
futex_requeue                 0xffffff800817e978
do_futex                      0xffffff800817c3e0
sys_futex                     0xffffff80081804c8
core_sys_select               0xffffff80082a7b68
sys_pselect6                  0xffffff80082a8728
sys_rt_sigreturn              0xffffff800808a1b0
fpsimd_update_current_state   0xffffff8008085860
init_task                     0xffffff800a41d080
init_cred                     0xffffff800a42e920
selinux_state                 0xffffff800a67ab20
system_unbound_wq             0xffffff800a40e108
```

These are **link addresses**, not runtime addresses. Add the per-boot KASLR
slide at runtime.

## Measured layouts

`rt_mutex_waiter` (compact, `CONFIG_DEBUG_RT_MUTEXES` off):

```text
+0x00  tree_entry.__rb_parent_color
+0x08  tree_entry.rb_right
+0x10  tree_entry.rb_left
+0x18  pi_tree_entry.__rb_parent_color
+0x20  pi_tree_entry.rb_right
+0x28  pi_tree_entry.rb_left
+0x30  task
+0x38  lock
+0x40  prio
+0x48  deadline
size   0x50
```

`remove_waiter` disassembly gives `task_struct`:

```text
+0x8e4  pi_lock
+0x8f8  pi_waiters.rb_root
+0x910  pi_blocked_on
```

## Stack geometry

Both paths start at the same syscall stack top `E`.

```text
sys_futex (0x70) -> do_futex (0x1f0); rt_waiter = x29 - 0xc0
  waiter = E - 0x190

sys_pselect6 (0xa0) -> core_sys_select (0x1c0); stack_fds = sp + 0x50
  stack_fds = E - 0x210
  user-controlled fd_set region ends at E - 0x198
  -> pselect cannot reach the waiter (task word 22)

sys_rt_sigreturn: stp [sp,#-0x60]! then sub sp,#0x270; vregs = sp + 0x40
  vregs = E - 0x290
  SIGRETURN_WAITER_OFF = 0x100
  task offset in vregs = 0x130
  lock offset in vregs = 0x138
  complete waiter ends at vregs + 0x150 < 0x200
```

## Next constants to measure

Before a full target/profile exists, the fake-waiter write bridge needs:

- `task_struct`: `usage`, `prio`, `normal_prio`, `sched_task_group`,
  `real_cred`, `cred`, `comm`, `tasks`, `seccomp`, `mm`
- `cred`: `usage`, `uid/gid`, `securebits`, `cap_*`, `security`
- `file_operations`: 4.14 layout, no `fop_flags` / `iterate_shared`
- `pipe_inode_info` / `pipe_buffer` if the public pipe-physrw path is used
- `struct page` / slab geometry for the fake-lock page spray
- `init_user_ns`, `init_ucounts`, `init_groups`, `root_user` if the
  98260-style credential route is used instead

Do not write these into a profile until each is checked against the image or
the running build.
