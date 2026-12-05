# OnePlus 7 Pro（GM1910，4.14.190）临时 root：链路总结

状态：2026-12-05 验证完成。设备：OnePlus 7 Pro GM1910，Android 11（GM1910_21_220617），
内核 4.14.190-perf+（clang 10.0.7，2022-06-17），SELinux Enforcing，bootloader 锁定。
利用：CVE-2026-43499（GhostLock，PI-futex proxy-lock rollback）。

## 结论

- 通过 CVE-2026-43499 链路获得**进程级临时 root**：`uid=0(root) gid=0(root)`，且
  **SELinux 保持 Enforcing**（自 root 模式不做任何 SELinux 修改）。
- 具备**任意内核 R/W**（利用窗口内），已用于改写目标进程 cred。
- 无 `su`、无持久化：root 只存在于注入进程（或 `LSPRIV_TARGET_PID` 指定的进程），
  进程退出/重启即消失；整机重启完全恢复。
- 全程不写 boot_id、不永久改 SELinux；已知死路（见下）不再尝试。

## 完整链路

1. **触发**：PI-futex `FUTEX_CMP_REQUEUE_PI` + proxy-lock rollback，使
   `rt_mutex_adjust_prio_chain` 链路走到 `rt_mutex_dequeue`/`rb_erase`。
2. **覆盖载体**：`sys_rt_sigreturn` 的 vregs 拷贝（0x200 字节）同时承载
   fake_lock（vregs+0x00）、fake top waiter W0（+0x40）、blocked waiter（+0x100）。
   fake_lock 必须位于 W 的内核栈（用户态 fake lock 会触发 PAN）。
3. **写原语**：`rb_erase` 中 `child->__rb_parent_color = pc` 把 `value` 写到
   `target`（value 必须是可写内核地址；`value=0` 可写零）。用于把
   `ashmem_misc.fops` 指向 holder 的栈表。
4. **holder 线程**：`nfds=320`（≤320 才走 `core_sys_select` 栈路径，640 会
   kvmalloc）。perf（REGS_INTR, exclude_user=1）采样 `get_fd_set` 的 x19 或
   `do_select` 的 `sp+0x3b0`，≥3 票确定 `stack_fds`；阻塞在 `select(NULL)` 并
   屏蔽全部信号，使栈上 fops 表稳定。表内容即 fd_set 位图。
5. **fake fops 表**（本内核 file_operations 布局，iterate_shared backport）：
   `read@0x10`、`write@0x18`、`unlocked_ioctl@0x48`、`compat_ioctl@0x50`、
   `mmap@0x58`、`open@0x60`、`release@0x70`。`misc_open` 在 0x60 调 open，且在
   调用前把 `file->private_data` 设为 miscdevice；`ashmem_open` 才把
   private_data 换成 ashmem_area。
6. **任意写**：`configfs_write_bin_file`。name blob（ASHMEM_SET_NAME）填
   `bin_buffer@0x48`/`bin_buffer_size@0x50`，`needs_read_fill@0x40=0`；无 dentry
   依赖。
7. **任意读**：`configfs_read_file`（非 bin）。`needs_read_fill==0` 时直接
   `simple_read_from_buffer(buf,count,ppos,page@0x10,count@0x00)`；`page` 由
   name blob 设置（blob 偏移 0x10-11），`count` 是固定前缀 "dev/ashm" 天然巨大。
   **bin 变体在 misc 文件上必崩**：vendor 代码在锁前无条件解引用
   `dentry->d_fsdata` → `[+0x58]`。
8. **换 fops 与窗口**：route 写 `ashmem_misc.fops = holder 栈表`；`try_cfi_stage`
   用"读 ashmem_misc.fops 应等于 holder 表地址"作为无副作用探针，接受第一个
   干净 area 的 fd 后**立刻**写回真实 `ashmem_fops` 并读回校验（写+读+还原一步
   完成），全局窗口缩到毫秒级。表内补齐 `ashmem_mmap/ashmem_release/
   ashmem_compat_ioctl`，窗口期系统进程 open/mmap ashmem 也正常。
9. **root**：`init_task.tasks` 遍历找到目标 tgid（默认自身，
   `LSPRIV_TARGET_PID` 可指定其它进程），取 `task->cred`，写 0 到 cred+4 起
   32 字节（uid..fsgid），并把 permitted/effective/bset 三个 cap 槽填满，读回
   uid/euid 校验。`LSPRIV_PERMISSIVE=1` 时把 selinux enforcing 置 0（仅应用级
   测试用，重启恢复）。

