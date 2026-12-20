# 变更记录

## v0.4.18-warsaw1（2026-12-19）

回退 v0.4.17 的“AirDrop 跟随小米互传 10 分钟开关”，恢复 app 私有磁贴方案。

### 根因

- v0.4.17 的 `ReceiveWindow` 直接调用 `MiShareService.onStartCommand(...)`（`startId=0`，且在
  `onCreate` afterHook 中重入触发），并把 `receiving` 状态挂在短命的 `MiShareService` 实例上、
  `attach/detach` 时清零；实测点击小米互传磁贴后出现启动失败、Wi-Fi 反复断开/恢复。

### 变更

- 兼容 APK `org.annibale.xoscompat` 升到 `0.4.10`（versionCode 14）：
  - 删除 `ReceiveWindow.java`，`Hook.java` 不再加载；不再监听 `mishare_switch_status`，不再发送
    `AIRDROP_FORCE_START_RECEIVE` / `AIRDROP_FORCE_STOP_RECEIVE`；
  - 恢复私有磁贴 `AirDropTile`（“接收 Apple 文件” → `ControlActivity` → 原生接收页），
    `AndroidManifest.xml` 重新声明 `QS_TILE` service，移除 `WRITE_SETTINGS` 权限；
  - `HOOK_ACTIVE version=0.4.10`。
- `bootstrap.sh` 恢复开机 `cmd statusbar add-tile org.annibale.xoscompat/.AirDropTile`；
  `customize.sh` 不再 `remove-tile`、不再授予 `android:write_settings` appop。
- 保留 v0.4.17 的共存模式热点回退修复（`supervisor.sh` / `radio.sh`）。
- `module.prop` 升到 `0.4.18-warsaw1`（versionCode 32）。

## v0.4.17-warsaw1（2026-12-18）

兼容 APK 0.4.9：AirDrop 接收跟随小米互传“所有人（10 分钟）”开关；共存模式支持热点；移除 app 私有磁贴。

### 变更

- 兼容 APK `org.annibale.xoscompat` 升到 `0.4.9`（versionCode 13）：
  - 新增 `ReceiveWindow.java`（`Hook.java` 加载）：在小米互传主进程监听 `Settings.System`
    `mishare_switch_status`（0 关闭 / 1 同账号 / 2 所有人）。值为 2 时向 `MiShareService`
    发送 `AIRDROP_FORCE_START_RECEIVE` 启动 AirDrop 接收，不再需要停留在“与 Apple 设备互传”
    页面；值变为非 2（手动关闭或小米互传 10 分钟自动回收）时调用
    `AirDropService.stopSharopSession(...)` 并发送 `AIRDROP_FORCE_STOP_RECEIVE` 停止接收、
    恢复 Wi-Fi；
  - 移除 app 私有磁贴 `AirDropTile`（Manifest 不再声明该 service，`bootstrap.sh` 不再
    `add-tile`，`customize.sh` 升级时移除旧磁贴）；官方“小米互传”磁贴/设置开关即可同时
    开启 10 分钟 AirDrop；
  - Manifest 增加 `WRITE_SETTINGS` 权限；安装脚本与开机脚本自动授予
    `org.annibale.xoscompat` 的 `android:write_settings` appop；
  - 保留桌面“K90 Ultra”入口（`ControlActivity`）手动打开接收页；`HOOK_ACTIVE version=0.4.9`。
- 共存模式热点兼容（`supervisor.sh` / `radio.sh`）：
  - 新增 `hotspot_active()` 检测（`iw dev` 的 AP 类型网卡、`ap_br*`/`softap*`/`swlan*`、
    `sys.wifiap.enabled`、`vendor.hostapd`/`hostapd` 服务、`dumpsys wifi` SoftAP 状态）；
  - 检测到热点开启/开启中时自动 `radio.sh restore` 切回原厂驱动与固件，热点期间不再重新
    预热共存；热点关闭且 Wi-Fi 重连稳定 5 秒后自动重新预热共存；
  - 共存 standby 期间 Wi-Fi 断开连续 3 秒无条件恢复原厂驱动（覆盖热点关闭 Wi-Fi 的情况）；
  - `radio.sh coexist_prepare()` 在热点开启时直接回退原厂驱动（`COEXIST_PREPARE_FALLBACK
    reason=hotspot`）。
- `module.prop` 升到 `0.4.17-warsaw1`（versionCode 31）。

### 验证

- 已实机安装并重启 v0.4.17：APK 0.4.9 安装成功、`android:write_settings: allow`、
  `module.prop` 与 `payload/installation.sha256`（含新 `radio.sh`）校验通过；
- `ReceiveWindow` 的开关联动与热点回退流程尚待解锁屏幕后的实机交互验证。

## v0.4.16-warsaw1（2026-12-18）

修复 AirDrop 发现偶发长时间无结果：mDNS 发现加速触发改为对端在线期间周期重试。

### 根因

- `houji-runner/src/android.rs` 的 `start_peer_discovery()` 原本只在 `peer_up` / `peer_up_caps`
  时做一次固定节奏触发（0/50/200/650ms 四次出站 QU 查询 + 入站注入查询）；
