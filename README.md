# OnePlus 7 Pro 4.14 临时 Root 研究

面向 OnePlus 7 Pro（`GM1910` / `guacamole`，Android 11，Linux `4.14.190`）
的临时 root 与 KernelSU 加载研究仓库。

当前成果：**CVE-2026-43499（GhostLock）链路已打通**，可在 SELinux `Enforcing`
下取得进程级 `uid=0(root)`，并具备毫秒级的任意内核读写窗口；KernelSU 接入是
下一阶段工作。

> 研究代码会触发内核 UAF/竞态。把重启当作唯一收尾手段；不要在没有备份的
> 设备上运行，不要刷写任何校验分区。

## 目标设备

```text
设备:   OnePlus 7 Pro, GM1910 ("guacamole")
系统:   OxygenOS 11 / RKQ1.201022.002 / 2206171030
        构建标识 OnePlus7ProOxygen_21.P.45_GLO_0450_2206171138
内核:   4.14.190-perf+ #1 SMP PREEMPT aarch64 (clang 10.0.7, 2022-06-17)
SPL:    2022-06-01
SELinux: Enforcing
ABI:    arm64-v8a
状态:   bootloader locked, verified boot green, 无 root manager
```

官方内核源码：<https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150>。

## 当前状态（2026-12-06）

| 项目 | 结果 |
|---|---|
| CVE-2026-43499 链路 | **可用**：sigreturn 栈覆盖 + configfs 读写原语 + `cred` 改写，`uid=0(root)`，SELinux 保持 `Enforcing` |
| 任意内核 R/W | **可用**（毫秒级窗口；写后立即还原并校验） |
| 应用级 root | **可用**：`run-root -r <package>` 给指定应用进程 root（测试期 `permissive`） |
| Magisk 会话级 root | **可用**：`run-root`（无参数）默认 root + Magisk + Zygisk；`-m` 仅 Magisk。`Enforcing`、app 已安装、su、模块页、授权正常 |
| Zygisk（会话内） | **可用**：自动检测“内置 Zygisk 已开”或“已装 Zygisk 相关模块”才做 zygote 重启；`-z` 跳过检测强制执行 |
| LSPosed（会话内） | **可用**：检测到 LSPosed 才做 bridge 修复；`-lsp` 强制。manager 显示“已激活 2.2.2 (7954)” |
| 系统副作用 | 无：boot_id 不变、crash buffer 0 条、ashmem open/mmap 正常、Settings 正常 |
| LSPrivilege 接入 | **未开始**：参考实现与接入笔记就绪，见 [research/LSPRIVILEGE_INTEGRATION.md](research/LSPRIVILEGE_INTEGRATION.md) |
| KernelSU | **调研完成**：官方 v1.0+ 仅 GKI；本机需 KernelSU-Next legacy 手动 hook + 源码编译 + 解锁刷 boot，见 [research/KERNELSU_PLAN.md](research/KERNELSU_PLAN.md) |
| 生命周期 | 会话级（**预期设计**）：重启清除，不留持久痕迹 |
| Enforcing 目标 | root 完成后保持 `Enforcing`：默认/-m/-z/-lsp 均满足；仅 `-r` 应用模式为会话 permissive |

完整链路、偏移表、验证证据与死路清单见 [docs/root-chain-summary.md](docs/root-chain-summary.md)；
实验过程记录见 [research/STATUS.md](research/STATUS.md)。

## 快速开始

```sh
# 1. 构建设备端 payload（NDK 28）
make -C research/cve-2026-43499/attempt/exploit NDK=<ndk-path>

# 2. 会话级 root（默认：root + Magisk + Zygisk，自动检测；完成后 Enforcing）
tooling/fetch-magisk.sh v31.1 artifacts/magisk   # 首次：取 Magisk 二进制
run-root.bat -s <serial>            # Windows
./run-root.sh -s <serial>           # bash
#    只启 Magisk：-m；强制 Zygisk：-z；强制 LSPosed 修复：-lsp；只跑利用：-n
#    之后：/debug_ramdisk/magisk su -c 'id'

# 3. 给指定应用进程 root（会临时 permissive）
run-root.bat -s <serial> -r bin.mt.plus
```

成功时输出包含：

```text
uid=0(root) gid=0(root) ...
```

## 目录结构

```text
AGENTS.md                    研究约束与目标
README.md                    本文件
docs/                        结论与移植记录（root-chain-summary.md 为总报告）
  kernel/config-4.14.190.txt 设备内核配置（/proc/config.gz）
research/cve-2026-43499/     GhostLock 源码分析、可达性探针与完整利用
  attempt/exploit/           最终利用（sigreturn/holder/fops/cred）
research/STATUS.md           实验时间线
profiles/                    设备符号与结构体偏移
tooling/                     OTA/boot/kallsyms/结构体提取工具；fetch-magisk.sh 取 Magisk 二进制
scripts/device/              设备端脚本（magisk-setup.sh / magisk-seed.sh）
evidence/                    结论引用的原始日志
artifacts/                   不入库：OTA、boot/vmlinux、构建产物
references/                  不入库：外部 PoC/源码快照
```