## 关键偏移/常数（相对 KIMAGE_TEXT_BASE，kaslr 用 slide 泄漏）

| 名称 | 值 |
|---|---|
| `ASHMEM_MISC_FOPS_OFF` | `0x25110a8`（ashmem_misc+0x10） |
| `ASHMEM_FOPS_OFF` | `0x17fa350`（真实 fops 结构体） |
| `INIT_TASK_OFF` / `INIT_CRED_OFF` | `0x239d080` / `0x23ae920` |
| `TASK_TASKS_OFF` / `TASK_PID_OFF` | `0x558` / `0x670` |
| `TASK_CRED_OFF` / `TASK_COMM_OFF` | `0x820` / `0x828` |
| `CRED_UID_OFF` / `CRED_EUID_OFF` | `4` / `20` |
| `CRED_CAPS_OFF` | `40`（inheritable；permitted 48、effective 56、bset 64） |
| `SELINUX_STATE_OFF` | `0x25fab20`（enforcing 在 +1） |

## 已验证结果（证据）

- 自 root：`uid=0(root) gid=0(root)`；SELinux 全程 Enforcing；root 子进程
  `sh -c id` 输出 root。
- 应用级：MT 管理器（`bin.mt.plus`）进程 `ps` 显示 `USER root`、
  `/proc/<pid>/status` 为 `Uid: 0 0 0 0`（permissive 测试模式）。
- 后遗症修复前后对比：修复前 `logcat -b crash` 出现多条
  `CursorWindowAllocationException ... error -19`；修复后 0 条 FATAL、
  boot_id 不变、`/dev/ashmem<boot_id>` open+SET_SIZE+mmap 正常、Settings 可启动。
- 耗时：完整一次约 35–45s（holder 校准占大头；task 遍历约 2s）。
- 证据：`evidence/root-20261205/`（92 份运行日志）、`evidence/ramoops-mt1.txt`
  （mutex fast-path 事故签名 `__mutex_lock+0xa8 @ 0x0101010101b0`）。

## 已证伪的死路

- `configfs_read_bin_file` 在 misc 文件上必崩（dentry/frag 链）。
- 用户态 fake lock（PAN：EL1 读用户页 FSC=15）。
- `security_hook_heads` 在 `__ro_after_init`，写原语会写 RO（fault）。
- `call_usermodehelper`：本内核 `CONFIG_STATIC_USERMODEHELPER` 把 helper 路径
  固定为空串（`call_usermodehelper_setup` 忽略调用者 path），因此
  `modprobe_path`/`core_pattern` 永远不执行；`modules_disabled=0` 也无济于事。
  （libcutils 含 boot_id 字符串，旧 oracle 写坏 boot_id 会导致 ashmem 全挂——
  已彻底移除该写法。）
- 读路径加速的 fast path 只安全的前提：仅一个线程使用该 fd；configfs mutex 的
  owner/wait_lock 必须清零（否则 `__mutex_lock` 在 0x0101… 上 fault）。
- 把 `cred->security` 的 SID（blob+4）改为 1（kernel）会让进程立即死亡；
  同型实验还伴随一次 `rt_mutex_adjust_prio_chain` panic
  （`evidence/ramoops-race-20261205.txt`）。不做 SID 改写，会话 root 走
  permissive。

## 工具与用法

- `run-root.sh`（bash）/ `run-root.bat`（cmd，Windows）：
  - `-s <serial>` 指定设备；`-k` 保留设备 payload；
  - `-r <package>`：启动应用并把其进程 cred 改为 root（自动 `pm enable` +
    `resolve-activity` + `am start`），同时 `LSPRIV_PERMISSIVE=1`；
  - `-m`：启动 Magisk 守护（会话级，见下节）；
  - 结束时清理 `/data/local/tmp` 下的 payload 与 `log_*.txt`。
- 环境变量：`LSPRIV_TARGET_PID`、`LSPRIV_PERMISSIVE`、`LSPRIV_SID_FROM_PID`；
  `LSPRIV_WTEST_BOOTID` 仅为手工诊断（不要使用，会破坏 boot_id）。
- 构建：`make -C research/cve-2026-43499/attempt/exploit NDK=<ndk>`。
- 日志：`/data/local/tmp/log_*.txt`（关键行：`cred ... ok=1`、`uid=0(root)`）。

## Magisk 会话级 root（完整环境）