- 对端已在线时 `peer_up` 几乎与 AirDrop 页面同时发生，而小米互传的 NsdAdvertiser/Browser
  要等 `XOS_READY` 之后几秒才在 `xos0` 注册，导致这几次触发全部丢失，只能等 MiShare
  自己的周期查询，表现为手机/对端偶尔很久互相发现不了，退出重进 AirDrop 又恢复正常。

### 修复

- 保留原有初始 0/50/200/650ms 节奏；任务在对端在线期间继续存活，每 1.5s 再发一次出站
  `_airdrop._tcp` QU 查询，150ms 后注入一次入站查询，直到 `peer_down` 或会话结束；
- 重新编译 `owly-xosd`（`llvm-strip --strip-all`），同步更新 `payload/installation.sha256`；
- `module.prop` 升到 `0.4.16-warsaw1`（versionCode 30）。

### 验证

- 实机安装并重启：新 `owly-xosd` 生效（`/data/adb/warsaw-xos/owly-xosd` 1,184,112 字节），
  看门狗确认启动，打开 AirDrop 进入 `XOS_READY` 并发现 Mac peer，退出后 `IDLE_READY` 且
  Wi-Fi 恢复连接。

## v0.4.15-warsaw1（2026-12-18）

自动获取三星 S24U 固件 + 开机看门狗（保证至少能开机）。

### 新增

- **固件自动获取（无需手动分发）**：
  - 新增 `payload/fwfetch`：arm64 原生小工具（`warsaw-AirDrop/fwfetch/`，纯 Rust、
    无第三方 crate；HTTPS 走系统 `/system/bin/curl`，raw inflate 走系统 zlib；
    AES-128-ECB / MD5 / LZ4 block / sparse / EROFS / SHA-256 自带实现），
    内嵌 recipe，仅从三星官方 FUS 下载需要的约 5 MB 并校验
    `37d40904…bc522f`，与 `get_amss20.py` 产物逐字节一致；
  - 新增 `fetch-firmware.sh`：优先复用本机已验证固件，否则调用 `fwfetch`
    下载到 `/sdcard/Download/s24u-amss20.bin` 并安装到 `payload/firmware/ezif.bin`
    与 `warsaw-xos/firmware/ezif.bin`；支持 `-f/--force` 强制重新获取，带锁与 300s 超时；
  - `customize.sh` / `import-firmware.sh`：安装时没有固件会先自动获取，仍失败时
    **安装继续**（不再 abort），开机后由 `bootstrap.sh` 后台补拉（每小时最多一次）；
  - `verify.sh` `verify_archive` 将固件视为可后补项：缺失不算失败，存在时严格校验哈希；
    `backend-action.sh` 在固件缺失时跳过固件拷贝与对应校验；
  - `radio.sh enter` 固件未到位时明确返回 `FIRMWARE_MISSING` 并安全退出；
  - WebUI 新增“三星固件”状态与“自动获取固件”按钮；`coexist.sh status` 新增
    `FIRMWARE_STATUS` / `FIRMWARE_FETCH_ERROR` / `SAFE_BOOT_ACTIVE`。
- **开机看门狗（至少能开机）**：
  - `post-fs-data.sh` 启动计数：干净关机/重启（`ro.boot.bootreason` 为 `reboot*` /
    含 `shutdown` / `userrequested`）不计异常；异常启动（看门狗/内核 panic/断电等）累计；
  - 异常 1 次后下一次启动进入**安全模式**：`state/safe-boot` 写入当前 boot_id，
    `radio.sh` 的 `kernel`/`idle`/`enter` 拒绝加载任何自定义驱动（返回 `SAFE_BOOT_ACTIVE`），
    普通 Wi-Fi 完全正常，同时发通知并在 WebUI 显示；
  - 连续 2 次异常（累计计数 ≥3）自动 `touch disable` 禁用模块并写
    `state/boot-watchdog.log` / `boot-watchdog-reason`；用户在 KernelSU 重新启用后计数清零；
  - `bootstrap.sh` 的后台稳定性确认：后端启动后 20 秒内未重启且模块未禁用即清零计数并写
    `state/boot-ok`；重启前的 `radio.sh restore` 加 90 秒 busybox `timeout` 保护。

### 变更

- `module.prop` 升到 `0.4.15-warsaw1`（versionCode 29）。
- 实机验证（OS4.0.11.0，K90 Ultra）：`fwfetch` 端到端 8.3 秒下载并校验成功、产物与
  参考固件逐字节一致；`fetch-firmware.sh --force` 自动获取并安装成功、二次运行命中本地缓存；
  看门狗状态机（正常/干净重启/异常→安全模式/再次异常→自禁用/重新启用）在设备沙箱中验证通过。

## v0.4.14-warsaw1（2026-12-18）

合并共存 Hook 到主应用，卸载保留 Download 固件。

### 变更

- 将原独立 Xposed 模块 `org.annibale.xoscoexist` 的 5GHz 频率隐藏 Hook
  （`WifiInfo.getFrequency` → 共存时返回 2412MHz）合并进 `org.annibale.xoscompat`
  （K90 Ultra）的 `Hook.java`，不再安装第二个 APK；应用抽屉/LSPosed 列表只有一个“K90 Ultra”，
  作用域仍为“小米互传”；
