# OnePlus 7 Pro 4.14 临时 Root 研究

面向 OnePlus 7 Pro（`GM1910` / `guacamole`，Android 11，Linux `4.14.190`）
的临时 root 与 KernelSU 加载研究仓库。当前优先验证 **CVE-2026-43499
（GhostLock）**，先证明内核原语，再考虑提权与 KernelSU。

> 研究代码会触发内核 UAF/竞态。把重启当作唯一收尾手段；不要在没有备份的
> 设备上运行，不要刷写任何校验分区。

## 目标设备

```text
设备:   OnePlus 7 Pro, GM1910 ("guacamole")
系统:   OxygenOS 11 / RKQ1.201022.002 / 2206171030
        构建标识 OnePlus7ProOxygen_21.P.45_GLO_0450_2206171138
内核:   4.14.190-perf+ #1 SMP PREEMPT aarch64
SPL:    2022-06-01
SELinux: Enforcing
ABI:    arm64-v8a
状态:   bootloader locked, verified boot green, 无 root manager
```

官方内核源码：<https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150>，
匹配分支 `oneplus/SM8150_R_10.0`（Makefile 为 4.14.190）。

## 当前状态（2026-12-03）

| 项目 | 结果 |
|---|---|
| CVE-2026-43499 在 4.14.190 源码中是否存在 | **是**。`remove_waiter()` 仍操作 `current->pi_blocked_on`，而 proxy-lock rollback 中 `waiter->task != current` |
| `FUTEX_CMP_REQUEUE_PI` 到达 rollback 路径 | **是**。非特权 `shell` 进程稳定得到 `EDEADLK`，耗时约 60µs |
| 单次 `FUTEX_LOCK_PI` 后的 UAF 探针 | 返回 0，未 panic；说明“能到 rollback”不等于“已拿到可用写原语” |
| 匹配 `boot.img` 静态核对 | **完成**。提取的 `Image` banner 与设备逐字一致；`remove_waiter` 的 `mrs sp_el0` / `str xzr,[x20,#0x910]` 证明写的是 `current` |
| pselect 栈覆盖 | **不可用**。`stack_fds` 在 `E-0x210`，waiter 在 `E-0x190`，task 在 word 22；公共 pselect 路线不适用 |
| sigreturn 栈覆盖 | **静态可用**。`vregs` 在 `E-0x290`，`SIGRETURN_WAITER_OFF=0x100`；task/lock 在 0x130/0x138，完整 waiter 落在 0x200 copy 内 |
| 4.14 公共实现 | 已参考 `yijiacloud/GhostLock-OPPO-PCKM00`（4.14.180），并移植到 `research/cve-2026-43499/attempt` |
| 移植后的设备运行 | sigreturn 路线执行（`calls=1 sched_ok=1`），但 KernelSnitch 只找到 2 个 collision，KASLR/boot_id 泄漏失败；未知写原语 |
| 任意写 / SELinux 关闭 / `cred` 替换 | **尚未完成** |
| KernelSU late-load | **尚未开始**，等 root 阶段 |

已保存的原始证据：

```text
evidence/reach-dryrun-20261203-191624.log
evidence/reach-probe-20261203-191654.log
```

## 快速开始

```sh
# 1. 构建设备端验证器（NDK 28）
cd research/cve-2026-43499
./build-reach.sh

# 2. 推到设备并运行安全模式
adb -s 82c9e320 push build/ghostlock-reach /data/local/tmp/ghostlock-reach
adb -s 82c9e320 shell 'chmod 755 /data/local/tmp/ghostlock-reach'
adb -s 82c9e320 shell '/data/local/tmp/ghostlock-reach --dry-run --retries 3'

# 3. 可选：单次 UAF 探针，可能 panic
adb -s 82c9e320 shell '/data/local/tmp/ghostlock-reach --probe'
```

成功的安全模式输出包含：