## 关键结论

1. **写原语**：`rb_erase` 的 `child->__rb_parent_color = pc` 可把 `value`
   写到 `target`；载体用 `sys_rt_sigreturn` 的 vregs（0x200 字节）覆盖内核栈上
   的 fake_lock / top waiter / blocked waiter。
2. **栈表驻留**：holder 线程 `nfds=320` 走 `core_sys_select` 栈路径，perf 采样
   定位 `stack_fds`，阻塞 `select(NULL)` 使 fake fops 表稳定。
3. **读写原语**：`configfs_write_bin_file`（任意写）与 `configfs_read_file`
   （任意读，`needs_read_fill=0` + 受控 `page`）；`configfs_read_bin_file` 在
   misc 文件上必崩，不可用。
4. **root**：`init_task.tasks` 遍历到目标 tgid，改写 `cred` 的 uid/gid 与
   cap 集；不碰 SELinux（自 root 模式）与 boot_id。
5. **系统级副作用**：换 fops 的全局窗口缩到毫秒级，并补齐 ashmem 语义；
   boot_id 不写（libcutils 用它推导 ashmem 设备名）。

## 鸣谢

本研究建立在这些公开工作之上（`references/` 下的快照不入库，各自遵循其原始许可）：

- **[LSPrivilege](https://github.com/LSPrivilege/LSPrivilege)** — 本仓库服务的模块化临时 root 父工程
- **[KernelSU](https://github.com/tiann/KernelSU)** — 下一阶段要接入的 root 管理器
- **[OnePlusOSS/android_kernel_oneplus_sm8150](https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150)** — 官方 4.14 内核源码
- **[yijiacloud/GhostLock-OPPO-PCKM00](https://github.com/yijiacloud/GhostLock-OPPO-PCKM00)** — 4.14.180 完整移植，本仓库 `attempt/` 的基础
- **[JoinChang/ghostlock-oneplus](https://github.com/JoinChang/ghostlock-oneplus)** — GhostLock 工程与 compact waiter 参考
- **[p2p3p/GhostLock-for-OnePlus](https://github.com/p2p3p/GhostLock-for-OnePlus)**、
  **[AarifZ/ghostlock-oplus](https://github.com/AarifZ/ghostlock-oplus)** — OnePlus 设备偏移与启动流程参考
- **[EV-Toolkit/GhostLock](https://github.com/EV-Toolkit/GhostLock)** — GhostLock 工具链参考
- **[x-spy/CVE-2026-43499-popsicle](https://github.com/x-spy/CVE-2026-43499-popsicle)** — 完整 LPE 实现对照
- **[NebuSec/CyberMeowfia](https://github.com/NebuSec/CyberMeowfia)**（IonStack/CVE-2026-43499）— 公开利用与 KernelSnitch 副本参考
- **[BuSung-dev/Root-My-Galaxy-Payloads](https://github.com/BuSung-dev/Root-My-Galaxy-Payloads)** — payload 组织方式参考
- **[jingmatrix/pixel-ksu-root](https://github.com/jingmatrix/pixel-ksu-root)** — KernelSU 落地参考
- **[isec-tugraz/KernelSnitch](https://github.com/isec-tugraz/KernelSnitch)**、
  **[lukasmaar/kernelsnitch](https://github.com/lukasmaar/kernelsnitch)** — KASLR/heap 泄漏侧信道
- **[0xkol/badspin](https://github.com/0xkol/badspin)**、**[Binary-Gecko/perf_PoC](https://github.com/Binary-Gecko/perf_PoC)**、
  **[hiratazx/CVE-2020-0041](https://github.com/hiratazx/CVE-2020-0041)** — 早期路线探索参考

感谢 [LINUX.DO](https://linux.do) 社区

## License

本仓库中的自有代码与文档采用 [Apache License 2.0](LICENSE)。
`references/`、`research/kernelsrc/` 等第三方内容不入库、不再分发，其原始许可
（如 GPL-2.0）继续适用。

## 注意事项

- 只写 `/data/local/tmp`；研究结束后删除推送文件并重启。
- 出现 panic 后先确认设备恢复（`sys.boot_completed=1`、`Enforcing`、Launcher
  正常），再分析下一次假设。
- 不要把“可达”写成“提权成功”；证据分级见 `research/` 下的笔记。
- 不修改 sibling LSPrivilege 仓库；接入是后续独立阶段。