- 升级安装时 `customize.sh` 会自动卸载旧的 `org.annibale.xoscoexist` 独立 Hook 包；
  `coexist.sh status` 的 `HOOK_STATUS` 改为检查 `org.annibale.xoscompat` 的启用状态；
- 兼容 APK 升到 `0.4.8`（versionCode 12）；
- `uninstall.sh` 保留 `/sdcard/Download/s24u-amss20.bin`、`ezif.bin`（不再删除下载目录固件），
  只删除运行时副本 `/data/adb/warsaw-xos/firmware/ezif.bin`；
- WebUI 共存说明同步为“共存 Hook 已合并进 K90 Ultra”；
- `module.prop` 升到 `0.4.14-warsaw1`（versionCode 28）。

## v0.4.13-warsaw1（2026-12-18）

重写 `uninstall.sh`：卸载模块时清理所有残留。

### 变更

- 卸载时先通知运行中的 supervisor/XosBridge 退出并 `restore` 原厂驱动（最多等待 45 秒，
  超时再 TERM），随后删除整个 `/data/adb/warsaw-xos/`（驱动/工具副本、EZIF 固件副本、
  `state/`、`saved.env` 等）；
- 尝试立即 `pm uninstall` 两个配套 APK（`org.annibale.xoscompat`、`org.annibale.xoscoexist`），
  并删除 `/data/local/tmp/warsaw-*.zip` 等临时安装文件；
- 写入一次性延迟清理脚本 `/data/adb/service.d/warsaw_airdrop_cleanup.sh`，开机完成后再次
  卸载两个配套 APK、移除磁贴、清理 `/data/adb/warsaw-xos`、`/data/local/tmp` 临时文件及
  `/sdcard/Download/s24u-amss20.bin`、`ezif.bin` 后自删除；若卸载后未重启就重装了模块，
  该脚本会检测到新模块目录并跳过清理（仅删除自身）；
- `module.prop` 升到 `0.4.13-warsaw1`（versionCode 27）。

### 说明

- 卸载会删除 S24U EZIF 固件文件（`/sdcard/Download/s24u-amss20.bin` 与运行时副本），
  重新安装时需要重新放置固件；
- 重启后原厂驱动/固件由系统正常加载，普通 Wi-Fi 不受影响。

## v0.4.12-warsaw1（2026-12-18）

共存模式空闲 30 秒后自动退出常驻会话（hold），回到低功耗待机（standby）。

### 变更

- 新增 `radio.sh standby`：停止 owly、释放 PT（`pt_release`）、卸载 wonder/bridge、
  重新加载共存自定义 qca（`pt_sta_coexist=1`，PT 不激活、不占 5GHz 149 信道），
  仅一次 Wi-Fi 重连后回到与开机/开启共存开关相同的 standby 状态；
  再次打开 AirDrop 时由 `start_coexist_session` 重新激活 PT/wonder/owly，Wi-Fi 不断链；
- `supervisor.sh` `maintain_coexist` 新增 30 秒空闲计时：`IDLE_READY` 且 PT 会话
  `published=1` 连续 30 秒无 AirDrop 会话时自动执行 `radio.sh standby`；
  AirDrop 页面打开（`XOS_READY`）会重置计时，30 秒内重新打开仍可秒开；
- 常驻期间用户关闭 Wi-Fi（`wifi_on=0`）超过 3 秒：先把 `saved_wifi` 改为 0 再
  `restore`，恢复原厂驱动且保持 Wi-Fi 关闭（避免流失电量，也不会擅自打开 Wi-Fi）；
- WebUI 共存说明同步更新；
- `module.prop` 升到 `0.4.12-warsaw1`（versionCode 26）。

### 说明

- standby 状态下 PT 未激活、无 wonder/owly 常驻、不占用 5GHz 149 信道，日常功耗接近原厂；
- 代价：空闲 30 秒后首次再次打开 AirDrop 需重新激活 PT/owly（约数秒），且进入 standby 时会重连一次 Wi-Fi；
- 30 秒内连续使用 AirDrop 保持原来的常驻秒开行为。

## v0.4.11-warsaw1（2026-12-18）

修复共存模式下（AirDrop 会话结束后常驻会话期间）Wi-Fi 断开后搜不到 5GHz Wi-Fi 的问题。

### 根因

- 共存模式常驻会话（`COEXIST_HOLD_SESSION`）期间 PT vdev 固定在 5GHz 149 信道，
  此时一旦 Wi-Fi STA 链路断开（如开关 Wi-Fi、断线重连），policy_mgr 无法生成有效 PCL；
  `dmesg` 出现 `policy_mgr_get_pcl: failed to get channel list:16` 和
  `scan id ... START_FAILED reason INTERNAL_FAILURE`，扫描结果只剩 2.4GHz，
  因此搜不到也无法重连 5GHz Wi-Fi（2.4GHz 仍可扫描）。

### 修复

