# OnePlus 7 Pro 4.14 temporary root research status

Device: GM1910, adb 82c9e320, Linux 4.14.190-perf+, Android 11,
security patch 2022-06-01, SELinux Enforcing, bootloader locked.

## Confirmed constraints

- `uid=2000(shell)`, `CapEff=0`.
- user namespaces disabled (`unshare -Ur id` -> EINVAL).
- no `/system/bin/su`.
- `/dev/snd/seq` absent, so CVE-2023-0266 ALSA path unavailable.
- `/proc/sys/kernel/unprivileged_bpf_disabled` not readable; eBPF LPE not assumed.
- perf software sampling works, including mmap leak and sigreturn stack samples.

## CVE-2022-20421 (BadSpin) 4.14 port

Static offsets used:

- `binder_proc.inner_lock = 544` (fd 68)
- `fs_fdt = 32`
- `f_op_flush = 0x68`

Working:

- static offset path skips failed runtime detection;
- UAF trigger mode 3 reaches `Shaping physical memory`;
- `NR_OBJECTS_FILP=32`, `NR_PTMXS=4000`;
- dup processes are forked before the ptmx spray and receive only 10 fds, so
  the first `dup2(..., 68)` expands fdtable to 128 entries (kmalloc-1k).

Latest experiment:

- pinned dup processes to CPU 4 (same CPU as timer/C release) instead of CPU 0;
- waited for `sync_var_c_died` plus 100 ms before all dup2 calls;
- fixed `triage_data.dup_index` to `i - 1` so the last duplicated fd is
  identified instead of the next, nonexistent seek value.

Result after fix:

```text
[x] Shaping physical memory
..................................................
[x] Failed.
```

All 50 dup processes report `our_file_default`: fd 68 is still a normal file
descriptor, not the corrupted ptmx file. The freed `binder_proc` page is not
being reused by the fdtable allocation, or the ptmx spray does not occupy that
page.

Earlier with the wrong triage index all processes reported `!`
(`triage_result_our_file` -> graveyard), which was a false signal caused by
the off-by-one seek check, not by memory corruption.

## Files changed in this batch

- `research/badspin/src/exploit.c`
  - dup pin CPU 4
  - wait for C death + 100 ms
  - full dup2 sequence
  - `data.dup_index = i - 1`

## Additional leads tried

- Qualcomm kgsl CVE-2020-11239 public LPE (Samsung A71 4.14 port) builds and
  starts on the OnePlus 7 Pro, but its first `IOCTL_KGSL_DEVICE_GETPROPERTY`
  fails with EPERM from the shell domain. The known exploit is for a 2020 bug
  and the June 2022 vendor build is expected to include that fix.
- CVE-2020-0041 public Xperia 4.14.190 LPE is structurally interesting, but
  also pre-dates the June 2022 patch level.
- Spreading the 50 dup processes over CPUs 0-7 did not produce a corrupted
  ptmx; that run also stalled in the timer stage, so the stable configuration
  remains all dup processes on CPU 0.
- `/proc/self/status` instrumentation confirmed every dup process has
  `FDSize=64` before `dup2`, so the first `dup2(..., 68)` really does expand
  the fdtable to 128 entries (the intended kmalloc-1k allocation).
- Increasing the post-C-death wait from 100 ms to 2 s made the run stall in
  `Waiting for timer threads`; reverted to 100 ms.
- Re-checked CVE-2023-20938 against the actual stable source: Linux v4.14.190
  already contains `IS_ALIGNED(tr->offsets_size, sizeof(binder_size_t))` in
  `binder_transaction`, so the 7-byte offsets UAF is not reachable. The 5.10
  PoC cannot be ported to this 4.14 tree.
- Restored the upstream BadSpin race (dup2 immediately at `lc_start_dup`,
  break on `sync_var_c_died`) to test whether waiting for C death had closed
  the UAF window. The run then stalled in `Trigger vulnerability` and never
  reached shaping; reverted to the 100 ms post-death wait, which reliably
  reaches shaping but does not corrupt fd 68. The timing tension remains: the
  fdtable allocation has to race the spinlock unlock, but 4.14's deferred
  binder release needs enough time to free `binder_proc` first.

- CVE-2022-1729 (perf_event_open race) affects the 4.14 range and unprivileged
  perf is available on this device, but only a race trigger is public
  (`purseclab/kernelcveanalysis`), not a working LPE. The trigger alone gives
  no kernel read/write primitive.

Device boot state after cleanup: `sys.boot_completed=1`, `Enforcing`.

## Current blocker

Need to make the kmalloc-1k fdtable array reuse the exact freed binder_proc
slot. Next checks: 4.14 `alloc_fdtable` allocation order/size on this kernel,
SLUB per-CPU partial behavior, and whether the binder_proc release is actually
deferred beyond the 100 ms wait.

No root obtained.

