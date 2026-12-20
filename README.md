# warsaw-AirDrop

REDMI K90 Ultra（`warsaw` / M332BF）的原生小米互传 AirDrop 后端移植，基于
[RyanChanUnknown/annibale-AirDrop](https://github.com/RyanChanUnknown/annibale-AirDrop)。

当前版本：**模块 v0.4.18-warsaw1**（KernelSU 模块，公开包不含固件，安装时/开机后自动从三星官方 FUS 获取），兼容 APK
`org.annibale.xoscompat` **0.4.10**（应用名 `K90 Ultra`）。

> **v0.4.18**：回退 v0.4.17 的“AirDrop 跟随小米互传开关（`ReceiveWindow`）”，恢复 app 私有磁贴“接收 Apple 文件”（点击走 `ControlActivity` 打开原生接收页）。
> **v0.4.17**：共存模式遇到热点自动回退原厂驱动，热点关闭后自动恢复共存（保留）。
> **v0.4.16**：修复 AirDrop 发现偶尔长时间无结果：`owly-xosd` 的 mDNS 发现加速触发改为对端在线期间周期重试（原实现只在 `peer_up` 时触发一次，MiShare 的 mDNS 尚未就绪时会丢失）；
> **v0.4.15**：固件自动获取（`payload/fwfetch` 原生工具 + `fetch-firmware.sh`，安装/开机后台/WebUI 一键从三星官方 FUS 下载约 5 MB 并校验，无需手动分发）+ **开机看门狗**（异常重启自动进入安全模式仅保留原厂 Wi-Fi，连续异常自动禁用模块，保证能开机）；
> **v0.4.14**：合并共存 Hook 到 `K90 Ultra`（不再安装第二个 APK）；卸载脚本清理全部残留并保留
> `/sdcard/Download` 固件。
> **v0.4.13**：重写 `uninstall.sh`，卸载时停止服务、恢复原厂驱动并删除运行时/临时文件/配套 APK。
> **v0.4.12**：共存模式退出 AirDrop 30 秒后自动释放 PT/wonder/owly 回到低功耗 standby。
> **v0.4.11**：修复共存常驻期间 Wi-Fi 断连后搜不到 5GHz。
> **v0.4.10**：修复点击图标提示“无法打开接收页面，请确认已安装匹配版本的小米互传”，
> 图标改为简洁平面风格并改名 `K90 Ultra`。
> **v0.4.9**：重做应用图标并重新签名兼容 APK。

完整变更见 [warsaw-port/docs/CHANGELOG.md](warsaw-port/docs/CHANGELOG.md)。

## 下载

[Releases](https://github.com/tmdarc/warsaw-AirDrop/releases) 提供可直接交给
KernelSU / SukiSU 刷入的 ZIP，已集成兼容 APK。

公开包**不含**三星 S24 Ultra EZIF 固件。v0.4.15 起无需手动准备：安装时会自动从三星官方 FUS
服务器只下载约 5 MB 并校验 SHA-256 后安装；安装时无网络也没关系，开机后后台补拉，或在模块
WebUI 点「自动获取固件」，也可以手动执行
`sh /data/adb/modules/warsaw_airdrop/fetch-firmware.sh`。
仍支持把校验通过的 `s24u-amss20.bin` 直接放到 `/sdcard/Download/`（SHA-256 `37d40904…bc522f`）。

## 适用条件

硬性条件：

```text
warsaw / M332BF / SM8750 / sun / qcom / arm64
Android SDK >= 37（HyperOS 4）
KernelSU/SukiSU + Vector 或 LSPosed + Zygisk
```

已收录组合（`warsaw-port/module/compat/`）：

```text
系统      OS4.0.11.0.XHPCNXM（vendor OS4.0.10.1.XHPCN）
内核      6.6.118-android15-8-g0908354dac1b-ab16143355-4k
MIShare   5.5.1_20261126_2148 / 5.5.0_20261029_1004
原厂 qca  af029724… / 8c9a5142…
原厂 amss20 3044b0b5…
```

同一驱动集也覆盖 `OS4.0.8.0.XHPCNXM`（同上内核，555 个共同导入符号 CRC 审计）。

| 情况 | 安装 | 开机 | AirDrop 后端 | 普通 Wi-Fi |
|---|---|---|---|---|
| 内核、stock qca、固件、MIShare 都在已知列表 | 通过 | 正常 | 激活 | 正常 |
| 内核未收录，或 stock qca / 固件不匹配 | 成功（WARN） | 正常 | 不激活（有限模式） | 不受影响 |
| MIShare 未收录 | 成功（WARN） | 正常 | 内核匹配时仍尝试 | 不受影响 |
| 非 warsaw / SoC 不符 / root 框架缺失 | 拒绝 | — | — | — |

## 安装

1. 退出 AirDrop 页面；若开启过共存开关请先关闭，确认状态为 `STOCK_RESTORED`；
2. （可选）如已有 `s24u-amss20.bin` 可放到 `/sdcard/Download/`，否则模块会自动从三星官方获取；
3. KernelSU / SukiSU 管理器刷入 Release 中的
   `warsaw-AirDrop-KernelSU-v0.4.18-warsaw1.zip`；
4. **重启手机**；
5. 在 Vector / LSPosed 中启用 **`org.annibale.xoscompat`**（K90 Ultra），作用域只勾选“小米互传”
   （共存 Hook 已合并进该应用，无需第二个模块；旧版独立的 `org.annibale.xoscoexist` 会在升级时自动卸载）；
6. 接收文件：在控制中心点击「接收 Apple 文件」磁贴（或桌面「K90 Ultra」图标）打开 AirDrop 接收页，等待发现即可；退出接收页后自动停止并恢复 Wi-Fi。

`INSTALL_REJECTED:` 表示设备或 root 环境不满足，会中止安装；`WARN:` 不阻止安装，但会进入有限模式。

详细安装与排障见 [warsaw-port/docs/INSTALL.md](warsaw-port/docs/INSTALL.md)。

## 使用体验与模式

- **默认独占模式**：打开 AirDrop 时切换到修改版 qca 驱动 + EZIF 固件并关闭原厂 Wi-Fi，
  射频专属 AWDL；退出页面约 5 秒缓冲后自动恢复原厂驱动并重连 Wi-Fi（通常 10 秒内）。
- **实验性共存模式**（模块 WebUI 或 `coexist.sh on|off`）：AirDrop 期间保持 Wi-Fi 连接不断；
  退出后保留 PT 会话 30 秒（可秒开），超时自动释放 PT/wonder/owly 回到低功耗 standby
  （Wi-Fi 重连一次，下次打开 AirDrop 约 2–4 秒）。
  - 共存常驻期间 Wi-Fi STA 断连（如开关 Wi-Fi）时，v0.4.11 起自动退回原厂驱动恢复 5GHz 扫描，
    STA 重连稳定后自动重新预热共存；
  - 共存模式下 Wi-Fi STA 与 AWDL PT 共用同一 5GHz 射频分时，传输速度会明显下降；
  - 5GHz 需要将手机连接到 5180–5240 / 5745–5825 MHz 的非 DFS 信道，其他情况回退独占。

### 性能实测（1 GiB 文件，2026-12-18）

| 发送端 | 接收端 | 耗时 | 平均速度 |
|---|---|---:|---:|
| K90U（Wi-Fi 关） | MacBook（Wi-Fi 关） | 27s | ≈37.9 MiB/s |
| K90U（Wi-Fi 关） | MacBook（Wi-Fi 开） | 1m08s | ≈15.1 MiB/s |
| K90U（Wi-Fi 开/共存） | MacBook（Wi-Fi 关） | 50s | ≈20.5 MiB/s |
| K90U（共存模式） | MacBook | 约 60s 传 394 MB（取消） | ≈6.3 MiB/s |

Mac 开 Wi-Fi 会大幅拖慢 Mac→手机（macOS `awdl0` 与 Wi-Fi 共用射频）；大文件建议用独占模式。
更多数据见 [warsaw-port/docs/TESTING.md](warsaw-port/docs/TESTING.md)。

## 卸载

在 KernelSU 管理器卸载模块后，`uninstall.sh` 会停止服务并恢复原厂驱动，删除
`/data/adb/warsaw-xos/`、配套 APK（`org.annibale.xoscompat` / `org.annibale.xoscoexist`）
及 `/data/local/tmp` 临时文件；不会删除 `/sdcard/Download` 中的固件。

## 排障

```sh
adb shell 'su -c "cat /data/adb/warsaw-xos/state/status"'
adb shell 'su -c "cat /data/adb/warsaw-xos/state/compat-warn"'
adb shell 'su -c "cat /data/adb/warsaw-xos/state/boot-guard.log"'
adb shell 'su -c "cat /data/adb/warsaw-xos/state/boot-watchdog.log"'
adb shell 'su -c "cat /data/adb/warsaw-xos/state/firmware-fetch.log"'
adb shell 'su -c "cat /data/adb/warsaw-xos/state/supervisor.log"'
adb shell 'su -c "sh /data/adb/warsaw-xos/radio.sh restore"'
```

- 开机异常：v0.4.15 起看门狗会自动保护——异常重启 1 次后下次启动进入安全模式（仅原厂 Wi-Fi，
  状态 `SAFE_BOOT_ACTIVE`，重启即恢复重试），连续 2 次异常自动禁用模块（`state/boot-watchdog.log`）；
  也可用 KernelSU 安全模式（开机按住音量下）禁用模块，或删除模块目录中的 `disable` 后重试；
- 进入 AirDrop 报 `FIRMWARE_MISSING`：固件尚未获取，在 WebUI 点「自动获取固件」或运行 `fetch-firmware.sh`；
- 系统 OTA 更新内核后：旧驱动集不会加载，模块可开机、AirDrop 后端保持不激活、普通 Wi-Fi 正常；
  需用新内核的 `/proc/config.gz` 重编三个 `.ko` 并在 `compat/kernels/` 新增驱动集；
- 安装报 `Turn AirDrop OFF and restore stock Wi-Fi before installing`：先退出 AirDrop、关闭共存，
  等 `STOCK_RESTORED`；如仍有残留 `saved.env`，运行上面的 `radio.sh restore` 后重试。

## 从仓库复现

- **重新打包模块（无需固件）**：
  ```sh
  cd warsaw-port && python3 package.py
  ```
  仓库内已包含驱动/工具/APK 二进制，生成的 `warsaw-AirDrop-KernelSU-v0.4.14-warsaw1.zip`
  与 Release 的 SHA-256 一致（`096f78b0…`，实测可复现）。
- **重编兼容 APK**：需要 JDK 17+ 与 Android SDK（`platforms/android-36`、`build-tools/36.0.0`）：
  ```sh
  python3 app/build.py
  ```
  没有官方签名私钥时会生成本地测试密钥；新签名不能覆盖官方 APK，需先卸载旧版再安装。
- **重新获取固件**：手机上运行 `sh /data/adb/modules/warsaw_airdrop/fetch-firmware.sh [--force]`，或电脑上 `python3 firmware/get_amss20.py --push`（均从三星官方 FUS 拉取并校验哈希）。
- **重编内核模块（三个 `.ko`）**：源码与 ABI 参考在 `driver/` 下，但需自行准备 ACK 6.6.118
  内核源码（commit 见 `upstream-lock.json`）及完整头文件环境；详见
  [warsaw-port/docs/BUILDING.md](warsaw-port/docs/BUILDING.md)。

## 仓库结构

| 路径 | 内容 |
|---|---|
| `warsaw-port/module/` | KernelSU 模块、`compat/` 配置、payload 与兼容 APK |
| `warsaw-port/package.py` | 模块打包脚本（公开包 / 本地含固件包） |
| `warsaw-port/fwfetch/` | 设备端固件自动获取工具源码（内嵌 recipe，arm64 二进制在 `module/payload/fwfetch`） |
| `warsaw-port/README-测试说明.md` | 测试包安装、使用、恢复说明 |
| `warsaw-port/docs/` | 构建、安装、测试、实现与变更记录 |
| `app/` | `org.annibale.xoscompat`（K90 Ultra）源码与构建脚本；`app/coexist/` 为 v0.4.14 前的旧独立 Hook 源码（已合并，不再打包） |
| `driver/` | K90 WLAN 源码、bridge/wonder 源码与构建参考 |
| `firmware/` | S24U EZIF 固件获取脚本与位置索引 |
| `upstream/houji/`、`runtime-reference/` | 上游 native/XosBridge 参考源码 |
| `module/`、`docs/` | annibale 上游基线 |

## 已知限制

- iPhone ↔ K90U 双向、传输中取消、锁屏接收、长时间多轮发现尚未验证；
- 新内核需要新增 `compat/kernels/<id>.conf` 驱动集，未收录内核只能有限模式（普通 Wi-Fi 正常）；
- 不要绕过 `compat/kernels` 的 stock qca/固件哈希校验强行加载旧驱动，ABI 不匹配可能导致整机复位；
- 公开包不含三星 S24U 固件；v0.4.15 起由模块自动从三星官方服务器获取并校验，无需手动分发或二次分发含固件的包。

## 上游与许可

感谢 [RyanChanUnknown/annibale-AirDrop](https://github.com/RyanChanUnknown/annibale-AirDrop)、
[ha0xin/houji-airdrop](https://github.com/ha0xin/houji-airdrop)、
[AdenXie/pandora-airdrop](https://github.com/AdenXie/pandora-airdrop)、
[t4t5/owly](https://github.com/t4t5/owly)、[MiCode](https://github.com/MiCode)。

新增兼容及打包代码沿用 GPL-2.0-only；已有文件的版权与许可证声明优先。
各组件边界见 [NOTICE.md](NOTICE.md) 和 [LICENSES](LICENSES)。