- `supervisor.sh` 增加 `maintain_coexist` 巡检：
  - 共存栈存在（`saved.env` 含 `saved_coexist=1`）且处于 `IDLE_READY`/`STOCK_RESTORED`
    时，若 Wi-Fi 用户开关为开但 STA 连续 3 秒未关联，自动执行 `radio.sh restore`
    退回原厂驱动（恢复 5GHz 扫描/重连）；Wi-Fi 关闭（用户主动关 Wi-Fi）时不触发；
  - STA 恢复连接并稳定 5 秒后自动执行 `radio.sh idle` 重新预热共存驱动，回到共存待机。

## v0.4.10-warsaw1（2026-12-18）

修复点击应用图标/磁贴提示“无法打开接收页面，请确认已安装匹配版本的小米互传”的问题；
应用图标改为简洁平面风格并改名 `K90 Ultra`。

### 根因（日志分析）

- 日志 `logcat` 显示 18:20:20.971 `PackageManager: set app component=... AirDropShareTrampolineActivity
  enabled state: 2 from com.miui.mishare.connectivity`：小米互传在打开 AirDrop 页面后
  会**自行禁用**转发器 `AirDropShareTrampolineActivity`，随后
  `ActivityStarterImpl: Activity class {...} does not exist`，`ControlActivity` 捕获
  `ActivityNotFoundException` 并弹出该 Toast；
- 模块 `supervisor.sh` 的 `enable_trampoline` 有 `test ! -e saved.env` 提前返回：
  共存模式常驻会话（`COEXIST_HOLD_SESSION`）下 `saved.env` 在 `IDLE_READY` 仍保留，
  导致转发器只在开机时启用一次，之后永不再启用；
- 即使进入非共存空闲态，旧实现每 30 秒才检查一次，退出页面后 30 秒内再次点击仍会失败；
  `ControlActivity` 没有重试，磁贴也直接指向转发器绕过 `ControlActivity`。

### 修复

- 兼容 Hook 新增拦截：在小米互传进程内 hook `ApplicationPackageManager.setComponentEnabledSetting`，
  阻止其把 `AirDropShareTrampolineActivity` 置为 disabled（`TRAMPOLINE_DISABLE_BLOCKED`）；
- `supervisor.sh` 去掉 `saved.env` 早退，改为按实时 radio 状态
  （`ENTERING|XOS_READY|RESTORING|COEXIST_PREPARING`）和前台任务判断；
  每秒巡检（先 `pm query-activities` 判定，仅在确认被禁用时 `pm enable`），
  开机完成前不执行以避免早期日志刷屏；
- `ControlActivity` 失败时记录日志并每 300ms 重试（最多 5 次，约 1.2s），仍失败提示改为
  “AirDrop 入口暂未就绪，请稍后重试”；控制中心磁贴改为通过 `ControlActivity` 启动以复用重试逻辑；
- 应用图标改为简洁平面：纯蓝底 `#0A84FF` + 原控制中心磁贴的白色三角形+弧线图形
  （自适应图标 + monochrome 层），磁贴图标恢复原版；
- 应用名 `K90 AirDrop` → `K90 Ultra`，兼容 APK 升到 `0.4.7`（versionCode 11）；
- `module.prop` 升到 `0.4.10-warsaw1`（versionCode 24）。

### 验证

- 重启后多次从桌面图标/磁贴进入接收页均成功进入 `XOS_READY`，
  `dumpsys package` 无 `disabledComponents`，转发器始终保持启用；
- logcat 无 `ActivityNotFoundException` / `does not exist`；
- 应用信息页显示新平面图标与名称 `K90 Ultra`（版本 0.4.7）。

## v0.4.9-warsaw1（2026-12-18）

重做应用图标，并重新签名 `org.annibale.xoscompat` 兼容 APK。

### 变更

- 新增自适应图标（蓝青渐变背景 + 白色 AirDrop 弧波符号，带阴影与主题化
  monochrome 层）替换原透明底白色矢量图标，应用列表不再显示空白图标；
- 控制中心磁贴图标 `ic_airdrop` 同步为新的弧波符号；
- 兼容 APK 升级到 `versionCode=10` / `versionName=0.4.6`（`app/build.py`
  兼容 macOS 构建，签名密钥改由本地 `app/build/module-test.jks` 生成）；
- `module.prop` 升到 `0.4.9-warsaw1`（versionCode 23）。

### 说明

- 旧签名私钥未随仓库提供，新包使用新的本地密钥签名，安装前需卸载旧版
  `org.annibale.xoscompat`，重装后在 Vector/LSPosed 中重新启用模块（作用域：
  小米互传）。

## v0.4.8-warsaw1（2026-12-18）

修复关闭/开启共存开关后立即打开 AirDrop 可能打不开的问题。

### 根因

- `radio.sh` 的 `flock -n` 在已有 radio 操作（如 `coexist.sh` 的预热或恢复）进行中
  时直接失败退出，XosBridge 随后调用 `enter` 会因拿不到锁而失败；
- `coexist.sh` 的 `on/off` 没有串行锁，且在状态切换中（`COEXIST_PREPARING` /
  `RESTORING`）会误判会话状态、并发调用 `restore`/`idle`，甚至把已失败的恢复
  报告成 `NOTE_STOCK_RESTORED=1`；
- `radio.sh` 的 `enter`/`load_idle` 在共存会话数据仍存在时没有重新检查
  `coexist.mode`，关闭共存后可能继续复用旧共存栈。

### 修复