## 2026-12-04
- GhostLock fake waiter still panics in PI adjust/unlock; no controlled write.
- `empty_zero_page` fake lock, fake task `pi_blocked_on`, owner-unlock-only
  all tested; no root.
- Device recovered: `sys.boot_completed=1`, `Enforcing`, `uid=2000`.
- BadSpin: all trigger/dup processes pinned to CPU0; still reaches
  `Shaping physical memory` then `Failed.` No corrupted fd/triage hit.
- CVE-2020-0041 GM1910 target: `/dev/hwbinder` hangs in binder realloc;
  `/dev/binder` segfaults. No arbitrary read/write.
- BadSpin fast dup (NR_DUP_PROCS=200, 1ms): UAF triggers, shaping reaches
  `Failed.` No corrupted fd. `binder_proc.inner_lock=0x220` confirmed via
  `binder_ioctl` disassembly (`outer_lock=0x228`).
- Preserving the real waiter `task`/`lock` (partial 0x30-byte sigreturn
  overlay) eliminated the consumer panic in one run, but owner unlock still
  reboots. The remaining fault is the rb-tree erase layout on the real
  `f_pi_target` tree, not the fake task/lock page.
- SIGUSR2 owner-interrupt handler added; owner unlock still panics.
- Ported Nothing3 CVE-2026-98260 timer exploit skeleton to
  `research/cve-2026-98260/timer.c` with 4.14 symbols:
  do_timer_create site 0x8172e5c (low21 0x172e5c), copy_process site
  0x80bb0b4, timer object 0xf0, task_struct 0x1280, cred 0xc0.
- Blocked before leak: Android 11 shell cannot read tracepoint `id`, cannot
  write `events/kmem/*/enable` or `trigger` (SELinux debugfs_tracing), so the
  Nothing3 ftrace leak channel is unavailable. `trace_pipe_raw` opens but
  yields no data.
- CVE-2026-98260: tracefs metadata (`events/*/id`, `format`, `enable`,
  `trigger`) is denied to the shell domain; only `trace_pipe_raw` opens.
- A perf tracepoint-ID bruteforce (`perf_ids 64`) blocks inside
  perf_event_open; no IDs obtained. The ftrace/perf discovery step remains
  unavailable.
- Imported public GhostLock OnePlus ports into references/.
- Rebuilt the 4.14 waiter payload using the public layout:
  tree_entry=1/0/0, pi_tree_entry=target-8/value/0, fake lock waiters→fake_w0,
  fake task pi_waiters empty/pi_blocked_on=0.
- Pre-overlay-before-requeue test (SA_RESTART) reached EDEADLK and timed out
  without panic, but selinux_state was unchanged; no controlled write yet.

## 2026-12-04（栈覆盖路线判定）
- 用设备自身 `artifacts/bootdump/vmlinux.elf` 反汇编精确算了内核栈帧：
  - 失效 waiter 固定在 `E-0x190`（`sys_futex 0x70 + do_futex 0x1f0`，`rt_waiter = x29-0xc0`）。
    `rt_mutex_init_waiter` 调用点见 `do_futex+0x12e0`。
  - `pselect6` 的 `stack_fds = E-0x210`，waiter 起点 = 用户区第 **16** 个 word；
    `select` 是第 **12** 个 word。
  - `core_sys_select` 栈阈值：`n ≤ 320` 才用栈，`n ≥ 321` 走 `kvmalloc`。
    `NFDS=640`（此前后期配置）→ fd_set 在堆上，**与 waiter 零重叠**，
    所以 `LSPRIV_PSHIFT=14/15/16/17` 全部是 guaranteed no-op；
    `pselect returned ... calls>0` 只证明 consumer 的 `sched_setattr` 返回 0。
  - 即使 `NFDS≤320`：pselect6 的 waiter 全在 res_in（内核清零）；select 只有 word 0..2
    落在 ex[]，word 3..9（pi_tree/task/lock/prio）落在清零的 result 区 → lock=NULL。
  **结论：pselect/select 覆盖路线在本内核几何上不可行，正式废弃。**
- `sys_rt_sigreturn`：`stp [sp,#-0x60]!` + `sub 0x270`，copy dest `sp+0x40`，
  即 vregs 写到 `E-0x290`，长度 0x200；waiter 在 vregs 的 **0x100 字节**，完全覆盖。
- 写原语确认（4.14 rb_erase case）：`*(tree_left) = tree_parent`。
  - `value != 0`（CFI：`ashmem_misc_fops → fake_fops`）安全：`__rb_change_child`
    只会写 `fake_fops+8`（llseek 槽，之后 repair）；
  - `value == 0`（直接写 selinux_state）会让 `root->rb_node=target`，随后的
    `rt_mutex_enqueue` 往目标写回 waiter 指针，**不能用**。所以第一发必须打 CFI。
