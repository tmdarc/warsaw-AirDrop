# K90U (warsaw) AirDrop 测试包说明

这个包是以 `RyanChanUnknown/annibale-AirDrop` v0.3.6 为基线、针对 REDMI K90 Ultra（warsaw / M332BF / OS4.0.11.0.XHPCNXM）改写的测试版。

## 包里有什么

- 原版小米互传的 AirDrop 后端（KernelSU 模块）
- annibale 预编译的 `qca_cld3_kiwi_v2.ko`、`wonder.ko`、`houji_wonder_bridge.ko`
- `owly-xosd`、`wonder-init`、XosBridge
- LSPosed 兼容 APK（`org.annibale.xoscompat`，包名保持不变）

## 已验证

### OS4.0.11.0（2026-12-15）

- 安装预检 `COMPATIBILITY_PASS`（机型、系统、内核、MIShare、原厂哈希、
  Vector/Zygisk、payload 完整性）；
- 设备 `/proc/config.gz` 与构建用 `.config` 一致，驱动 vermagic 匹配；
- AirDrop 实机传输待验证。

### OS4.0.8.0（2026-11-21）

- Mac → K90U：20 MB 文件完整接收，SHA-256 与 Mac 端一致；
- K90U → Mac：发送成功；
- 通过 KernelSU 正式刷入并重启，开机自启后无需手工操作即可传输；
- 退出 AirDrop 页面后原厂 Wi-Fi 自动恢复；
- `wire_506_passthru_ampdu=1` 固件能力位实测可用。

> K90U 的 OS4.0.x 会在会话结束后把互传的 `AirDropShareTrampolineActivity` 置为 disabled；
> 模块的 supervisor 和“动作”按钮会定期重新 `pm enable`，不需要手动处理。

## 测试前必须准备

1. **KernelSU / SukiSU** 已安装并正常工作
2. **Vector 或 LSPosed** 任一已安装并运行，Zygisk 已启用（模块会检查 `vectord` 或 `lspd`）
3. **小米互传 5.5.1_20261126_2148**（K90U 自带版本，哈希已匹配）
4. **三星 S24 Ultra EZIF 固件**（必须，否则安装会拒绝）：
   - 文件：`s24u-amss20.bin`
   - SHA-256：`37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f`
   - 放到手机 `/sdcard/Download/s24u-amss20.bin`
   - 没有的话，在电脑上运行 annibale 仓库的 `python firmware/get_amss20.py --push` 自动获取并推送

## 安装

1. 退出“与 Apple 设备互传”页面，等普通 Wi-Fi 恢复
2. 在 KernelSU 管理器里刷入 `warsaw-AirDrop-KernelSU-v0.3.7-warsaw1.zip`
3. 安装器会校验机型、系统、内核、固件、APK 哈希；任何一项不符会直接中止
4. 安装成功后重启
5. 在 Vector / LSPosed 中启用“K90 AirDrop”（作用域只选“小米互传”）
6. 控制中心添加“接收 Apple 文件”磁贴（模块会自动尝试添加）

## 测试项

- 文件管理/相册 → 分享 → “与 Apple 设备互传”，看能否发现 iPhone/Mac
- iPhone AirDrop → K90U，看接收页是否弹出并成功保存
- 发送 1 个小文件、1 张大图，核对文件完整性
- 退出后等待 Wi-Fi 自动恢复，确认普通上网正常

## 失败时怎么恢复

1. **Wi-Fi 异常**：结束 AirDrop 页面，等待 `radio.sh` 自动恢复；或重启手机
2. **无法开机/卡开机动画**：进入 KernelSU 管理器禁用 `warsaw_airdrop` 模块，或删除 `/data/adb/modules/warsaw_airdrop` 后重启
3. **安装被拒绝**：把安装器输出发我，特别是 `INSTALL_REJECTED:` 后面的字段

## 已知风险（务必看）

- 这是 **测试包**，不是 annibale 官方发布。K90U 的 WLAN 基线、2x2 DBS 策略表与 K90 不同，预编译 qca 模块可能在 K90U 上出现 Wi-Fi 异常或无法加载。
- 安装器会替换运行中的 WLAN 驱动（失败会自动尝试恢复原厂），请不要在需要稳定网络的场景下测试。
- 安装器对 `/proc/version` 只校验内核前缀（K90U 与 annibale 内核 build ID 相同），不再校验完整哈希；原厂 qca 模块哈希使用 K90U 实测值。
- LSPosed / Zygisk 版本不匹配只会警告，不阻止安装。

## 出问题请提供

- 安装器完整输出
- `adb shell su -c 'dmesg | tail -100'`
- `adb shell su -c 'ls -l /data/adb/warsaw-xos/state && cat /data/adb/warsaw-xos/state/*'`
- `adb shell su -c 'logcat -d | grep -iE "xos|airdrop|wonder"'`