- `radio.sh` 获取 `radio.lock` 改为在有界时间内等待（超时才返回 `RADIO_BUSY_TIMEOUT`），
  `coexist.sh` 预热/恢复期间触发的 AirDrop `enter` 会排队等待，不再直接失败；
- 新增 `radio.sh reconcile`，在同一把 radio 锁内按当前 `coexist.mode` 和状态机
  统一收敛：空闲时按模式预热或恢复，活跃 AirDrop 会话内只延后处理；
- `coexist.sh` 新增 `coexist.lock` 串行化 `on/off`，`off` 在活跃会话中只标记延后，
  空闲/切换中则等待当前 radio 操作结束后再执行恢复，并校验恢复结果，失败会明确报错；
- `radio.sh` 的 `enter` 仅在其 mode 仍为开启时复用共存栈，`load_idle` 在共存已关闭
  时执行清理，避免旧共存栈在关闭后残留；
- `RESTORING` / `COEXIST_PREPARING` 过渡状态也置 `sys.xos.exclusive=1`，让兼容 Hook
  在驱动切换期间对小米互传报告无线电已占用，避免页面在切换窗口打开时因 Wi-Fi 瞬断
  而不触发 XOS 启动（页面保持打开但状态停在 `IDLE_READY`）。

### 验证

- 开启共存预热进行中立即打开 AirDrop：等待预热完成后成功进入 `XOS_READY`，Wi-Fi 保持 Dxx 5180MHz；
- 关闭共存恢复进行中立即打开 AirDrop：等待恢复后页面成功进入独占 `XOS_READY`（修复前会卡在 `IDLE_READY`）；
- AirDrop 页退出后立即关闭共存：按 `NOTE_SESSION_ACTIVE=1` 延后，退出后自动恢复原厂
  qca/固件与 stock idle，Wi-Fi 重连 Dxx；
- AirDrop 页打开时关闭共存 → 退出/重开 AirDrop：页面正常进入 `XOS_READY`；
- 并发 `on` 后立即 `off`：串行执行，最终为 stock qca、EZIF 卸载、`IDLE_READY` 且 Wi-Fi 在线；
- 未验证：本轮未重启设备、未重跑 Mac 实机文件传输。

## v0.4.7-warsaw1（2026-12-18）

修复共存模式下重启后 AirDrop 打不开的问题。

### 根因

共存开启后 `saved.env` 跨重启残留；开机时 `bootstrap.sh` 调用 `radio.sh restore`，
旧 boot 分支在 Wi-Fi 服务尚未就绪时执行 `cmd wifi set-wifi-enabled enabled`，
该命令失败并在 `set -e` 下中止 restore 与 bootstrap，导致 supervisor/XosBridge
没有启动（`state/status` 停在 `RESTORING`，XOS 服务 `not found`）。

### 修复

- `restore()` 旧 boot 分支不再调用 `cmd wifi`，只清理旧会话状态、恢复 stock
  驱动/固件并置 `STOCK_RESTORED`，把 Wi-Fi 连接交给系统初始化；
- `restore_stock_settings()` 的 `cmd wifi` 与最终状态校验改为容错告警，不再因
  开机瞬间 Wi-Fi 服务未就绪而中断恢复；
- `bootstrap.sh` 在 restore 失败时清理残留 `saved.env`，避免 Verify 失败禁用模块；
- `module.prop` 升到 `0.4.7-warsaw1`（versionCode 21）。

### 验证

- 共存开启状态下重启：bootstrap 成功、`STOCK_RESTORED` → `IDLE_READY`，
  XOS 服务 `found`，共存 standby 就绪（`pt_sta_coexist=Y`），Wi-Fi 连接 Dxx 5180MHz；
- 重启后打开 AirDrop：`XOS_READY` 页面保持、Wi-Fi 保持连接；退出后 `IDLE_READY`
  且服务仍 `found`，PT 会话保留；
- 共存模式下再次打开/退出 AirDrop：Wi-Fi 不断链（沿用 v0.4.6 验证结果）。

## v0.4.6-warsaw1（2026-12-18）

调整实验性 AirDrop + Wi-Fi 共存策略：AirDrop 使用期间 Wi-Fi 不断链。

### 变更

- 共存开关开启后，切到 `IDLE_READY` 时就预先切换到自定义 qca（`pt_sta_coexist=1`）
  并挂载 EZIF 固件，恢复 `vendor.cnd` / `vendor.wifi_hal_legacy` 让普通 Wi-Fi
  连接在自定义驱动上；这一步只重连一次 Wi-Fi（开启开关或重启后）；
- `radio.sh enter` 在共存栈就绪时不再关闭 Wi-Fi / 不重载驱动，只激活 PT、wonder、
  owly-xosd；AirDrop 页打开期间 Wi-Fi 保持连接；
- 退出 AirDrop 时（`leave`）在共存模式下保留 PT/wonder/owly 会话（`COEXIST_HOLD_SESSION`），
  后续再次打开 AirDrop 直接复用会话，不再断 Wi-Fi；关闭开关、停止 backend 或重启时
  才恢复原厂 qca 与固件（恢复时 Wi-Fi 重连一次）；