- 覆盖存活：rt_sigreturn 返回后 payload 留在内核栈；只要 W 不再进入深栈 syscall
  （`pause`/`read`/`nanosleep` 会走 `schedule()`），payload 就保持。
  计划顺序：futex 返回 → tgkill 自身 → handler 改 vregs → rt_sigreturn 覆盖 →
  arming consumer → W 用户态自旋；consumer 用 `sched_setattr(W)` 连续打（delay=0）。
- 新增文档 `research/STACK_OVERLAY_ANALYSIS.md`，含全部反汇编地址与复现命令。

## 2026-12-04（sigreturn 车辆与新证据）
- pstore 可按名读取（`ls` 被拒但 `cat /sys/fs/pstore/console-ramoops-0` 可用）。
  已归档 `evidence/ramoops-2041-badlock.txt`、`ramoops-2101.txt`、
  `ramoops-2109-retry.txt`、`ramoops-2120-pagefix.txt`、`ramoops-2124-anchor.txt`。
- 内核 backtrace 证实 consumer 路径：`SyS_sched_setattr → __sched_setscheduler →
  rt_mutex_adjust_pi → rt_mutex_adjust_prio_chain → _raw_spin_trylock`。
  BADLOCK（waiter->lock=0x41414141）panic 在 `_raw_spin_trylock`；
  waiter 地址 = `stack_top - 0x2d0`，与 `E-0x190` 推导完全一致（实测 x25）。
- fake lock 字段顺序已修正并核实：`wait_lock@0x00`、`waiters.rb_root@0x08`、
  `rb_leftmost@0x10`、`owner@0x18`（remove_waiter/adjust_chain 反汇编）。
  此前 util.c 把 root/leftmost/owner 写反。
- `sched_setattr` 在 policy+nice 都不变时会在 `rt_mutex_adjust_pi` 之前直接返回 0；
  consumer 必须每次改变 nice（本机 RLIMIT_NICE=40，可 1..19 循环）。
- 观察到链在 `rt_mutex_adjust_prio_chain+0x2e8`（`rt_mutex_top_waiter` 的
  `BUG_ON(w->lock != lock)`）崩溃：`fake_lock->waiters.rb_leftmost == 0`。
  说明 fake 页对应地址是零，页内结构没有落在链读到的地址上。
- skb 侧事实：`unix_stream_sendmsg` 把 64K send 拆成 0x8e80/0x7180 两个 skb；
  `data_len = align_down(size-0xe80, 4K)`，前 0xe80 字节在 linear head，
  其后 0x8000 字节进 frag。`alloc_skb_with_frags` 的 frag 是 **order-0 单页**
  （sock_alloc_send_pskb 传 max_page_order=0），所以 32K slab 的页序不保证。
- 已改为“每页复制一份 fake 结构”（同页内偏移 LOCK 0x4d0 / W0 0x500 /
  TASK 0x600 / FOPS 0x800），并尝试两种锚点：order-3 slab base 与
  leaked mm_struct 页。两者在 `+0x2e8` 仍读到 leftmost=0；
  一次崩溃的 `next_lock` 是 `0xffffff8008000000`（非 fake_lock），
  说明该次 consumer 读到的 waiter 槽已被覆盖或页未被回收。
- 目前 consumer 用 20 次、200µs 间隔重试（先证链可达），下一步要单发+自检。

## 2026-12-04（下一步实验清单）
1. 在 `prepare_skb_payload` 内自检 `skb_buf[0xe80+LOCK_OFF+0x10] == fake_w0`
   与 `skb_buf[0x9000+...]`，排除构造错误。
2. 单发 consumer + BADTOP：若页布局正确且链命中，应在 chain+0x2e8 panic；
   否则说明页没回收。
3. 页回收若失败，改用 leaked 页 + 更强的 pcp 塑形（pre/post 数量、
   `sendmsg` 次数）或改用 pipe 页作为 fake lock 载体（地址同样可 leak）。

## 2026-12-04（PAN 与 arm-fire 循环）
- **PAN 开启**：把 fake lock 指向用户态映射（同进程共享 mm）后，
  内核在 `_raw_spin_trylock` 读用户地址 `0x788e9ac080` 触发
  "unreadable memory"（FSC=15，权限故障）→ EL1 不能直接访问用户页。
  `evidence/ramoops-2137-userlock.txt`。用户态 fake 结构方案废弃。
- 新的 arm-fire 循环：W 每次 `tgkill→handler→rt_sigreturn` 重新覆盖 E-0x190，
  随后只让 consumer 做 **1 次** `sched_setattr`（nice 按 seq 变化），
  完成后 W 再下一轮。`punch_consume_done_seq` 做完成握手。
  4000 轮实测可完成（calls=4000 success=4000 completed=4000）。
