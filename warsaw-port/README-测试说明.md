# K90U (warsaw) AirDrop 测试包说明

这个包以 `RyanChanUnknown/annibale-AirDrop` v0.3.6 为基线，针对 REDMI K90
Ultra（warsaw / M332BF）移植。v0.4.0 起安装器和开机 Guard 改为按内核指纹
匹配驱动：**未收录的 HyperOS / 内核也能安装，但 AirDrop 后端保持不激活，
普通 Wi-Fi 不受影响。** v0.4.17 AirDrop 接收跟随小米互传“所有人（10 分钟）”开关、移除 app 私有磁贴、共存模式热点自动回退原厂驱动；v0.4.16 修复发现加速触发时序（周期重试 mDNS 查询）；v0.4.15 固件自动获取（三星官方 FUS，约 5 MB，安装/开机/WebUI 均可）+ 开机看门狗（异常自动安全模式、连续异常自禁用，保证能开机）；v0.4.14 合并共存 Hook 到 K90 Ultra（不再需要第二个 APK，旧 org.annibale.xoscoexist 自动卸载）；v0.4.13 卸载脚本清理全部残留并保留 Download 固件；v0.4.12 共存常驻 30 秒无操作自动降回 standby；v0.4.11 修复共存常驻时断 Wi-Fi 后搜不到 5GHz；v0.4.10 修复点击图标提示“无法打开接收页面”并更新简洁平面图标/改名 K90 Ultra；v0.4.9 重做应用图标并重新签名兼容 APK；v0.4.8 修复关闭/开启共存开关后立即打开 AirDrop 时的并发问题；v0.4.7 修复共存模式重启后 AirDrop 打不开；v0.4.6 共存策略为预加载驱动并常驻会话，AirDrop 使用期间 Wi-Fi 不断链；
并精简
驱动/工具调试符号。

## 版本与状态

| 项目 | 状态 |
|---|---|
| OS4.0.8.0.XHPCNXM | 实机验证：双向传输、开机自启、Wi-Fi 恢复 |
| OS4.0.11.0.XHPCNXM | 安装预检 `COMPATIBILITY_PASS`，AirDrop 实机传输待验证 |
| v0.4.15 固件自动获取 + 看门狗 | 设备验证：`fwfetch` 8.3s 下载并校验成功、与参考固件逐字节一致；`fetch-firmware.sh --force` 自动获取并安装成功；看门狗状态机（正常/干净重启/异常→安全模式/再次异常→自禁用/重新启用）验证通过 |
| v0.4.14 Hook 合并与清理 | 设备验证：仅保留 `org.annibale.xoscompat`（K90 Ultra），升级安装自动移除旧 `org.annibale.xoscoexist`；卸载后无 `/data/adb/warsaw-xos`、APK 与临时文件残留，Download 固件保留 |
| v0.4.12 共存空闲 | 设备验证：退出 AirDrop 30 秒后自动 `standby` 释放 PT/wonder/owly；关闭 Wi-Fi 场景 restore 后保持 Wi-Fi 关闭 |
| v0.4.11 5GHz 扫描修复 | 设备验证：共存常驻时关闭/重开 Wi-Fi 后 5GHz 扫描恢复正常，STA 重连 5 秒后自动重新预热共存 |
| v0.4.10 入口修复 | 设备验证：重启后多次从桌面图标进入接收页成功进入 `XOS_READY`，转发器组件保持启用，无 `ActivityNotFoundException`；图标/名称已在应用信息页确认 |
| v0.4.9 图标更新 | 设备验证：应用信息页显示新自适应图标（蓝青渐变 + 白色弧波），版本 0.4.6；模块安装成功，待重启激活 |
| v0.4.8 并发修复 | 设备验证：预热/恢复进行中立即打开 AirDrop 成功进入 `XOS_READY`（过渡期屏蔽 Wi-Fi 瞬断）；AirDrop 页打开时关闭共存并重开正常；并发 on/off 串行恢复原厂与 Wi-Fi |
| v0.4.7 重启修复 | 设备验证：共存开启状态重启后 `IDLE_READY`、XOS 服务 `found`、AirDrop 正常打开并保持 Wi-Fi |
| v0.4.6 共存常驻 | 设备验证：开关预热后多次 AirDrop 进出 `XOS_READY`，Wi-Fi 保持连接，连续 ping 80/80 0% 丢包、0 次 deauth；关闭开关约 8s 恢复原厂与 Wi-Fi |
| v0.4.5 共存实验 | 设备验证：5GHz（Dxx 5180MHz）共存会话 `XOS_READY` 期间 Wi-Fi 保持连接并 ping 通；退出恢复约 12s；未验证 Mac 实际传输与 2.4GHz 共存 |
| v0.4.4 修复 | 设备验证：干净重启自启、`IDLE_READY`、打开 AirDrop 页 `XOS_READY` 并稳定保持、退出后 Wi-Fi 恢复 |
| v0.4.3 通用兼容层 | 设备验证：`enter`/重复 `enter`/`leave`、Wi-Fi 恢复、stripped 驱动加载、`IDLE_READY`；AirDrop 传输待验证 |
| v0.4.1 / v0.4.0 | 已废弃：开机 supervisor / 会话切换问题，请使用 v0.4.14 |
| iPhone ↔ K90U 双向 | 未验证 |