- `coexist.sh on` 会立即预热共存驱动并返回 `NOTE_PREPARED`，`off` 会恢复原厂驱动并重载
  stock idle；WebUI 文案同步更新。

### 验证

- 开启开关（stock idle → 共存 standby）：约 4s，`NOTE_PREPARED=1`，`IDLE_READY`，
  `pt_sta_coexist=Y`，Wi-Fi 连接 Dxx 5180 MHz；
- 共存 standby 下多次打开/退出 AirDrop：`XOS_READY` 保持、Wi-Fi 保持连接，
  连续 ping 网关 80/80、0% 丢包，`REASON_DEAUTH_NETWORK_LEAVING` 增量为 0；
  退出后 5s idle grace 进入 `IDLE_READY` 且 PT 会话保留，再次打开立即恢复 `XOS_READY`；
- 关闭开关：约 8s 恢复 stock qca、原厂 amss20 哈希、stock idle 与 Wi-Fi，服务仍 `found`；
- 未验证：共存常驻期间 Mac 实际文件传输未重跑；2.4 GHz STA 共存未实机测试。

### 限制/权衡

- 共存 standby 预热和关闭开关/重启时各会重连一次 Wi-Fi；AirDrop 打开/退出期间不断链；
- 第一次 AirDrop 会话后 PT 常驻，期间普通 Wi-Fi 数据连接可继续用，但硬件 PASSTHRU
  并发下 Wi-Fi 扫描/漫游可能失败；需要恢复扫描能力可关闭共存开关或重启；
- 5 GHz 需要 `org.annibale.xoscoexist` Hook 在 Vector/LSPosed 启用（作用域：小米互传）；
- 仅支持 2.4 GHz 或非 DFS 5 GHz（5180–5240 / 5745–5825 MHz），其他频段回退独占。

## v0.4.5-warsaw1（2026-12-18）

新增实验性 AirDrop + Wi-Fi 共存开关，并把退出 AirDrop 的恢复缓冲改为 5 秒。

### 新增

- 模块 WebUI（KernelSU 管理器内打开模块 WebUI）提供“实验性：AirDrop 与 Wi-Fi 共存”开关，
  也可用命令行：`sh /data/adb/modules/warsaw_airdrop/coexist.sh on|off|status`；
- 开启后 `radio.sh enter` 以 `pt_exclusive=0 pt_sta_coexist=1 pt_coex_5g_override=1`
  加载自定义 qca，先恢复 `vendor.cnd` / `vendor.wifi_hal_legacy` 和 Wi-Fi 连接，再激活 PT，
  会话期间保留普通 Wi-Fi（支持 2.4 GHz 与非 DFS 5 GHz 5180–5240 / 5745–5825 MHz）；
- 模块新增可选 Hook `org.annibale.xoscoexist`（`companion/AirDrop-Coexist-Hook.apk`）：
  共存开关开启时让小米互传看到 2.4 GHz 频率，避免其 `WifiConflictManager` 在 5 GHz STA 下
  主动断开 Wi-Fi；安装器会安装并尝试通过 `vector-cli` 启用并设置小米互传作用域；
- `XosBridge` 空闲恢复缓冲从 10 秒调整为 5 秒（`XOS_IDLE_GRACE_SEC=5`）。

### 验证

- 驱动层共存路径：`pt_sta_coexist=Y`、`pt_coex_5g_override=Y`，`XOS_READY` 期间
  `wlan0` 保持连接 Dxx 5180 MHz，网关 ping 2/2；
- 小米互传完整路径（5 GHz Dxx 5180 MHz，Hook 已启用）：AirDrop 页保持前台并进入
  `XOS_READY`，Wi-Fi 一直保持连接并 ping 通，持续观察 15 秒以上仍为 `XOS_READY`；
- 退出恢复：独占模式约 9 秒回到 `IDLE_READY` 且 Wi-Fi 重连（5 秒缓冲 + 约 4 秒恢复）；
  共存模式约 12 秒（5 秒缓冲 + 驱动切换与 Wi-Fi 重连）；
- 未验证：共存模式下 Mac 端实际文件传输未重跑；2.4 GHz STA 共存与其它 5 GHz 信道未实机测试。

### 限制

- 共存模式需要 Wi-Fi 已连接在 2.4 GHz 或 5180–5240 / 5745–5825 MHz；否则自动回退独占模式；
- 5 GHz 共存需要 `org.annibale.xoscoexist` 在 Vector/LSPosed 中启用（作用域：小米互传）；
  WebUI 会显示 Hook 状态；
- 实验功能：进入/退出会话时驱动仍需短暂切换并重连 Wi-Fi。

## v0.4.4-warsaw1（2026-12-18）

修复重启后 AirDrop 页面打不开 / 打开后立即被关闭的问题。

### 根因

- 定时 `pm enable AirDropShareTrampolineActivity` 在 AirDrop 页前台时触发
  `PACKAGE_CHANGED`，AMS 的 `cleanupDisabledPackageComponentsLocked` 把小米互传任务
  结束（`wm_finish_activity ... disabled-package`）；
