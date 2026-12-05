# KernelSU 接入计划（OnePlus 7 Pro / 4.14.190 非 GKI）

状态：调研完成，待用户决策。目标：在本机取得**持久化** KernelSU
（开机可用 `su`，SELinux `Enforcing`）。

## 事实与约束

### KernelSU 支持矩阵（2025–2026）

| 方案 | 适用内核 | 本机可用 |
|---|---|---|
| KernelSU 官方 v1.0+ | 仅 GKI（5.10+），LKM late-load | 否：本机非 GKI |
| KernelSU v0.9.5（最后支持非 GKI 的官方版本） | 4.14+，kprobe 或 manual hooks | 理论可用（需源码级集成） |
| KernelSU-Next `legacy` 分支 | 4.14+（含更早 backport），manual hooks | **首选**：维护中，文档明确支持 4.14 |
| 任何 LKM 形式 | GKI 2.0 + 可加载模块 | 否（见下） |

- 官方非 GKI 指南：<https://kernelsu.org/guide/how-to-integrate-for-non-gki.html>
  （v1.0 起归档，最后支持 v0.9.5；4.17 之前没有 `do_faccessat`，需按指南改 hook 位置）。
- KernelSU-Next 非 GKI 指南：
  <https://kernelsu-next.github.io/webpage/pages/how-to-integrate-for-non-gki.html>
  （`CONFIG_KSU=y` + 5 个文件的手动 hook：`fs/exec.c`、`fs/open.c`、
  `fs/read_write.c`、`fs/stat.c`、`kernel/reboot.c`；kprobe 是可选加速路径）。

### 本机硬约束（已核实）

```text
内核:   4.14.190-perf+（非 GKI，clang 10.0.7，2022-06-17）
配置:   CONFIG_MODULES=y, CONFIG_MODULE_SIG=y, CONFIG_MODULE_SIG_FORCE=y,
        CONFIG_MODVERSIONS=y, CONFIG_KPROBES 未启用, CONFIG_STATIC_USERMODEHELPER=y
启动:   bootloader locked, verifiedbootstate=green, verity enforcing
```

- **官方 LKM 不可行**：非 GKI 且 `MODULE_SIG_FORCE=y`（未签名模块一律拒绝）；
  即便绕过签名，`MODVERSIONS=y` 要求与原始构建完全一致的符号 CRC，实际需要
  原始构建树；且本机**没有 KPROBES**，kprobe 型 hook 也不可用。
  （该判断针对“官方 LKM + 不修改内核 + 要持久化”；临时自研 LKM 的重新评估
  见下节，暂不研究。）
- **运行期二进制注入完整 KSU 不可行**：KSU 驱动含 syscall hook、SELinux
  集成、proc/ioctl 协议，二进制级“注入”等于重写整个驱动（自研 LKM 另见
  下节）；且不符合持久化目标。
- **持久化只能走 boot 镜像**：KSU 必须是内核内建（`CONFIG_KSU=y`），
  这要求重新编译内核并替换 `boot` 分区。

### 重新评估：临时会话下的 LKM 可行性（分析结论，暂不研究）

上面的“LKM 不可行”针对的是**官方 LKM + 不修改内核 + 要求持久化**的组合。
在“临时 root、允许运行时 patch 内核、自研模块”的约束下，结论应弱化为
**理论可行，但工程量大、稳定性风险高**：

1. **签名门可绕**：`CONFIG_MODULE_SIG_FORCE=y` 下 `module_sig_check()` 对
   未签名模块返回 `-EKEYREJECTED`；但 `sig_enforce` 是普通内核布尔，
   `module_sig_check()` 是普通 text，现有利用链的任意内核读写可以清标志或
   patch 判定。
2. **版本门可绕或可复现**：v4.14.190 的 `kernel/module.c` 里
   `finit_module()` 接受 `MODULE_INIT_IGNORE_MODVERSIONS/IGNORE_VERMAGIC`，
   但 `check_version()` 在模块无 `__versions` 时调用 `try_to_force_load()`，
   后者在 `#ifndef CONFIG_MODULE_FORCE_LOAD` 时返回 `-ENOEXEC`
   （本机 `CONFIG_MODULE_FORCE_LOAD` 未开，见配置第 331 行），所以 flags
   单独绕不过 CRC；但 `try_to_force_load()` 本身是普通代码，patch 成
   `return 0` 即可打开 force-load 语义。另一条路是用官方源码
   （`oneplus/SM8150_R_10.0`）+ 设备 config 复现出厂构建的 CRC，能否逐字节
   一致需实测（vendor 私有补丁/工具链差异可能改变 CRC）。
