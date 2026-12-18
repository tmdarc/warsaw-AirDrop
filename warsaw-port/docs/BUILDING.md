# 构建与复现（warsaw-port）

本仓库已包含发布所用的预编译二进制与已签名兼容 APK，普通用户/打包者无需重编驱动或 APK。
下列命令均以**仓库根目录**为当前位置（即 `warsaw-port/` 的上一级）。

## 1. 重新打包模块（公开包，不含固件）

```sh
cd warsaw-port
python3 package.py
```

输出 `warsaw-port/dist/warsaw-AirDrop-KernelSU-v0.4.14-warsaw1.zip`。
`package.py` 会校验 `payload/installation.sha256`、重新生成 `files.sha256`、检查固件哈希
（缺省不嵌入固件）并写入固定时间戳；从干净仓库打包得到的 SHA-256 与 Release 一致。

仅供本地测试的含固件包（**不要上传公开**）：

```sh
python3 package.py --firmware ../src/s24u-amss20.bin
```

## 2. 编译兼容 APK（`org.annibale.xoscompat`，应用名 K90 Ultra）

需要 JDK 17+、Android SDK `platforms/android-36`、`build-tools/36.0.0`
（脚本默认使用 `$ANDROID_HOME` 或 `~/Library/Android/sdk`，支持 macOS/Linux/Windows）：

```sh
python3 app/build.py
```

产物：`app/build/Annibale-XOS-Compat-v0.4.8-Native.apk`（versionCode 12）。
签名私钥不在仓库；首次运行会用 `keytool` 在 `app/build/module-test.jks` 生成本地测试密钥。
新签名不能覆盖官方 Release 的 APK，需先 `pm uninstall org.annibale.xoscompat` 再安装，
并在 Vector/LSPosed 中重新启用（作用域：小米互传）。

## 3. 获取 S24U EZIF 固件

```sh
python3 firmware/get_amss20.py --push
```

脚本从三星官方 FUS 服务读取固定 `S928BXXU6EZIF` 包中的片段，本地还原并校验：

```text
37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f
```

详见 `firmware/README.md`。固件不放入公开包/Release。

## 4. 重新编译内核模块（qca / bridge / wonder）

仓库保留源码与构建参考，但**不包含完整内核源码树和构建机环境**：

- WLAN 驱动源码：`driver/k90-wlan/`（MiCode `annibale-w-oss` 基线 + `driver/k90-wlan-current.patch`）
- bridge / wonder 源码：`driver/houji-support/bridge`、`driver/houji-support/wonder`
- 参考构建脚本：`driver/build-reference/build-passthru.sh`、`build-stock.sh`、
  `audit_wlan_ko.py`、`write_reference_symvers.py`
- 固定上游提交见 `upstream-lock.json`（ACK 内核 `0908354dac1b…`、Xiaomi 内核头
  `f66f8c8b…`、WLAN `55250c04…`）

完整复现需要自行准备：

1. ACK 6.6.118 内核源码（`upstream-lock.json` 中的 android_common_kernel commit）；
2. 与目标设备一致的内核配置：`adb shell 'su -c "zcat /proc/config.gz"' > device.config`；
3. Linux（arm64 或交叉）构建环境、clang 18/lld/pahole 及 Xiaomi 内核头文件 / dataipa 头文件；
4. 按 `driver/build-reference/build-passthru.sh` 的顺序：
   `modules_prepare` → 编译 `driver/houji-support/bridge`（产出 `Module.symvers`）→
   以该 `Module.symvers` 为 `KBUILD_EXTRA_SYMBOLS` 编译 `driver/k90-wlan/qcacld-3.0`；
5. 用 `driver/build-reference/audit_wlan_ko.py` 与同机型原厂 `qca_cld3_kiwi_v2.ko` 核对导入 CRC、
   KCFI 类型 ID 与入口/退出重定位，并实机验证。

说明：`build-passthru.sh` 中的 `/var/tmp/codex-k90` 是原构建机路径，需要按实际环境调整；
`wonder.ko` 默认使用 annibale 预编译版本（重编需与设备 mac80211 `struct ieee80211_ops` 布局完全一致）。

### 新增内核驱动集

1. 用新内核的 `/proc/config.gz` 重编三个 `.ko`；
2. 计算哈希，新建 `warsaw-port/module/compat/kernels/<id>.conf`：
   - `kernel_release`、`vermagic`、`qca_sha` / `bridge_sha` / `wonder_sha`；
   - `stock_qca_sha`（可多个，空格分隔）、`config_sha`（可选）；
3. 在 `warsaw-port/module/compat/kernels/index.conf` 增加 `id=<id>`；
4. 重新打包并在真机验证。安装器、开机 Guard 和 `radio.sh` 无需改动。

## 5. native / 用户态组件

- `owly-xosd`、`wonder-init` 等源码在 `upstream/houji/native/`，构建入口在
  `upstream/houji/runtime/owly-xos/build-native.sh`、`build.sh`（需要 Rust
  `aarch64-linux-android` target 与 Android NDK）；
- `runtime-reference/XosBridge.java` 是当前 `warsaw-port/module/payload/xos-bridge.zip`
  的上游参考源码（使用 Android SDK `javac`/`d8` 构建）；
- 这些预编译产物已随仓库提供，正常打包无需重建。

## 6. 常见问题

| 现象 | 原因 | 处理 |
|---|---|---|
| `insmod` 后整机复位 | 构建配置与设备不一致 | 必须用设备 `/proc/config.gz` |
| `disagrees about version of symbol cnss_wonder_*` | qca 与 bridge 不是同一份 symvers | 用 bridge 的 `Module.symvers` 重编 qca |
| wonder probe `-EINVAL` | wonder 与 mac80211 ABI 不一致 | 使用 annibale 预编译 wonder |
| 安装被拒绝 | 设备/root 环境/会话状态不满足 | 看 `INSTALL_REJECTED:` 字段 |
| 新 APK 无法覆盖安装 | 签名不同 | 先卸载旧版再安装 |