> v0.4.8 的驱动二进制与 v0.3.7 相同（仅去除调试符号），功能逻辑见 CHANGELOG。

## 包里有什么

- 小米互传的 AirDrop 后端（KernelSU 模块）
- 预编译的 `qca_cld3_kiwi_v2.ko`、`wonder.ko`、`houji_wonder_bridge.ko`
- `owly-xosd`、`wonder-init`、XosBridge
- LSPosed 兼容 APK（`org.annibale.xoscompat`，包名保持不变）
- `module/compat/`：设备、内核、MIShare、原厂固件白名单

公开包**不含**三星 S24 Ultra EZIF 固件，需要单独准备。

## 兼容策略

硬性条件只有设备和 root 环境：

```text
warsaw / M332BF / SM8750 / sun / qcom / arm64
Android SDK >= 37
KernelSU/SukiSU + Vector 或 LSPosed + Zygisk
```

其余版本信息放在 `module/compat/`：

```text
device.conf                          设备硬性指纹
app.conf                             MIShare 已知 APK 哈希
firmware.conf                        原厂 amss20 已知哈希
kernels/index.conf + kernels/<id>.conf  内核驱动集
```

行为：

| 情况 | 安装 | AirDrop 后端 | 普通 Wi-Fi |
|---|---|---|---|
| 全部已知 | 通过 | 激活 | 正常 |
| 内核未收录，或 stock qca / 固件不匹配 | 成功（WARN） | 不激活 | 不受影响 |
| MIShare 未收录 | 成功（WARN） | 内核匹配时仍尝试 | 不受影响 |
| 设备/SoC/SDK/root 框架不符 | `INSTALL_REJECTED` 中止 | — | — |

已收录：

```text
内核      6.6.118-android15-8-g0908354dac1b-ab16143355-4k
OS4.0.11  stock qca af029724… / MIShare 5.5.1_20261126_2148
OS4.0.8   stock qca 8c9a5142… / MIShare 5.5.0_20261029_1004
固件      3044b0b5…
```

OS4.0.8 与 OS4.0.11 的 stock qca 与自编驱动共有 555 个导入符号 CRC 完全一致，
所以共用同一套驱动。

## 测试前必须准备

1. **KernelSU / SukiSU** 已安装并正常工作；
2. **Vector 或 LSPosed** 任一已安装并运行，Zygisk 已启用；
3. **小米互传**：`5.5.1_20261126_2148` 或 `5.5.0_20261029_1004`；
4. **三星 S24 Ultra EZIF 固件**（v0.4.15 起自动获取，无需手动准备）：
   - 安装时自动从三星官方 FUS 下载约 5 MB 并校验；失败不中止安装，开机后后台补拉；
   - 也可在 WebUI 点「自动获取固件」，或 `sh /data/adb/modules/warsaw_airdrop/fetch-firmware.sh [--force]`；
   - 仍支持手动放置 `/sdcard/Download/s24u-amss20.bin`
     （SHA-256 `37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f`）

## 安装

1. 退出“与 Apple 设备互传”页面，等普通 Wi-Fi 恢复；
2. 在 KernelSU 管理器刷入
   `warsaw-AirDrop-KernelSU-v0.4.17-warsaw1.zip`；
