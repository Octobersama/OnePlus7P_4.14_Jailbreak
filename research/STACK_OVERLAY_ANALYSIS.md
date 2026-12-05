# 4.14.190 GhostLock 栈覆盖车辆分析

目标设备：OnePlus 7 Pro (GM1910)，`4.14.190-perf+`，`artifacts/bootdump/vmlinux.elf`。

本文记录 2026-12-04 对两条栈覆盖路线的结论：**pselect/select 路线在本内核上不可行**，
**sigreturn 路线几何上完全匹配**。所有数字来自对设备自身内核 image 的反汇编，不是猜测。

## 1. 失效 waiter 的绝对位置

三 futex 死锁 + `FUTEX_CMP_REQUEUE_PI` 返回 `EDEADLK` 后，`remove_waiter()` 清错了
`current->pi_blocked_on`，被阻塞任务 W 的 `pi_blocked_on` 仍指向它自己的
`rt_mutex_waiter`（在 W 的内核栈上）。之后 W 返回用户态再发起任何系统调用，该内核栈槽位
会被新 syscall 的栈帧复用。设 W 的 syscall 入口栈顶为 `E`（同一线程固定）：

```
sys_futex frame         = 0x70
do_futex frame          = 0x1f0        (sub sp, sp, #0x1f0)
do_futex x29            = sp + 0x190
rt_waiter               = x29 - 0xc0 = do_futex_sp + 0xd0
                        = E - 0x70 - 0x1f0 + 0xd0
                        = E - 0x190
```

反汇编证据（`llvm-objdump -d`）：

```
ffffff800817c3e0 <do_futex>:
  d107c3ff  sub  sp, sp, #0x1f0
  910643fd  add  x29, sp, #0x190
ffffff800817d6c0:  sub x0, x29, #0xc0      ; &rt_waiter
ffffff800817d6c8:  bl  rt_mutex_init_waiter
ffffff800817d6e8:  add x3, sp, #0x58       ; &q
```

即：**W 的 fake waiter 槽位固定在 `E-0x190`**。

## 2. pselect/select：不可行（几何上装不下）

### 2.1 内核源码约束

`core_sys_select()` 用 6 个 bitmap（in/out/ex + res_in/res_out/res_ex）：

```c
size = FDS_BYTES(n);
bits = stack_fds;                       /* stack_fds 在 syscall 栈帧内 */
if (size > sizeof(stack_fds) / 6)       /* 256/6 = 42 */
        bits = kvmalloc(6 * size);      /* 堆！与内核栈 waiter 无任何重叠 */
fds.in = bits; fds.out = bits+size; fds.ex = bits+2*size;
fds.res_in = bits+3*size; ...           /* zero_fd_set 清零 */
```

反汇编确认阈值判断为 `min(n,max_fds)+0x3f < 0x180`，即 **n ≤ 320 走栈，n ≥ 321 走 kvmalloc**。

### 2.2 各 syscall 的栈帧

| syscall | 入口帧 | 缓冲基址（相对 E） | waiter 落在用户区第几个 word |
|---|---|---|---|
| `select` | `sys_select` 0x80 + `core_sys_select` 0x1c0，`stack_fds=sp+0x50` | `E-0x1f0` | (0x1f0-0x190)/8 = **12** |
| `pselect6` | `sys_pselect6` 0xa0 + `core_sys_select` 0x1c0，`stack_fds=sp+0x50` | `E-0x210` | (0x210-0x190)/8 = **16** |
| `rt_sigreturn` | `stp [sp,#-0x60]!` + `sub 0x270` = 0x2d0，copy dest `sp+0x40` | vregs = `E-0x290` | (0x290-0x190)/8 = **0x100 字节偏移** |

反汇编证据：

```
ffffff80082a8570 <sys_select>:       sub sp, sp, #0x80
ffffff80082a7b68 <core_sys_select>:  sub sp, sp, #0x1c0
                                     add  x21, sp, #0x50   ; stack_fds
ffffff80082a8728 <sys_pselect6>:     sub sp, sp, #0xa0
ffffff800808a1b0 <sys_rt_sigreturn>: stp x29,x30,[sp,#-0x60]!
                                     sub sp, sp, #0x270
ffffff800808b448: add x0, sp, #0x40   ; copy_from_user 目的
ffffff800808b450: mov w2, #0x200      ; vregs 512 字节
```

### 2.3 为什么必然无效

n ≤ 320 时用户可控区只有前 3 个 set（15 word），其余 3 个 set 是内核清零的 result 区
（word 15..29）。waiter 起点在第 12（select）或 16（pselect6）个 word：

- pselect6：waiter 起于 word 16，**完全落在 res_in 区**，用户数据根本不参与；
- select：waiter word 0..2 落在 ex[2..4]（可控），但 word 3..9（pi_tree_entry / task /
  lock / prio）落在 res_in/res_out，被 `zero_fd_set` 清零 → `waiter->lock = NULL`，
  `rt_mutex_adjust_prio_chain` 里 `raw_spin_trylock(&lock->wait_lock)` 直接空指针。

n ≥ 321（含此前使用的 640）时走 `kvmalloc`，fd_set 拷贝到堆，**与内核栈无重叠**。
因此此前所有的 `LSPRIV_PSHIFT=14/15/16/17` 扫描都是 guaranteed no-op：
`pselect returned ... calls>0` 只说明 consumer 线程的 `sched_setattr` 返回 0，
并不代表 fake waiter 被消费。**pselect 路线可以正式废弃。**

## 3. sigreturn：几何完全匹配