- 该循环下 BADLOCK（waiter->lock=0x41414141）会 panic：
  链确实被消费。但同一构建下：
  - 一次 4000 轮 ashmem 目标运行：无 panic、`cfi step4 rb=0`；
  - 一次 bootid 目标运行：在 `chain+0x2e8`（leftmost=0）panic。
  说明 fake 页是否被 reclaim 存在 **按运行随机性**；
  未落地时就以 leftmost=0 崩掉。
- 0x41 填充实验：`prepare_skb_payload` 现在用 0x41 填满，
  结构每页复制；若页属于我们但切片映射错，leftmost 会是非零 0x41...；
  实际仍是 0 → 这些运行里页根本没被回收（或指向非本 payload 页）。
- consumer 的 nice 必须随 seq 变化（policy+nice 不变时 sched_setattr 在
  adjust_pi 前直接返回），已改为 `(seq % 19) + 1`。
- 结论：写原语本身在“页被回收”的运行里可能已生效；下一步用
  `/proc/sys/kernel/random/boot_id` 作为非破坏性 oracle 多轮复跑，
  确认 write 是否落地；同时排查 `try_cfi_stage` 的 configfs 读回偏移。

## 2026-12-04（新架构决策：栈驻留 fake 结构 + perf 泄漏栈地址）

> 已过时：fops 布局与读/写原语以下方 2026-12-05 节为准（open@0x60、
> read→configfs_read_file、write→configfs_write_bin_file）。本节保留为历史记录。

- 结论：skb 页回收在本机 **从未成功**（7+ 次启动里每次真正生效的 walk 都读到
  leftmost=0）。继续调 SLUB 收益低。
- 设计（待实现）：
  1. `select(320,...)` 在内核栈复制 3×40=120 字节 fd_set；用一个 **holder 线程**
     H 先非阻塞循环 select，用 perf(REGS_INTR, exclude_user=1) 采样到 IP 落在
     `core_sys_select` 自身代码区间，取 `stack_fds = sampled_sp + 0x50`。
     H 再用长 timeout + 不可读 pipe fd 阻塞在 select，fd_set 内容即 fops 表，
     地址稳定且已知。
     最小 fops 表（0x70 字节，落在 15 word 内）：owner@0=0、read@0x10=
     configfs_read_bin_file、write@0x18=configfs_write_bin_file、
     ioctl@0x48=ashmem_ioctl、open@0x68=ashmem_open。release@0x78 越界，
     拿到 R/W 后再用内核写把它补 0。
  2. waiter 的 0x200 字节 sigreturn vregs 同时承载 fake_lock（vregs+0x00）、
     W0（vregs+0x40）、waiter（vregs+0x100）。需要 W 的内核入口 SP E：
     perf 采样 W 循环调用 `sys_getpid`（无栈帧则 SP==E），由 IP 确认。
  3. 写原语：`*(ashmem_misc.fops) = H 的 stack_fds`（tree_parent=该地址，
     tree_left=&ashmem_misc.fops）。__rb_change_child 只会写 fops 表的 llseek
     槽（0x08，未使用）。
  4. 之后另一线程 open("/dev/ashmem") → fake fops → private_data 由
     ashmem_open 建立 → pread/pwrite 走 configfs → 任意内核 R/W。
  5. 已修 `configfs_read_once`：4.14 无 read_iter，必须填
     bin_buffer/bin_buffer_size/needs_read_fill=0（simple_read_from_buffer），
     旧 page/needs_read_fill 写法必然返回 0。
- 待办：实现 perf 采样泄漏 E 与 stack_fds；holder 线程；fops 表布局；
  与 write 原语对接；boot_id/CFI 验证。

## 2026-12-05：链路打通（uid=0）

### 结论
CVE-2026-43499（PI-futex proxy-lock rollback）+ signreturn vregs 覆盖 + holder
select 栈 fops 表，已在 OnePlus 7 Pro（4.14.190-perf+，SELinux Enforcing 启动）
上拿到 uid=0，root 子进程 `id` 输出：
`uid=0(root) gid=0(root) groups=0(root),1004(input),... context=u:r:shell:s0`。

### 关键事实
- holder 必须用 nfds=320 才会走 core_sys_select 的栈路径（640 走 kvmalloc，
  每次 select 返回即释放）。perf 采样 `get_fd_set` 的 x19（dst）或
  `do_select` 的 sp+0x3b0 定位 stack_fds；阻塞在 select(NULL) 并屏蔽全部信号，
  栈上表才不会被 IRQ/用户态间隙写脏。
- file_operations 布局（iterate_shared backport）：read@0x10、write@0x18、
  unlocked_ioctl@0x48、open@0x60、flush@0x68、release@0x70。misc_open 用
  0x60 调 open，且在调用前把 file->private_data 设为 miscdevice（不是 area）；
  ashmem_open 才把 private_data 换成 ashmem_area。