3. **hook 不依赖 kprobe**：没有 `CONFIG_KPROBES` 只排除了 kprobe 型 hook。
   自研 LKM 可在加载后用 `kallsyms`（`CONFIG_KALLSYMS_ALL=y`）定位目标，
   直接 patch text / 函数指针 / syscall 表，实现 KSU-Next legacy 五处
   manual hook 的等价逻辑。成本是稳定性（text 修改竞态、struct 布局假设）
   与 KSU 用户态协议适配，不是可行性。
4. **持久化门槛不适用**：临时场景下“驱动 + 守护进程 + 管理器”随重启消失，
   符合预期。

注意：以上均为**分析结论（[INFERENCE]）**，未做真实 insmod / KSU 驱动实验。
即便走通，收益也只是“会话内有一套 KSU 生态”；本机现有 Magisk + Zygisk
已覆盖会话级 root 需求。**暂不研究。**

### 源码与构建物

- 源码：`OnePlusOSS/android_kernel_oneplus_sm8150`，
  分支 **`oneplus/SM8150_R_10.0`**（Makefile `4.14.190`，已核对）。
  - 参考：`sm8150_s_12.1_op7pro` 分支是 4.14.180（ColorOS 12.1 移植），
    不作为本机基线；`Q_10.0` 是 4.14.117。
- 配置：`docs/kernel/config-4.14.190.txt`（来自设备 `/proc/config.gz`，
  6162 行），可直接作为 `.config` 的底稿。
- stock boot.img：`artifacts/bootdump/boot.img`（来自 OTA 提取；
  kernel=0x8000、ramdisk=0x1000000、page=4096），可作为打包参数与回滚备份。

## 路径对比

| 路径 | 可行性 | 前置 | 主要风险 |
|---|---|---|---|
| **A. 解锁 + 源码集成 + 刷 boot** | **可行（唯一持久化方案）** | OEM 解锁开关、fastboot、源码树、clang 10 | 数据清空、orange state、Widevine L1→L3、后续 OTA 需手刷 |
| B. 运行期 LKM（官方设计） | 不可行 | GKI 5.10+、可加载模块 | 临时自研 LKM 另见上节，暂不研究 |
| C. 运行期二进制 patch 注入 KSU | 不可行（工程量/无持久化） | 完整 KSU 协议二进制化 | 系统稳定性 |
| D. 不解锁：用户态 su 守护（非 KSU） | 可行（会话级） | 现有临时 root | 重启失效、SELinux 域问题、应用兼容性有限 |

## 路径 A：构建与刷入步骤

1. **备份与准备**
   - 备份 `artifacts/bootdump/boot.img`（stock）；备份用户数据（解锁会清空）。
2. **解锁 bootloader**（GM1910 支持；T-Mobile GM1915 需运营商 token）
   ```sh
   # 开发者选项：打开 OEM unlocking + USB debugging
   adb reboot bootloader
   fastboot devices
   fastboot oem unlock        # 按音量键确认，清空数据
   ```
3. **取源码**
   ```sh
   git clone https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150
   cd android_kernel_oneplus_sm8150
   git checkout oneplus/SM8150_R_10.0
   ```
4. **集成 KernelSU-Next（legacy，manual hooks）**
   ```sh
   curl -LSs "https://raw.githubusercontent.com/KernelSU-Next/KernelSU-Next/next/kernel/setup.sh" | bash -s legacy
   ```
   - 在 defconfig 中置 `CONFIG_KSU=y`；保持 `CONFIG_KPROBES` 关闭，走 manual hooks。
   - 按 4.14 源码实际签名适配 5 个 hook 文件（指南为参考补丁，需逐处核对）。
5. **用设备配置编译**
   ```sh
   cp ../docs/kernel/config-4.14.190.txt .config
   make ARCH=arm64 olddefconfig
   make ARCH=arm64 CC=clang ... Image.gz-dtb   # clang 10.0.7（与 stock 一致）
   ```
6. **打包 boot.img**
   - 用 stock boot.img 的参数（page=4096、kernel 0x8000、ramdisk 0x1000000、
     cmdline 原样）打包；`tooling/unpack_bootimg.py` 可复用参数。
7. **刷入**
   ```sh
   fastboot flash boot new-boot.img
   # 若 AVB 校验 boot：先 fastboot --disable-verity --disable-verification flash vbmeta vbmeta.img
   ```
8. **验证**
   - 安装 KernelSU-Next Manager APK；`su -c id` 应为 `uid=0`；`getenforce` = `Enforcing`；
     模块安装/卸载正常；重启后仍可用。

## 风险与回滚

- 解锁清空数据（官方要求），保修状态变化；`verifiedbootstate` 变 orange。
- Widevine 可能从 L1 降到 L3（流媒体清晰度）。
- 自编译内核与 stock 的差异（编译器/配置）可能引入驱动回归；先只加
  `CONFIG_KSU=y` 与 hook，不改其他配置。