- 小米互传（`platform_app_36`）查询 XOS 服务需要 SELinux
  `allow platform_app_36 default_android_service service_manager { find }`；
  KernelSU 3.3.1 运行时 `sepolicy patch` 虽然修改了内核策略，但没有让
  servicemanager 的 libselinux 用户态 AVC 缓存失效，先前的 `SELinux denied`
  会被缓存，导致后续一直提示服务不可用。

### 修复

- 新增 `module/sepolicy.rule`，由 KernelSU 在 post-fs-data 阶段提前加载 allow 规则，
  在任意进程产生拒绝缓存之前生效；
- `supervisor.sh` 的 `pm enable` 改为 `enable_trampoline` 守卫：有 `saved.env`、
  状态为 `ENTERING`/`XOS_READY`/`RESTORING`，或 AirDrop 页位于前台时跳过；
- `action.sh` 直接启动 `AirDropCtaGateActivity`（`com.miui.mishare.action.AIRDROP_SETTING_GATE`），
  不再依赖 trampoline / `pm enable`；
- `module.prop` 升到 `0.4.4-warsaw1`（versionCode 18）。

### 验证

- 干净重启后自动 bootstrap/supervisor：`EARLY_BOOT_PASS`、`IDLE_READY`、
  `service check ...: found`；
- 打开 AirDrop 页：`XOS_READY`，页面保持前台，`AirDropServer` 绑定 `xos0:39321`，
  无 `SELinux denied`，持续 35 秒跨过 supervisor 定时检查仍保持 `XOS_READY`；
- `action.sh` 直接启动 AirDrop 页并进入 `XOS_READY`；
- 退出页面：恢复 `IDLE_READY`，Wi-Fi 重连 `Dxx`，ping 网关 2/2 成功；
- Mac 端实际传输本轮未重新执行。

## v0.4.3-warsaw1（2026-12-18）

修复重复进入会话的误判，并做体积/性能优化。

### 修复

- `radio.sh enter` 的 stock 固件校验原在“已有会话恢复”分支之前；已有会话时
  EZIF 以 bind mount 覆盖 `amss20.bin`，会被误判为 `FIRMWARE_UNSUPPORTED`
  并拆掉正在运行的会话，导致手机端暂时发现不了 Mac、Mac 侧也丢失设备。
  现将校验移到恢复分支之后，只对新会话检查 stock 固件；
- `kernel_ok` 不再包含固件哈希，避免 `leave/restore` 时把 EZIF 当 stock 固件
  而误进 `UNSUPPORTED_KERNEL`；
- 修复 v0.4.1 中 `compat/lib.sh` 变量覆盖 bootstrap 运行时目录的问题（v0.4.0
  开机 supervisor 不启动）。

### 优化

- `wonder.ko` 1.5M→89K、`houji_wonder_bridge.ko` 247K→46K（`llvm-strip --strip-debug`，
  代码段/数据段大小不变），`owly-xosd` 1.8M→1.1M，`wonder-init` 22K→21K；
  公开 zip 6.9 MB → 5.7 MB；
- `radio.sh` 每次调用不再重复哈希 22 MB payload；`kernel_ok` 只校验 stock qca
  与可选 config 哈希，payload 由 `installation.sha256` 一次性校验；
  `enter` 中重复的 stock/set 校验已删除。

### 验证

- 设备 v0.4.3：`enter` 约 3s 到 `XOS_READY`；重复 `enter` 1s 保持 `XOS_READY`
  且不拆会话；`leave` 约 3s 回 `IDLE_READY`，Wi-Fi 重连并可 ping 通网关；
- stripped 的 wonder/bridge/owly 正常加载，`xos0` 与 mDNS 广播正常。

## v0.4.1-warsaw1（2026-12-18）

修复 v0.4.0 开机后 AirDrop 后端不启动的问题。

### 根因

`compat/lib.sh` 的 `compat_kernel_set_ok` 直接把函数参数赋给全局 `root`，
覆盖了 `bootstrap.sh` 的 `root=/data/adb/warsaw-xos`。随后
`cat "$root/state/boot-guard.log"` 指向错误路径，在 `set -e` 下直接退出，
`backend-action.sh` 没有执行，xos 服务未注册，小米互传显示版本/服务异常。

### 修复

- `compat/lib.sh` 所有临时变量改为 `_compat_` 前缀；
- `bootstrap.sh` 在 `verify_package` 后重新固定 `root`，并在开机时清理
  `stop-supervisor` / `stop-broker`；
- `backend-action.sh start` 同时清理两个 stop 文件。

### 验证

- 设备上手动执行修复后的 bootstrap：`COMPATIBILITY_WARN`（仅 Zygisk 版本
  警告）→ `backend ready` → `NATIVE_SESSION_BRIDGE_READY`；
- `service check ...: found`，状态 `IDLE_READY`；
- AirDrop 实机传输待验证。

## v0.4.0-warsaw1（2026-12-18）

兼容性通用化，不改动任何驱动二进制。

### 变更

- 新增 `module/compat/`：`device.conf`、`app.conf`、`firmware.conf`、
  `kernels/index.conf`、`kernels/<id>.conf`；
- `verify.sh` 分级：设备/root 框架为硬性 `INSTALL_REJECTED`，
  系统/vendor/内核/MIShare/固件漂移为 `COMPATIBILITY_WARN`；