3. 安装器会硬校验设备/SoC/SDK/root 框架；版本类不匹配只输出 `WARN:`，
   不再直接中止；
4. 安装成功后重启；
5. 在 Vector / LSPosed 中启用“K90 Ultra”（作用域只选“小米互传”）；
6. 控制中心添加“接收 Apple 文件”磁贴（模块会自动尝试添加）。

旧版 v0.3.7 可保留作为回退包。

## 验证与状态

```sh
adb shell su -c 'cat /data/adb/warsaw-xos/state/status'
adb shell su -c 'cat /data/adb/warsaw-xos/state/compat-warn'
adb shell su -c 'cat /data/adb/warsaw-xos/state/boot-guard.log'
adb shell su -c 'service check com.domestic.xoscomm.IDomesticXOsComm/default'
```

状态含义：

| 状态 | 含义 | 普通 Wi-Fi |
|---|---|---|
| `UNSUPPORTED_KERNEL` | 有限模式，驱动集不匹配 | 正常，完全不碰 |
| `IDLE_READY` | 后端就绪，bridge/wonder 已加载 | 正常可用 |
| `XOS_READY` | AirDrop 会话中，射频独占 | 会断开，设计行为 |
| `RESTORING` → `STOCK_RESTORED` | 退出会话，恢复原厂驱动 | 自动回来 |
| `RESTORE_FAILED` | 恢复失败，需要手动处理 | 可能异常 |

有限模式下 `sys.xos.exclusive` 保持 0，`radio.sh enter` 返回
`KERNEL_SET_UNSUPPORTED`，不会切换射频。

### 实验性 AirDrop + Wi-Fi 共存（v0.4.6）

模块 WebUI 可开关“实验性：AirDrop 与 Wi-Fi 共存”，或运行
`sh /data/adb/modules/warsaw_airdrop/coexist.sh on|off|status`（默认 off）。
开启后 `coexist.sh on` 会预热共存驱动；`on/off` 已串行化，切换进行中打开 AirDrop 会排队等待当前 radio 操作完成（切到自定义 qca + EZIF 并恢复 vendor Wi-Fi，Wi-Fi 重连一次），
之后 AirDrop 打开/退出只启停 PT/wonder/owly，不再断 Wi-Fi；退出后保留 PT 会话供下次复用，
关闭开关/重启才恢复原厂驱动（Wi-Fi 重连一次）。支持 2.4GHz / 5180–5240 / 5745–5825 MHz，
其他情况回退独占。5GHz 需要 `K90 Ultra`（`org.annibale.xoscompat`）在 Vector/LSPosed 中启用
（作用域：小米互传；共存 Hook 自 v0.4.14 起已合并进该应用），`coexist.sh status` 显示 `HOOK_STATUS`。
权衡：PT 常驻期间普通 Wi-Fi 数据可用，但扫描/漫游可能受限；退出恢复缓冲保持 5 秒。
v0.4.12 起退出 AirDrop 后 PT 会话只保留 30 秒，超时自动回到低功耗 standby（释放 PT/wonder/owly，Wi-Fi 重连一次；下次打开 AirDrop 数秒内重新激活）。

**共存模式与 5GHz 扫描（v0.4.11 修复）**：常驻会话期间 PT 占用 5GHz 149 信道，如果此时 STA 断连
（开关 Wi-Fi、掉线），自定义驱动无法扫描 5GHz（`START_FAILED`，只剩 2.4GHz）。v0.4.11 起 supervisor
检测到“Wi-Fi 开着但 STA 未关联”连续 3 秒会自动 `restore` 回原厂驱动恢复 5GHz 扫描/重连，
STA 重新连接稳定 5 秒后再自动重新预热共存待机；用户主动关闭 Wi-Fi 时不会触发。

## 传输速度实测（2026-12-18）

测试文件：1 GiB（1,073,741,824 字节）；时间取发送开始到接收完成，速度 = 1024 MiB ÷ 秒。
“Wi-Fi 开/关”指发送端和接收端各自的 Wi-Fi 开关；K90U 开启 Wi-Fi 时 AirDrop 运行在共存模式，
关闭 Wi-Fi 时运行在独占模式。