- 任意写：configfs_write_bin_file，private_data=ashmem_area，name blob 填
  bin_buffer@0x48/bin_buffer_size@0x50，无 dentry 依赖；用 boot_id 做 oracle
  验证（写入 16 字节 → /proc 显示对应 UUID）。
- 任意读：configfs_read_bin_file 在 misc 文件上必崩：vendor backport 在锁前
  无条件解引用 dentry->d_fsdata→[+0x58]。改指向 configfs_read_file，
  needs_read_fill=0 时直接 simple_read_from_buffer(buf,count,ppos,page@0x10,
  count@0x00)，name blob 设 page 即可任意读。
- ashmem_open 不清零 slab 对象，set_name 会因残留 area->vma（+0x120）返回
  EINVAL；需连续 open 挑选干净对象（失败的 fd 保持打开，避免复用脏对象）。
- root：从 init_task.tasks（TASK_TASKS_OFF 0x558）遍历到本 tgid，取
  task->cred（0x820），写 cred+4 起 32 字节为 0（uid..fsgid），并把
  permitted/effective/bset 五个 cap 槽填满；fork+execl 得到 root 子进程。
- 死路（已证实）：call_usermodehelper 被 CONFIG_STATIC_USERMODEHELPER 固定为
  空路径（call_usermodehelper_setup 忽略调用者 path，adrp+add rodata 空串），
  modprobe_path / core_pattern 永远无法执行 helper，permissive 也无效。
  security_hook_heads 在 __ro_after_init，写原语无法清空 hook 链。

### 复现
`make -C research/cve-2026-43499/attempt/exploit NDK=...`；
`adb push preload.so /data/local/tmp/`；`LD_PRELOAD=./preload.so id`。
日志 /data/local/tmp/log_*.txt 关键行：`cred ... uid=0 euid=0`、
`root child status=0 uid=0 euid=0`。

### SELinux：Enforcing 下同样成立
已移除 exploit 里对 `selinux_state.enforcing` 的置 0（以及 modprobe/core_pattern
相关死路代码）：整条链路（ashmem open/set_name、configfs R/W、cred 改写、root
子进程）在 SELinux Enforcing 下全部成功，结束后 `getenforce` 仍为 Enforcing。
`run-root.sh`（仓库根目录）封装了 adb 推包 → 运行 → 校验 `uid=0(root)` →
回滚清理的完整流程。

## 2026-12-05（后遗症修复：利用后系统级崩溃）

### 现象
利用跑完后大量应用崩溃：`CursorWindowAllocationException: Could not allocate
CursorWindow ... due to error -19`（Photos/YouTube/Messages/GMS 等），SELinux 仍
Enforcing；干净启动时 crash buffer 为 0，可复现。

### 根因（两个，均已修复）
1. **swap 窗口**：route 把 `ashmem_misc.fops` 换成 holder 表后要过数秒才还原，而
   表里 `.mmap` 槽为 0。窗口期内任何进程 `open("/dev/ashmem")` 后 `mmap` 都会得到
   `-ENODEV(-19)` → CursorWindow 分配失败 → 应用崩溃。
2. **boot_id 被写坏**：旧 write oracle 把 16 字节 marker 写进内核 boot_id 缓冲，
   `/proc/sys/kernel/random/boot_id` 变成垃圾且持续到重启；依赖 per-boot 名
   （如 `/dev/ashmem<boot_id>`）的组件失配。

### 修复
- holder fops 表补 `mmap@0x58=ashmem_mmap`、`release@0x70=ashmem_release`，
  窗口期内系统进程使用 ashmem 也保持正常。
- probe 改为**无全局副作用**：读 `ashmem_misc.fops` 应等于 holder 表地址（证明
  fake fd 可用）；随后立刻把真实 `ashmem_fops` 写回并读回校验（写+读一次完成），
  swap 窗口缩到毫秒级；不再触碰 boot_id。
- `LSPRIV_WTEST_BOOTID` 仅保留为手工诊断开关，runner 不再使用。

### 验证（修复后）
- boot_id 保持有效 UUID；`logcat -b crash` 0 条 FATAL；
- `/dev/ashmem<boot_id>` open+SET_SIZE+mmap 全部成功；Settings 正常启动；
- `uid=0 euid=0`、root 子进程、SELinux Enforcing 均不变。

## 2026-12-05（应用级临时 root 与读路径加速）

- **LSPRIV_TARGET_PID=<pid>**：cred 改写改为可指定目标进程（默认自身），配合
  **LSPRIV_PERMISSIVE=1** 把 selinux enforcing 置 0。用于给第三方应用（如
  MT 管理器 `bin.mt.plus`）做临时 root：启动应用 → 取其 pid → 以该 pid 跑
  exploit → `ps` 显示该进程 `USER root`、`/proc/<pid>/status Uid: 0 0 0 0`。
  应用重启即失去 root；reboot 恢复 Enforcing。
