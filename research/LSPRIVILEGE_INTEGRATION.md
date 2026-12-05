# LSPrivilege 接入笔记（待开始）

状态：**未开始**。本笔记只记录接入方向与已验证的结论，避免开工时重复推导。
参考实现：本仓库 `scripts/device/`、`research/cve-2026-43499/attempt/exploit/`、
`docs/root-chain-summary.md`。

## 父仓库现状（已核对）

- 组件：`root_child × cve_2026_43499 × {select_stack, tcp_zerocopy,
  multicast_waiter, posix_timer}`，目录权威是
  `src/core/route/component_catalog.hpp`。
- 已有 `session/backend/cve_2026_43499_backend.*`（setup + W1/W2/W3，模板化在
  middleware 上）与 `route/select_stack_route.*`（挂起 select 的 fops 写原语），
  以及 `memory/payload_builder`（含 fops / credential_fops 描述）。
- 内置 profile 只有 5.10/5.15 GKI，**没有 4.14.190**；OnePlus 设备族需要新增
  `4.14.190-perf+` 的 profile 与 offset。

## 关键结论：zygote 重启后的生命周期

- 根因：LSPrivilege 的 native 由 app 用 `ProcessBuilder` 拉起，Shizuku
  UserService 也在 app 进程；`kill -9 zygote` 让 app/system_server 全部重启，
  native 与 app 的管道断开，后续步骤丢失。当前脚本之所以能跑完，是因为它从
  adb shell（adbd 子进程，不在 zygote 进程组）执行。
- 方案：两段式 + 脱离进程组。
  1. 阶段 1（app 生命周期内）：exploit → W1/W2/W3 → cred root；
  2. double-fork + `setsid`（stdio 重定向到文件，关闭 app 管道），fork 出
     supervisor；
  3. 阶段 2（被 init 收养）：magisk setup → `kill -9 zygote` → 等新
     system_server（pid 变化）→ `--service` → LSPosed bridge 检查/补踢 →
     写状态文件；
  4. app 重启后读状态文件（zygote 重启不会重放 BOOT_COMPLETED，app 不会自动
     拉起）。
- 约束：supervisor 必须在 cred 改写后 fork（继承 uid 0 与 W1 后的域）；必须
  `setsid` 脱离 app 的 process group/session；日志与状态落盘；等待/重试/超时
  都由 supervisor 自己处理。

## 接入步骤骨架（按父仓库 L 级流程）

1. 先做**差距分析**：`preload.so` 的 sigreturn vregs、holder `nfds=320`、
   configfs 读写、ashmem misc fops 偏移、`cred->securebits` 修复、
   SELinux/permissive 分支，逐项对照 `src/core` 现有实现，产出“已有/需新增”。
2. 新增 profile：`4.14.190-perf+.conf`（`index.conf` + execution/credential/
   kernelsnitch 分节），偏移来自 `targets/oneplus-guacamole/target.h`。
3. 组件适配：写原语若与 `select_stack` 语义一致则复用；否则按
   `docs/development/adding-a-component.md` 的触点清单新增 middleware。
4. 跨层契约：`RouteKind` ↔ Kotlin `RouteKind.kt`；profile v2 键名逐字一致；
   PRIV1 v2 由 `--lsprivilege-app-call` 送入。
5. 验证：`native-host-tests` + NDK 零警告 + `lint-tidy`；攻击路径另需
   `cmp_disasm` 6 函数 + OnePlus 真机门禁（冷机、固定 CPU 对、单 route、
   KSU 未加载）+ 门禁记录归档。