```text
SYSCALL ret=-1 errno=35
EDEADLK=1
PATH=rt_mutex_start_proxy_lock/remove_waiter
RESULT=REACHABLE
```

## 目录结构

```text
AGENTS.md                   研究约束、目标、当前阻塞
README.md                   本文件
research/cve-2026-43499/    GhostLock 源码分析、reach.c、构建与笔记
  reach.c                   非提权可达性/UAF 探针
  build-reach.sh            NDK 构建
profiles/oneplus7p/         符号与结构体偏移（待从匹配镜像生成）
tooling/                    OTA/boot/kallsyms/结构体提取工具
scripts/device/             设备端脚本
docs/                       研究记录与移植清单
evidence/                   结论引用的原始日志
artifacts/                  不入库：OTA、boot/vmlinux、构建产物
references/                 不入库：外部 PoC/源码快照
```

## 关键结论

1. **源码层面确认漏洞存在。** 一加官方 4.14.190 源码的
   `rt_mutex_start_proxy_lock()` 在 `__rt_mutex_start_proxy_lock()` 失败时调用
   `remove_waiter()`；后者对 `current` 加锁、清 `current->pi_blocked_on`，
   而不是 `waiter->task`。这正是 CVE-2026-43499 的缺陷形态。
2. **设备上能到达该路径。** `FUTEX_CMP_REQUEUE_PI` 返回 `EDEADLK`，说明
   `futex_requeue()` 进入了 proxy-lock 死锁检测并执行 rollback。
3. **公共 pselect 路线不适用。** 4.14 的 `sys_futex`(0x70) + `do_futex`(0x1f0)
   把 waiter 放在 `E-0x190`；`sys_pselect6`(0xa0) + `core_sys_select`(0x1c0)
   的 `stack_fds` 在 `E-0x210`，用户可控区到 `E-0x198` 就结束。task 字段在
   word 22，覆盖不到。
4. **sigreturn 是可行入口。** `sys_rt_sigreturn` 的局部 `fpsimd_state.vregs`
   在 `E-0x290`，512 字节；waiter 偏移 `0x100`，task/lock 在 `0x130/0x138`，
   完整 0x50 字节结构落在 copy 内。匹配 OTA 已下载并校验：
   `OnePlus7ProOxygen_21.P.45_OTA_0450_all_2206171138_fa345ce5f997412d.zip`
   （2,595,808,702 字节，SHA-256 `2987a4b5...`），`boot.img` 已提取。

## 外部参考

已 clone 到 `references/`（不入库）：

- `JoinChang/ghostlock-oneplus` — 6.12/6.6/6.1/5.10 的 GhostLock 工程，
  包含 compact waiter 支持和 KernelSU/UMH 路径；4.14 需要另做 offset 表。
- `x-spy/CVE-2026-43499-popsicle` — 6.12 的完整 LPE 实现，用于对照
  pselect/PI 写原语。
- `p2p3p/GhostLock-for-OnePlus`、`AarifZ/ghostlock-oplus` — OnePlus
  设备偏移与启动流程参考。
- `YuKongA/ghostlock-app#324` — 4.19 vendor KernelSnitch `mm_struct` 泄漏失败
  的现场报告；本机 4.14.190 遇到同类 KASLR 阻塞。
- `yijiacloud/GhostLock-OPPO-PCKM00` — 4.14.180 的完整移植；本仓库的
  `research/cve-2026-43499/attempt/` 由它改写而来（符号、struct 偏移、
  sigreturn 路线、MM size 均已按本机校正）。

## 注意事项

- 只写 `/data/local/tmp`；研究结束后删除推送文件并重启。
- 出现 panic 后先确认设备恢复：`sys.boot_completed=1`、`Enforcing`、Launcher
  正常，再分析下一次假设。
- 不要把“`EDEADLK` 可达”写成“提权成功”；证据分级见 `research/` 下的笔记。
- 不修改 sibling LSPrivilege 仓库；接入是后续独立阶段。