- **读路径加速**：`configfs_read_once` 的 name-blob 由“逐零字节 ioctl”改为快速
  路径：目标指针无 0 字节时只置零 needs_read_fill(0x40..0x43) 与 configfs
  mutex 的 owner/wait_lock(0x20..0x2b)——`__mutex_lock` 会把 0x0101… 填充当
  已加锁而 fault（ramoops-mt1.txt：`__mutex_lock+0xa8` @ `0x0101010101b0`），
  必须清零。约 17 次 ioctl/读，task 遍历从 ~14s 降到 ~2s。
- `try_cfi_stage` 成功时置 `cfi_stage_done=1` 并返回 1，不再打印
  `sigroute cfi failed step=90`。
- MT 管理器启动需 `pm enable bin.mt.plus`，并 `am start -n bin.mt.plus/.MainLightIcon`
  （`resolve-activity` 的默认组件）。

## 2026-12-05（KernelSU 交接与用户态 su 守护）

- **KernelSU 调研**：官方 v1.0+ 仅 GKI；本机非 GKI 4.14，需 KernelSU-Next
  `legacy` 手动 hook（`CONFIG_KSU=y` + 5 个文件）并编译内核刷 boot；
  LKM/运行期注入被 `MODULE_SIG_FORCE`/`MODVERSIONS`/无 `KPROBES` 排除。
  详见 `research/KERNELSU_PLAN.md`。用户选择暂不解锁，先做用户态 su 守护。
- **`su_daemon.c` 接入**：`LD_PRELOAD=preload.so ./su --daemon` 中 constructor
  在守护进程内完成利用并把自身 cred 改为 root；`main()` 双 fork + `setsid`
  脱离 adb，监听 `/data/local/tmp/temp_su.sock`；客户端 `su -c '<cmd>'`
  转发 cwd（`chdir`）与命令，stdio 走 socket。
- **关键修复**：`cred->securebits`（cred+36）默认 `0x2f`，含 `SECBIT_NOROOT`，
  root exec 后子进程不再获得 caps（`CapEff=0`），0771 的 `/data/local/tmp`
  上 `touch`/`bind` 全部 EACCES。利用中补写 `cred+36=0` 后
  `CapEff=ffffffffffffffff`。
- **死路**：把 `cred->security` 的 SID（blob+4）改为 1（kernel）会让进程立即
  死亡；同型实验期间还发生一次 `rt_mutex_adjust_prio_chain` panic 与一次
  `lpm_cpuidle_enter` 告警重启（证据 `evidence/ramoops-race-20261205.txt`）。
  不做 SID 改写，daemon 走 permissive。
- **实测**：`su -c 'pwd; id -u; touch t4'` → 保留客户端 cwd、`uid=0`、写入成功；
  `/data/system` 下写测试文件成功；daemon 以 permissive 运行，重启恢复
  Enforcing。
- **工具**：`run-root.sh`/`run-root.bat` 增加 `-d`；`make` 同时产出 `su`。

## 2026-12-05（Magisk 交接；KSU LKM 记为未来目标）

- **方向调整**：自实现的用户态 su 守护已移除（`su_daemon.c` 删除、`-d` 移除），
  改用 **Magisk 会话级 root**：`run-root -m`。
- **Magisk 机制**：`get_magisk_tmp()` 要求 `/debug_ramdisk/.magisk` 且
  `/proc/self/exe` 位于该 tmpfs。`scripts/device/magisk-setup.sh` 负责
  `mount -t tmpfs`、建 `.magisk/device`、复制二进制、`--daemon`；
  `magisk-seed.sh` 预置 `root_access=3` 与 `policies(uid=2000, policy=2,
  ALLOW)`（DENY=0 / QUERY=1 / ALLOW=2）。
- **实测**：`/debug_ramdisk/magisk -v` → `31.1:MAGISK:R`；`su -c id` →
  `uid=0(root)`；`ps` 可见 `magiskd`；客户端必须是同一 inode 的
  `/debug_ramdisk/magisk`（或 uid 0）。
- **securebits 结论保留**：`cred->securebits`（cred+36）默认 `0x2f` 含
  `SECBIT_NOROOT`，root exec 后子进程 `CapEff=0`、DAC 全 EACCES；
  利用中补写 0 后 `CapEff=ffffffffffffffff`，Magisk 的 `su` 依赖此修复。
- **未来目标（用户提出）**：自编译适配 4.14.190 的 KSU 驱动模块，运行期
  `insmod`（不刷 boot、会话级）。需处理：`sign_enforce`（可用 R/W 清零）、
  `MODVERSIONS` CRC（复现构建或 patch `check_version`）、无
  `KPROBES`/`FUNCTION_TRACER` 下的 hook（syscall 表 patch）与逐内核匹配。
  记录于 `research/KERNELSU_PLAN.md`，不做当前交付。

## 2026-12-05（Enforcing 目标与 SID 借用实验）