KernelSU 需要解锁刷机；官方 late-load 仅 GKI，故改用 Magisk 的运行时
激活（无 boot 补丁，会话级，重启清除是预期设计）：

1. `mount -t tmpfs magisk /debug_ramdisk`，建 `.magisk/device`；
2. magisk 二进制复制到 `/debug_ramdisk/magisk`（`get_magisk_tmp()` 要求
   `/proc/self/exe` 在 tmpfs 内，magiskd 才会自己 fork 守护进程）；
3. 从 APK 抽出环境文件放 `/data/magisk`（magisk/busybox/magiskboot/
   magiskinit/magiskpolicy + util_functions.sh/boot_patch.sh/addon.d.sh）；
4. **先加载内建策略**：`/data/magisk/magiskpolicy --live --magisk`；
5. 启动 daemon → 此时 `setcon u:r:magisk:s0` 成功（`ps` 可见 magiskd）；
6. `magisk --post-fs-data`：把 `/data/magisk` 装入 `/data/adb/magisk`，
   建立 modules/post-fs-data.d/service.d，magic-mount 并把
   `magisk`/`magiskpolicy`/`su`/`resetprop`/`supolicy` 注入 PATH 目录
   （本机 `/system/product/bin`）；
   - 注意：`bootloop` 计数 ≥2 会让该阶段进入 safe mode 并跳过
     `handle_modules()`，脚本先把它重置为 0；
7. 建 `preinit` 块设备（env_check ≥25210 要求，userdata 259:3）；
8. 预置策略：`root_access=3`、uid 2000 与 Magisk app uid 均为 ALLOW(2)；
9. `setenforce 1` → 完成后保持 **Enforcing**。

- 实测（冷启动，`run-root -m`）：`getenforce` = `Enforcing`；
  `magisk -v` = `31.1:MAGISK:R`；`su -c 'id -u'` = 0；`magiskd` 运行中；
  应用层 `/system/product/bin/su` 与 daemon 同 inode，app 走 PATH 即可。
- 应用（已解锁实测）：Magisk app UI 显示 `31.1 (31100)`（已安装）；
  给 MT 管理器的 root 授权正常；模块页在 `/data/adb/modules` 存在时显示。
- 模块页机制：`Tab.MODULES -> Info.env.isActive && LocalModule.loaded()`，
  `loaded()` 只检查 `/data/adb/modules` 是否存在；曾被 `--remove-modules`
  删掉后模块页消失，重建目录即恢复。
- **Zygisk（通用会话内激活，已实测）**：`scripts/device/magisk-zygisk.sh`
  只做"启动期本应发生的事"，**不碰 Magisk 的 Zygisk 开关，也不安装/卸载
  模块**。无参数运行 `run-root` 时会执行，但先检测：
  - 内置 Zygisk 已开（`magisk --sqlite "SELECT value FROM settings WHERE key='zygisk';"` = 1），或
  - 有启用中的 Zygisk 相关模块（模块目录含 `zygisk/`，或 id 为 `zygisksu` 的 provider）。

  两者都不满足则跳过，不做 zygote 重启（`-z` 跳过检测强制执行）。步骤：
  1) 对 `/data/adb/modules/*/sepolicy.rule` 逐条
     `magiskpolicy --live --apply`（zygote 的 `execmem` 等，Enforcing 下必需）；
  2) 清理旧 `zn-*` 进程并重启 magiskd（boot stage 每个 daemon 生命周期只跑一次）；
  3) 发 `--post-fs-data` 执行各模块脚本——Zygisk Next 拉起 `zn-daemon`；
     内置 Zygisk 则挂载 loader；
  4) 发 `--zygote-restart`（内置 Zygisk 在此设置 native bridge prop），
     再 `kill -9 zygote`（app 重启，daemon 存活）；
  5) 等新的 system_server 起来（pid 变化）后再发 `--service`，让 LSPosed 的
     `lspd` 对着新 system_server 启动。
- **通用性**：provider 的差异完全由模块自己的脚本/内置注入处理，脚本只走
  标准 Magisk boot stage。内置 Zygisk 需用户先在 App 打开开关（脚本不改）；
  Zygisk Next 需模块已安装启用（脚本不动模块）。
  实测 2026-12-06 冷启动无参数 `run-root -s <serial>`：
  `zygisk: builtin=0 modules=1 lsp=1 force_z=0 force_lsp=0`，
  `zn-daemon`、`lspd` 出现，Enforcing 保持。
  注意：App 主页的 "Zygisk" 指示读的是**内置** Zygisk 的环境变量，
  Zygisk Next 正常工作时它仍显示"禁用"。