- 回滚：解锁状态下 `fastboot flash boot artifacts/bootdump/boot.img`；
  保留原始 vbmeta。

## 决策与进展（2026-12-05）

- 用户选择**暂不解锁**，先走**路径 D**；随后将自实现的 su 守护替换为
  **Magisk 交接**（`run-root -m`，会话级）：tmpfs + `magiskd --daemon` +
  预置策略，`/debug_ramdisk/magisk su -c '<cmd>'` 可用（实测
  `31.1:MAGISK:R`、`uid=0(root)`）。详见 `docs/root-chain-summary.md`。
- **路径 A 仍待解锁**：若后续接受解锁（数据清空），按本文步骤用
  KernelSU-Next legacy 源码集成并刷 boot。
- **死路记录**：把 `cred->security` 的 SID 改成 1（kernel）会让进程立即死亡；
  同型实验伴随一次 `rt_mutex_adjust_prio_chain` panic
  （`evidence/ramoops-race-20261205.txt`）。不做 SID 改写。
- **可复用修复**：`cred->securebits`（cred+36）默认 `0x2f`（含
  `SECBIT_NOROOT`），root exec 后的子进程 `CapEff=0`，DAC 全 EACCES；
  利用中补写 0 后 `CapEff=ffffffffffffffff`。Magisk 的 `su` 能工作
  依赖这条修复。
- **Enforcing 目标**：root 完成后保持 `Enforcing`（root 过程中允许临时
  宽容）。自 root 模式已满足；`-r`/`-m` 目前仍是会话 permissive。已做
  `LSPRIV_SID_FROM_PID=1` 实验：借 init 的 SID（实测 `osid=1 sid=69`）
  并把 enforcing 写回 1（成功），但 stock 策略不许 init 域 exec
  `/system/bin/sh`（root child status=c800）。下一步是
  `magiskpolicy --live`（旧版 Magisk；v31 的 applet 只有 su/resetprop，
  需用旧版加载并先验证策略/ABI 兼容性）或 KSU 内核 hook。

## 未来目标：自编译 KSU 驱动模块（非 GKI LKM，仅会话级）

用户提出：自行构建适配 4.14.190 的 KernelSU 驱动模块，运行期 `insmod`
加载（不刷 boot、不持久化），替代源码集成。原理可行，但需先解决：

1. **签名**：`CONFIG_MODULE_SIG_FORCE=y`；加载前用任意内核 R/W 清零
   `sig_enforce` 或改写 module_sig_check（本仓库已有 R/W 原语）。
2. **符号 CRC**：`CONFIG_MODVERSIONS=y`，模块 `__versions` 必须匹配；可选
   (a) 用 OnePlusOSS `oneplus/SM8150_R_10.0` + 本机 config 复现构建；
   (b) patch `check_version`（放宽符号兼容检查，风险高）。
3. **Hooking**：本机无 `KPROBES`、无 `FUNCTION_TRACER/DYNAMIC_FTRACE`；
   "manual hooks" 是源码级补丁，模块无法使用。模块需改用 syscall 表
   patch（`CONFIG_KALLSYMS_ALL=y`，可解析 `sys_call_table`）等运行期方案。
4. **持久性**：仅会话级，重启消失；与临时 root 同等生命周期。
5. **交付**：模块必须与目标内核逐字匹配，不能跨版本复用。

结论：理论可行、工程与风险都大，记录为未来实验目标，不作为当前交付。

## 待决策

1. 是否在后续接受解锁 bootloader（数据清空）以落地持久化 KSU？
2. KSU 发行版（解锁后）：**KernelSU-Next legacy**（维护中）或官方 v0.9.5。

## 参考项目

- [tiann/KernelSU](https://github.com/tiann/KernelSU)（v0.9.5 非 GKI 指南）
- [KernelSU-Next/KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next)（legacy 分支）
- [OnePlusOSS/android_kernel_oneplus_sm8150](https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150)
- [Nothing3_6.6.127_Jailbreak](https://github.com/Octobersama/Nothing3_6.6.127_Jailbreak)
  （runner/打包模式参考，GKI 场景）
- [jingmatrix/pixel-ksu-root](https://github.com/jingmatrix/pixel-ksu-root)（late-load 参考）

## 验证记录（本计划）

- 分支核对：`oneplus/SM8150_R_10.0` → Makefile `4.14.190`；
  `sm8150_s_12.1_op7pro` → `4.14.180`；`Q_10.0` → `4.14.117`。
- 设备配置：`/proc/config.gz` 已拉取并核对（见事实节）。
- boot.img 参数：`artifacts/bootdump/boot.img`（file 输出）。