- `early-guard.sh` 只硬校验设备身份，未收录内核不再禁用模块；
- `radio.sh` 按内核集解析驱动，未收录或 stock qca 不匹配时
  `enter` 返回 `KERNEL_SET_UNSUPPORTED`，`idle` 不加载模块；
- `supervisor.sh` 在有限模式下跳过 `radio idle`，仍注册 xos 服务；
- `backend-action.sh` 拷贝 `compat/` 到运行时目录；
- `module.prop` 升到 `0.4.0-warsaw1`（versionCode 14）。

### 未变

- payload（qca / wonder / bridge / owly / 固件）未重编；
- 已收录组合仍要求内核 `6.6.118-ab16143355`、原厂 qca `af029724…`、
  MIShare `94b8c891…`、amss20 `3044b0b5…` 才能激活。

### 验证

- 本地：脚本语法、profile 解析、驱动集自检、打包哈希链通过；
- 待实机：安装、有限模式、已收录组合 `COMPATIBILITY_PASS`。

## v0.3.7-warsaw1（2026-12-15）

适配 K90U OTA 后的 `OS4.0.11.0.XHPCNXM`。

### 变更

- 系统校验：`OS4.0.8.0.XHPCNXM` → `OS4.0.11.0.XHPCNXM`；
- vendor 校验：`OS4.0.5.1.XHPCN` → `OS4.0.10.1.XHPCN`；
- 原厂 qca 哈希：`8c9a5142…` → `af029724…`（`verify.sh`、`radio.sh`）；
- MIShare：5.5.0 → 5.5.1_20261126_2148（`94b8c891…`）；
- `module.prop` 版本升到 `0.3.7-warsaw1`（versionCode 13）。

### 未变

- 内核仍是 `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`，
  设备 `/proc/config.gz` 与构建用 `.config` 逐项一致（仅编译器版本差异）；
- 原厂 amss20 仍是 `3044b0b5…`；
- payload（qca / wonder / bridge / owser）未重编。

### 验证

- 设备安装预检 `COMPATIBILITY_PASS`；
- 包内 `files.sha256` 全量校验通过；
- 实机 AirDrop 传输待刷入后验证。

## v0.3.6-warsaw1（2026-11-21）

首个可用版本。

### 功能

- 基于 annibale-AirDrop v0.3.6 适配 K90U（warsaw / OS4.0.8.0.XHPCNXM）；
- KernelSU 模块，开机自启；
- xos AIDL 服务（XosBridge）；
- 自定义 qca 驱动 + bridge + wonder + S24U EZIF 固件；
- Vector / LSPosed 双兼容；
- 分享入口自动 `pm enable`；
- 支持外部固件导入或内置固件包。

### 修复

1. **模块加载整机复位**
   - 根因：编译配置与设备内核不一致；
   - 修复：用设备 `/proc/config.gz` 重建 `modules_prepare`，重编 bridge 和 qca。

2. **`cnss_wonder_*` 符号 CRC 不一致**
   - 修复：qca 用 bridge 的 `Module.symvers` 重编，CRC 自然一致；
   - 不再需要手工修改二进制。

3. **wonder probe `-EINVAL`**
   - 根因：重编 wonder 与设备 mac80211 的 `struct ieee80211_ops` 不匹配；
   - 修复：保留 annibale 原版预编译 `wonder.ko`。

4. **原厂 qca 哈希校验错误**
   - `radio.sh` 仍校验 annibale 的 `b1148d70…`；
   - 修复：改为 K90U 的 `8c9a5142…`。

5. **vendor 版本校验错误**
   - `verify.sh` 期望 `OS4.0.8.0.XHPCN`；
   - 实际 vendor 是 `OS4.0.5.1.XHPCN`；
   - 修复：按实际值校验。

6. **分享入口被系统禁用**
   - OS4.0.8 会把 `AirDropShareTrampolineActivity` 置为 disabled；
   - 修复：supervisor 启动时和每 30 秒 `pm enable`，`action.sh` 拉起前也执行。

7. **损坏的 `saved.env` 导致 restore 失败**
   - 崩溃后快照可能变成全 0；
   - 处理：删除 `state/saved.env` 后重新 `radio.sh restore`。

### 验证

- Mac → K90U：100 MB / 1 GB 完整接收，SHA-256 一致；
- K90U → Mac：发送成功；
- 开机自启、5 轮生命周期、`wire_506_passthru_ampdu=1`；
- 安装预检 `COMPATIBILITY_PASS`。

### 已知问题

- 仅验证 `OS4.0.8.0.XHPCNXM`；
- 未验证 iPhone 双向、取消、锁屏、长时间压力；
- 速度未做精确计时；
- 系统 OTA 后需要重新适配。

## v0.3.6-warsaw1 之前的探索（已归档）

- 直接用 houji 的 6.1.68 覆盖层移植：不可行，内核 ABI 不同；
- 手工修 CRC：只能解决符号解析，不是复位根因；
- 固件隔离实验：证明复位与固件无关；
- 误判为 SMMU/硬件复位：实际是内核 Oops，日志在 blackbox 分区。

这些结论已合并到 [IMPLEMENTATION.md](IMPLEMENTATION.md) 和
[BUILDING.md](BUILDING.md)。