- **LSPosed**：仅在检测到启用中的 `*lsposed*` 模块时做修复（`-lsp` 跳过检测）。
  `lspd` 通过 socket 把 manager 的 binder 送进 system_server；若新的
  system_server 是在 zygisk 注入落地前 fork 的，bridge 收不到
  （`/data/adb/lspd/log` 里 `no response from bridge`），manager 显示"未安装"。
  脚本在 `--service` 后检查最新 lspd verbose 日志是否含
  `sent service to bridge`；没有就再踢一次 zygote，`lspd` 会
  `starting new bridge` 并在新 system_server 注册。
  实测无参数冷启动后 manager 显示"已激活 2.2.2 (7954)"，Dex 优化器已挂载。
  zygote 重启会重新锁屏（Keyguard），看 UI 需解锁。
- 持久性：上述 prop/daemon 都是运行期状态，软重启/重启后消失；要跨软重启
  只能走 boot-patched Magisk（需解锁 BL）或 KSU 内核模块。
- 客户端校验：magiskd 只接受**同一二进制 inode** 的客户端（或 uid 0）；
  因此 `su` 必须来自 magic-mount 的 PATH 目录或 `/debug_ramdisk/magisk`。
- 关键修复：`cred->securebits`（cred+36）默认 `0x2f` 含 `SECBIT_NOROOT`；
  root exec 后子进程 `CapEff=0`，DAC 全部 EACCES；利用中补写 0 后
  `CapEff=ffffffffffffffff`，Magisk 的 `su` 依赖这条修复。
- 策略值：`DENY=0 / QUERY=1 / ALLOW=2`（插 1 会等 manager 确认）。

## 局限与风险

- **会话级 root 是预期设计**：重启即清除，不留持久痕迹；这不是缺陷。
- **目标：root 完成后保持 SELinux `Enforcing`**。自 root 模式已满足；
  `-r` / `-m` 目前是会话期 permissive（root 过程中允许临时宽容，但结束后
  应恢复 Enforcing）。
- **Enforcing 交接实验**：`LSPRIV_SID_FROM_PID=1` 把 init 的 SELinux SID
  （实测 `osid=1 sid=69`）借给当前进程，并在 fops 还原后把
  `enforcing` 写回 1（实测恢复成功）。但 stock 策略下 init 域不允许
  exec `/system/bin/sh`（`root child status=c800`），单借 SID 不足以得到
  可用的 Enforcing root 会话；还需要 magisk 类策略
  （`magiskpolicy --live`）或内核级 hook（KSU）。
- 换 fops 的毫秒窗口内，系统 ashmem 打开会走 holder 表（表已补齐 ashmem 语义，
  但 read/write 槽仍是 configfs 原语）。
- 本设备 `ro.boot.flash.locked=1`、verifiedbootstate=green、verity enforcing；
  `/proc/config.gz` 可读（36731 字节），可用于确认内核配置。

## 下一步（KernelSU，待展开）

- 本机为非 GKI 4.14：KernelSU 的 LKM（late-load）仅适用于 GKI 2.0（5.10+），
  4.14 只能走**源码级集成 + 编译内核**（或寻找支持 4.14 的 KSU 分支）。
- 已核实的内核配置（`/proc/config.gz`，6162 行，副本在
  `docs/kernel/config-4.14.190.txt`）：
  `CONFIG_MODULES=y`、`CONFIG_MODULE_SIG=y`、**`CONFIG_MODULE_SIG_FORCE=y`**
  （未签名模块一律拒绝）、`CONFIG_MODVERSIONS=y`（模块需与内核完全一致的符号
  CRC，实际要求原始构建树）、**`CONFIG_KPROBES` 未启用**、
  `CONFIG_STATIC_USERMODEHELPER=y`、`CONFIG_KALLSYMS=y`、`CONFIG_DEBUG_INFO=y`。
- 因此运行期内核模块路径同样不可行：既要绕过签名强制，又要精确复现
  MODVERSIONS 的 CRC，且没有 KPROBES 可用的运行时挂钩。
- 需要：匹配本机 4.14.190-perf+ 的内核源码/配置（OnePlusOSS 或等价树）、
  交付路径（`ro.boot.flash.locked=1`、verifiedbootstate=green、verity enforcing
  → 无法直接刷 boot；需评估解锁 bootloader 或其它交付方式）。
- 现有临时 root 只能作为**运行时**辅助，不能替代 KSU 的持久化内核驱动。