- 用户澄清：**重启清除 root 是预期设计**，不是缺陷；**root 完成后保持
  SELinux Enforcing 是目标之一**（root 过程中允许临时宽容）。
- 新增 `LSPRIV_SID_FROM_PID=<pid>`：root 阶段临时 permissive → 把该进程
  （实测 pid 1 / init）的 `task_security_struct` 的 `{osid,sid}` 复制到
  当前 cred 与 real_cred → 还原 fops → 写回 `enforcing=1`。
- 实测：`sid copy src=1 pair=1/69`、`sid copy cred=... w=8 r=8 osid=1
  sid=69`、`sid copy restore enforcing ret=1`；最终 Enforcing。
- **但** stock 策略下 init 域不允许 exec `/system/bin/sh`：
  `root child status=c800`（子进程 `_exit(200)`，exec 被拒）。因此单靠
  借 SID 得不到可用的 Enforcing root 会话。
- 下一步：`magiskpolicy --live`（旧版 Magisk 的策略加载）或 KSU 内核
  hook，才能让 root 域 exec shell 并在 Enforcing 下工作。

## 2026-12-05（Magisk 完整环境 + Enforcing）

- 目标：Magisk app 显示已安装、可管理 root 授权与模块；root 完成后
  保持 SELinux **Enforcing**。
- 关键发现与修复：
  - `--post-fs-data` 的 applet 注入（`inject_magisk_bins`）只在
    `bootloop<2` 时执行，否则 safe mode 跳过 `handle_modules()`；
    脚本在阶段前把 `bootloop` 重置为 0。
  - magiskd 的 `check-client` 要求客户端与 daemon 同一二进制 inode；
    magic mount 注入到 PATH 的 `su` 指向 tmpfs 的同一文件，app 才能用。
  - app 域要用 `/system/product/bin/su`，需要 magic mount 的
    `system_file`/`magisk_file` 标签（先用 bind 手工注入时标签是
    `shell_data_file`，需 chcon 修正）。
  - `magiskpolicy --live --magisk` 必须在 daemon 启动**前**加载，
    daemon 的 `setcon u:r:magisk:s0` 才会成功。
  - `env_check`（≥25210）要求 `preinit` 块设备；用 userdata 259:3 的
    主次设备号 `mknod` 补齐。
- 实测（冷启动 `run-root -m`）：`getenforce` = Enforcing；
  `magisk -v` = `31.1:MAGISK:R`；`su -c 'id -u'` = 0；magiskd 运行中；
  Magisk app UI 在手工流程下显示 `31.1 (31100)`（已安装；脚本流程
  待在解锁设备上确认）；`magisk --install-module`
  成功写入 `/data/adb/modules`。
- 会话级、重启清除仍按预期设计。

## 2026-12-05（模块页修复 + Zygisk 会话内启用）

- **模块页消失的根因**：`Tab.MODULES` 要求
  `Info.env.isActive && LocalModule.loaded()`，而 `loaded()` 只检查
  `/data/adb/modules` 是否存在。此前用 `--remove-modules` 测试时删掉了
  该目录，重建后模块页立即恢复（无需重启 daemon）。
- **Zygisk 机制**：走 ART **native bridge**（不是 ptrace）。
  步骤：DB `zygisk=1`、`bootloop=0` → `--post-fs-data`（magic-mount
  `/system/lib64/libzygisk.so`，即 magisk 二进制）→
  `resetprop ro.dalvik.vm.native.bridge libzygisk.so` → 重启 zygote。
- **实测**：app 主页显示 **Zygisk 启用**（`ZYGISK_ENABLED=1`）。
- 局限：prop 与 daemon 都是运行期状态，软重启/重启后消失；跨软重启需
  boot-patched Magisk 或 KSU 内核模块。脚本：
  `scripts/device/magisk-zygisk.sh`。

## 2026-12-05（Zygisk Next 会话内激活）

- 用户改用 **Zygisk Next**（`zygisksu` 1.5.3 + `zygisk_lsposed`），不要内置。
- 模块文件先落在 `/data/adb/modules_update`；in-session 移到
  `/data/adb/modules`，应用其 `sepolicy.rule`，执行 `post-fs-data.sh`
  （拉起 `zn-daemon`）与 `service.sh`，然后重启 zygote。
- 实测：出现 `zn-nsdaemon-zygote`、`zn-zygisk-companion64 zygisk_lsposed`，
  `/data/adb/zygisksu/modules_info` 列出 zygisk_lsposed → 注入成功。
- 注意：内置 Zygisk 关闭后 App 主页仍显示"Zygisk 禁用"，因为该指示读的是
  内置 Zygisk 的环境变量；Zygisk Next 不受影响。
- 脚本：`scripts/device/magisk-zygisknext.sh`；仍是会话级，软重启后需重新
  激活（`run-root -m` + 该脚本）。