`sys_rt_sigreturn` 的 `__arch_copy_from_user(sp+0x40, vregs, 0x200)` 写入
`[E-0x290, E-0x90)`；waiter 在 `E-0x190`，即 fake waiter 从 vregs 的
**第 0x100 字节**开始，有 0x100 字节可用（足够 0x50 的 4.14 waiter）。
signal handler 只要改写 `ucontext` 里的 fpsimd vregs，handler 返回时 libc restorer
触发 `rt_sigreturn`，内核就把 payload 拷到 waiter 槽位。

### 3.1 写原语（4.14 rbtree_case）

参考实现 `references/pixel-ksu-root/cves/lib/rtmutex/fake_waiter.h`：
写目标放 `tree_left/pi_left`，写值放 `tree_parent/pi_parent`。对应 4.14
`rt_mutex_adjust_prio_chain` [7] 的 `rt_mutex_dequeue(lock, waiter)` →
`rb_erase_cached(&waiter->tree_entry)`：

```
child = tree_right = 0, tmp = tree_left = target      (case: only left child)
pc = tree_parent = value                              (低 2 位是颜色位)
WRITE_ONCE(tmp->__rb_parent_color, pc)   ⇒  *(target) = value
__rb_change_child(node, tmp, parent=value, root)
```

- `value` 非 0 时（CFI 阶段：value = fake_fops，指向 payload 页）：
  `__rb_change_child` 把 `target` 写到 `fake_fops+8`，即 file_operations.llseek 槽
  （4.14 owner 在 0x00、llseek 0x08、read 0x10、write 0x18），**root 不受影响**；
  llseek 后面由 `repair_fake_fops_llseek()` 修回。
  随后 `rt_mutex_enqueue()` 仍以原 root（fake_w0）插入，链路安全。
- `value = 0` 时（直接写 selinux_state）：parent=NULL，`root->rb_node` 被改成 target，
  紧接着的 enqueue 会把 target 当 rb_node 遍历并往 `*(target)` 写回 waiter 指针，
  **不安全**。所以第一发必须打 CFI（`ashmem_misc_fops = fake_fops`），
  拿到内核任意读写后再写 selinux/cred。

### 3.2 链路其余字段要求

- `waiter->prio = 130`，consumer 把 W `nice=19`（prio 139）→ `rt_mutex_waiter_equal`
  不相等，链路才会继续。
- `waiter->task = fake_task`（payload 页），`waiter->lock = fake_lock`。
- `fake_lock`: `wait_lock=0`，`waiters.rb_node = waiters.rb_leftmost = fake_w0`，
  `owner = fake_task|1`。`rt_mutex_top_waiter` 的 `BUG_ON(w->lock != lock)` 要求
  `fake_w0->lock == fake_lock`。
- `fake_w0`: tree 1/0/0，prio 与 waiter 同/更低即可（插入后左端仍是 fake_w0），
  `pi_tree` 填同样的写形状以防 [11] 走到 `dequeue_pi`。
- `fake_task`: usage 大值、pi_lock=0、pi_waiters 空、pi_blocked_on=0。
- [12] `next_lock = fake_task->pi_blocked_on = 0` → 链路正常退出。

## 4. 覆盖存活窗口

- `rt_sigreturn` 返回用户态后，`[E-0x290,E-0x90)` 的拷贝内容仍在栈上；
  W 之后若只做浅 syscall（`getpid` 等）或纯用户态自旋，payload 不会被覆盖。
- **禁止**在覆盖后进入会走 `schedule()` 的深栈 syscall（pause/read/nanosleep）：
  `__schedule` 及其调用链可能写穿 `E-0x190`。
- 正确顺序：futex 返回（EINTR/ETIMEDOUT，`pi_blocked_on` 已脏）→
  `tgkill` 自身触发 handler → restorer `rt_sigreturn` 覆盖 → 立即 arming consumer
  （`punch_consume_go`）→ W 用户态自旋，consumer 连续 `sched_setattr(W)`。
- 不用 `SA_RESTART`：`SA_RESTART` 会让 futex 在 rt_sigreturn 后自动重启，
  `rt_mutex_init_waiter` 会销毁覆盖内容。

## 5. 结论与下一步

1. 废弃 pselect/select 覆盖（nfds、shift 都不再扫）。
2. 写原语第一发改为 CFI：`target = data_addr(ASHMEM_MISC_FOPS)`，`value = fake_fops`；
   `cred_write_active = 0`，由恢复出的任意读写再改 selinux/cred。
3. W 侧：`sigreturn_arm()` 使用新形状 → futex → `do_sigreturn_fake_lock_route()`
   （tgkill → handler memcpy → rt_sigreturn → 自旋），consumer 延迟置 0 连续打。
4. 验证 oracle：`configfs_read_once(fd, data_addr(ASHMEM_MISC_FOPS)) == fake_fops`
   （即 `try_cfi_stage` 的 step4 不再返回 rb=0）。

## 6. 复现命令

```sh
OBJ=$ANDROID_NDK/toolchains/llvm/prebuilt/windows-x86_64/bin/llvm-objdump.exe
"$OBJ" -d --start-address=0xffffff800817c3e0 --stop-address=0xffffff800817d720 \
  artifacts/bootdump/vmlinux.elf          # do_futex waiter 偏移
"$OBJ" -d --start-address=0xffffff80082a7b68 --stop-address=0xffffff80082a7c60 \
  artifacts/bootdump/vmlinux.elf          # stack_fds/阈值
"$OBJ" -d --start-address=0xffffff800808a1b0 --stop-address=0xffffff800808b460 \
  artifacts/bootdump/vmlinux.elf          # sigreturn 帧与 copy 目的
```