| 发送端 | 接收端 | 1 GiB 耗时 | 平均速度 |
|---|---|---:|---:|
| K90U（Wi-Fi 关） | MacBook（Wi-Fi 开） | 1m08s | ≈15.1 MiB/s |
| K90U（Wi-Fi 开） | MacBook（Wi-Fi 关） | 50s | ≈20.5 MiB/s |
| iPad（Wi-Fi 开） | iPad Pro（Wi-Fi 开） | 47s | ≈21.8 MiB/s |
| iPad（Wi-Fi 关） | iPad Pro（Wi-Fi 关） | 21s | ≈48.8 MiB/s |
| iPad Pro（Wi-Fi 关） | MacBook（Wi-Fi 开） | 1m22s | ≈12.5 MiB/s |
| iPad Pro（Wi-Fi 关） | MacBook（Wi-Fi 关） | 17s | ≈60.2 MiB/s |
| K90U（Wi-Fi 关） | MacBook（Wi-Fi 关） | 27s | ≈37.9 MiB/s |

结论：

- 两端都关闭 Wi-Fi 最快：K90U → MacBook 27 s（≈37.9 MiB/s，约为 Mac Wi-Fi 开启时的 2.5 倍）；
- **MacBook 开 Wi-Fi 是最大瓶颈**：iPad Pro → MacBook 从 17 s 慢到 1m22s（约 4.8 倍），
  K90U → MacBook 从 27 s 慢到 1m08s（约 2.5 倍）；原因是 macOS `awdl0` 与普通 Wi-Fi
  共用射频并限制 AWDL 占空比（对比项目历史实验 `houji-airdrop/docs/airdrop/34-owly-xos-validation.md`）；
- 任一端 Wi-Fi 开启都会降速：iPad → iPad Pro 两端关闭 21 s，两端开启 47 s；
- K90U 开启 Wi-Fi 时为共存模式（Wi-Fi STA 与 AWDL PT 共用同一 5GHz 射频分时），
  大文件传输建议关闭共存开关（独占模式），并尽量关闭 Mac 的 Wi-Fi 或改用有线网络。

## 失败时怎么恢复

1. **Wi-Fi 异常**：结束 AirDrop 页面，等待自动恢复；或
   `adb shell su -c 'sh /data/adb/warsaw-xos/radio.sh restore'`；
2. **小米互传提示版本不对 / xos 服务 `not found`**：先
   `service check com.domestic.xoscomm.IDomesticXOsComm/default`；若不存在，
   删除 `state/stop-supervisor`、`state/stop-broker` 后运行
   `sh /data/adb/modules/warsaw_airdrop/backend-action.sh start`。
   v0.4.0/v0.4.1 的启动问题请升级 v0.4.15；
3. **重启后无限模式**：看 `state/compat-warn`，说明当前内核没有驱动集，
   普通 Wi-Fi 仍可用；
3. **无法开机/卡开机动画**：KernelSU 安全模式（开机按住音量下）禁用
   `warsaw_airdrop`，或删除 `/data/adb/modules/warsaw_airdrop` 后重启；
4. **安装被拒绝**：把 `INSTALL_REJECTED:` 后面的字段发出来。

## 已知风险（务必看）

- 这是**测试包**，不是 annibale 官方发布；
- 内核不匹配时模块不会加载自定义驱动，但强行去掉 `compat/kernels`
  的 stock qca 校验可能导致整机复位；
- 安装器会替换运行中的 WLAN 驱动（失败会自动尝试恢复原厂），请不要在
  需要稳定网络的场景下测试；
- 未收录版本属于“可安装、不可激活”，不是“已验证可用”；
- 公开包不含固件，由模块自动从三星官方获取并校验；含固件包仅限本地测试，不要公开分发；
- v0.4.15 看门狗：异常重启 1 次后下次启动进入安全模式（仅原厂 Wi-Fi），连续 2 次异常自动禁用模块，详情见 `state/boot-watchdog.log`。

## 出问题请提供

- 安装器完整输出；
- `adb shell su -c 'cat /data/adb/warsaw-xos/state/boot-guard.log'`；
- `adb shell su -c 'ls -l /data/adb/warsaw-xos/state && cat /data/adb/warsaw-xos/state/*'`；
- `adb shell su -c 'dmesg | tail -100'`；
- `adb shell su -c 'logcat -d | grep -iE "xos|airdrop|wonder"'`。