## 2026-12-05（通用 Zygisk 激活 + -z）

- 新增通用脚本 `scripts/device/magisk-zygisk.sh`：**不碰 Magisk 的 Zygisk
  开关、不安装/卸载模块**，只做启动期本应发生的事：
  1) 应用 `/data/adb/modules/*/sepolicy.rule`；
  2) 重启 magiskd（boot stage 每个 daemon 只跑一次）；
  3) `--post-fs-data` / `--service`（执行模块脚本：Zygisk Next 拉起
     `zn-daemon`；内置 Zygisk 挂载 loader）；
  4) `--zygote-restart`（内置 Zygisk 设置 native bridge prop）；
  5) 只重启 zygote。
- `run-root -m -z` 端到端验证：Enforcing、`31.1:MAGISK:R`、`su`、以及
  `zn-daemon` + `zn-nsdaemon-zygote` + `zn-zygisk-companion{32,64}
  zygisk_lsposed`。
- 删除专用 `magisk-zygisknext.sh`，统一为通用脚本。
- LSPosed：模块已被 zn 加载（companions 可见），但 manager 在 zygote 重启后
  显示"未安装"——`lspd` 随旧 system_server 退出后新的未起，待解锁复查；
  若仍不行再查 system_server 内 LSPosedService 的加载与 sepolicy。

## 2026-12-05（通用 Zygisk：清理旧代 daemon；LSPosed 已验证）

- 通用脚本在重放 stage 前清理旧的 `zn-*` 进程，避免多代 daemon 并存；
  实测只剩 1 个 `zn-daemon`。
- **干净一次** `run-root -m -z`（开机后首次激活）：`lspd` 启动，
  LSPosed manager 显示"已激活 2.2.2 (7954)"，Dex 优化器"支持（已挂载）"。
- 此前反复 `kill zygote` 会让 `lspd` 随旧 `system_server` 崩溃且不再自动
  重启（manager 显示"未安装"）；重走一次干净激活即可。
- 注意：zygote 重启后 Keyguard 会重新锁屏，UI 验证需解锁。

## 2026-12-05（LSPosed 未安装的根因与修复；脚本日志）

- 保存三次 `run-root.bat -m -z` 完整输出：
  `evidence/run-root-20261205-230557.log`、`-231644.log`、`-232655.log`；
  异常只有重启 magiskd 时的 `failed to fill whole buffer`（瞬时、无害）。
- **LSPosed 根因**：`lspd` 通过 socket 把 manager binder 送进 system_server；
  若新的 system_server 是在 zygisk 注入落地前 fork 的，bridge 收不到
  （lspd 日志 `no response from bridge`），manager 显示"未安装"。
- **修复**：`magisk-zygisk.sh` 在第一次 zygote 重启 + `--service` 后检查最新
  lspd verbose 日志是否含 `sent service to bridge`；没有就再 `kill zygote`
  一次，`lspd` 会 `starting new bridge` 并在新 system_server 注册。
- 冷启动验证：`run-root -m -z` 后 manager 显示"已激活 2.2.2 (7954)"，
  Dex 优化器"支持（已挂载）"，Enforcing 保持。
- 说明：zygote 重启会让所有 app 重启（看起来像软重启），并重新锁屏。

## 2026-12-06（默认行为改为 root + Magisk + Zygisk；按需检测）

- `run-root` 无参数 = root + Magisk + Zygisk（自动检测）；`-m` 仅 Magisk，
  `-z` 强制 Zygisk，`-lsp` 强制 LSPosed 修复，`-n` 只跑利用。
- `magisk-zygisk.sh` 先检测：内置 Zygisk 已开（`settings.zygisk=1`）或有
  启用中的 Zygisk 模块（模块含 `zygisk/` 或 id=`zygisksu`）才做 zygote 重启；
  LSPosed 步骤仅在检测到启用中的 `*lsposed*` 模块时执行，`-z`/`-lsp`
  跳过检测直接执行。
- 冷启动无参数实测（`evidence/run-root-default-20261206-003821.log`）：
  检测输出 `builtin=0 modules=1 lsp=1`；完成后 Enforcing、magiskd、
  zn-daemon、lspd 均在，LSPosed manager 显示"已激活 2.2.2 (7954)"。
- README 更新默认用法与状态表，鸣谢追加 LINUX.DO 社区。

## 2026-12-06（收尾整理；接入结论存档）

- 记录 zygote 重启后的衔接结论：supervisor 两段式（cred 改写后 fork +
  `setsid` 脱离 app 进程组，重启后再执行 magisk `--service` 与 LSPosed 修复），
  见 `research/LSPRIVILEGE_INTEGRATION.md`。
- 清理临时文件；README 状态表补 LSPrivilege 接入行，日期更新为 2026-12-06。
- 子仓库本轮工作收尾，下一步开始 LSPrivilege 接入（L 级流程，先做差距分析）。
