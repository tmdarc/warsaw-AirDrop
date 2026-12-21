# 构建

## 0. 原则

**编译用的内核配置必须与目标设备完全一致。** 本项目曾因为用了不匹配的
`build-ack` 配置，出现 `insmod` 后整机冷复位。正确做法是直接取设备的
`/proc/config.gz` 作为 `.config`。

## 1. 环境

- Ubuntu 24.04 arm64（OrbStack / Docker 均可）
- clang 18 + lld + pahole
- ACK 6.6.118 源码
- warsaw WLAN 源码（已合入 annibale 的 `k90-wlan-current.patch`）
- dataipa 头文件
- annibale 的 bridge / wonder 源码

仓库中的位置（`$A` = 本目录 `AirDrop/`）：

```
$A/src/ack/                   ACK 6.6.118（解压后）
$A/src/wlan-k90port/          warsaw WLAN 源码（已合补丁）
$A/src/dataipa/               IPA 头文件
$A/src/micode-include/        MiCode 头文件
$A/annibale-AirDrop/          上游源码与预编译
$A/annibale-AirDrop/driver/houji-support/include/external/  外部头文件（hwid.h）
```

## 2. 取设备配置

```sh
adb shell 'su -c "zcat /proc/config.gz"' > device.config
```

## 3. 准备构建目录

```sh
A=/work/AirDrop
mkdir -p $A/build-btf
cp device.config $A/build-btf/.config

make -C $A/src/ack O=$A/build-btf \
  ARCH=arm64 LLVM=1 LLVM_IAS=1 KERNELRELEASE=6.6.118-4k \
  olddefconfig modules_prepare
```

关键点：

- `CONFIG_DEBUG_INFO_BTF=y` 等设备配置会被保留；
- 不要再使用 `annibale` 的 `compiled.config` 代替设备 config；
- 构建目录不要复用旧的、配置不一致的 `build-ack`。

## 4. 编译 bridge

```sh
make -C $A/src/ack O=$A/build-btf \
  ARCH=arm64 LLVM=1 LLVM_IAS=1 KERNELRELEASE=6.6.118-4k -j8 \
  M=$A/annibale-AirDrop/driver/houji-support/bridge \
  KBUILD_MODPOST_WARN=1 modules
```

产物：

```
$A/annibale-AirDrop/driver/houji-support/bridge/houji_wonder_bridge.ko
$A/annibale-AirDrop/driver/houji-support/bridge/Module.symvers
```

后者是 qca 编译时的 `KBUILD_EXTRA_SYMBOLS`。

## 5. 编译 qca

先确认 `qcacld-3.0/cmn` 指向 `../qca-wifi-host-cmn`：

```sh
ln -sfn ../qca-wifi-host-cmn $A/src/wlan-k90port/qcacld-3.0/cmn
```

```sh
A=/work/AirDrop
make -C $A/src/ack O=$A/build-btf \
  ARCH=arm64 LLVM=1 LLVM_IAS=1 KERNELRELEASE=6.6.118-4k -j8 modules \
  M=$A/src/wlan-k90port/qcacld-3.0 \
  WLAN_ROOT=$A/src/wlan-k90port/qcacld-3.0 \
  WLAN_COMMON_ROOT=cmn \
  WLAN_COMMON_INC=$A/src/wlan-k90port/qca-wifi-host-cmn \
  WLAN_FW_API=$A/src/wlan-k90port/fw-api \
  WLAN_PLATFORM_INC=$A/src/wlan-k90port/platform/inc \
  DATA_IPA_INC=$A/src/dataipa/drivers/platform/msm/include \
  DATA_IPA_UAPI_INC=$A/src/dataipa/drivers/platform/msm/include/uapi \
  CONFIG_QCA_CLD_WLAN=m MODNAME=qca_cld3_kiwi_v2 CHIP_NAME=kiwi_v2 WLAN_CTRL_NAME=wlan \
  WLAN_PROFILE=sun_gki_kiwi-v2 CONFIG_ARCH_SUN=y CONFIG_CNSS_OUT_OF_TREE=y \
  CONFIG_WLAN_TX_MON_2_0=y CONFIG_IPA_OUT_OF_TREE=y CONFIG_CNSS2=m CONFIG_CNSS2_QMI=y CONFIG_CNSS_UTILS=m \
  CONFIG_WCNSS_MEM_PRE_ALLOC=m CONFIG_CNSS_PLAT_IPC_QMI_SVC=m \
  HOUJI_WMI_C3_PROFILE=1 CONFIG_DRIVER_PASSTHRU_SESSION=y CONFIG_DRIVER_PASSTHRU_DP=y \
  CONFIG_DRIVER_PASSTHRU_OWNER=y CONFIG_DRIVER_PASSTHRU_MODE=y CONFIG_DRIVER_PASSTHRU_RUNTIME=y \
  KBUILD_EXTRA_SYMBOLS="$A/annibale-AirDrop/driver/houji-support/bridge/Module.symvers" \
  KBUILD_MODPOST_WARN=1 \
  KCFLAGS="-gline-tables-only -D__ANDROID_COMMON_KERNEL__ -DCONFIG_NL80211_TESTMODE=1 \
  -DCONFIG_IPA3_MODULE=1 -DCONFIG_ARM_SMMU_MODULE=1 -DCONFIG_QCOM_IOMMU_UTIL_MODULE=1 \
  -DCFG80211_MLO_KEY_OPERATION_SUPPORT=1 -DCFG80211_LINK_STA_PARAMS_PRESENT=1 \
  -I$A/src/micode-include -I$A/annibale-AirDrop/driver/houji-support/include/external \
  -Wno-format -fstrict-flex-arrays=0"
```

产物：

```
$A/src/wlan-k90port/qcacld-3.0/qca_cld3_kiwi_v2.ko
```

去调试信息：

```sh
llvm-strip --strip-debug qca_cld3_kiwi_v2.ko -o qca_cld3_kiwi_v2-stripped.ko
```

## 6. wonder

**推荐直接使用 annibale 的预编译 `wonder.ko`**：

```
$A/annibale-AirDrop/module/payload/radio/wonder.ko
```

原因：重编 wonder 需要与设备 mac80211 的 `struct ieee80211_ops` 完全匹配，
否则 `ieee80211_register_hw` 会在 NAN 检查处 WARN 并返回 `-EINVAL`。

仅在做 ABI 对照时重编：

```sh
make -C $A/src/ack O=$A/build-btf \
  ARCH=arm64 LLVM=1 LLVM_IAS=1 KERNELRELEASE=6.6.118-4k -j8 \
  M=$A/annibale-AirDrop/driver/houji-support/wonder CONFIG_WONDER_SUPPORT=m \
  KBUILD_EXTRA_SYMBOLS="$A/annibale-AirDrop/driver/houji-support/bridge/Module.symvers" \
  KBUILD_MODPOST_WARN=1 modules
```

## 7. 校验

```sh
strings qca_cld3_kiwi_v2.ko | grep '^vermagic='
# 期望：vermagic=6.6.118-4k SMP preempt mod_unload modversions aarch64
```

CRCs：

- qca 的 `__versions` 中 `cnss_wonder_*` 必须等于 bridge 的 `Module.symvers`；
- wonder 的 `__versions` 也必须匹配同一份 bridge symvers。

最终校验以**实机 insmod** 为准。

## 8. 打包

把新产物放进 payload：

```
$A/warsaw-AirDrop/module/payload/qca_cld3_kiwi_v2.ko
$A/warsaw-AirDrop/module/payload/radio/houji_wonder_bridge.ko
$A/warsaw-AirDrop/module/payload/radio/wonder.ko
```

重建清单并打包：

```sh
cd $A/warsaw-AirDrop
python3 package.py
python3 package.py --firmware ../src/s24u-amss20.bin
```

`package.py` 会：

- 校验 `installation.sha256`；
- 重新生成 `files.sha256`；
- 校验固件哈希；
- 生成公开包和含固件包。

## 8.1 新增内核驱动集（v0.4.0+）

一个内核版本对应一个 `compat/kernels/<id>.conf`。**不要覆盖已有 set**，
因为旧设备仍在用它们。

1. 从目标设备取 `/proc/config.gz`，按 §3–§5 重编 qca / bridge / wonder；
2. 计算三个产物的 SHA-256；
3. 新建 `module/compat/kernels/<id>.conf`（格式见现有文件）：
   - `kernel_release` 填目标设备 `uname -r`；
   - `qca_sha` / `bridge_sha` / `wonder_sha` 填新产物哈希；
   - `stock_qca_sha` 填目标设备原厂模块哈希（可多个，空格分隔）；
   - `config_sha` 可选；填了就必须等于设备 `/proc/config.gz` 的 SHA-256；
4. 在 `module/compat/kernels/index.conf` 加一行 `id=<id>`；
5. 打包并在一台该内核的设备上实测 `COMPATIBILITY_PASS` + AirDrop。

安装器、开机 Guard 和 `radio.sh` 不需要改。

## 9. 安装前预检

```sh
# 在设备上解压 zip 后
KSU=true BOOTMODE=true . ./verify.sh
verify_package /path/to/module external-pending
# 期望：COMPATIBILITY_PASS
```

## 10. 常见问题

| 现象 | 原因 | 处理 |
|---|---|---|
| `insmod` 后整机复位 | 构建配置与设备不一致 | 用设备 `/proc/config.gz` 重建 |
| `disagrees about version of symbol cnss_wonder_*` | qca 与 bridge 不是同一份 symvers | 用 bridge 的 Module.symvers 重编 qca |
| wonder probe `-EINVAL` | wonder 与 mac80211 ABI 不一致 | 用 annibale 预编译 wonder |
| `vermagic` 不对 | 用了错误的内核源码 | 用 ACK 6.6.118，`KERNELRELEASE=6.6.118-4k` |
| 安装被拒绝 | 设备版本/哈希不匹配 | 核对 `verify.sh` 的期望值 |
## 11. 固件获取工具 fwfetch（v0.4.15+）

`module/payload/fwfetch` 是 arm64 原生产物，源码在 `warsaw-AirDrop/fwfetch/`
（纯 Rust 标准库，无第三方 crate；recipe 编译时内嵌为 `src/recipe.json`）。
重新编译（需要 Android NDK 与 rustup 的 `aarch64-linux-android` target）：

```sh
cd warsaw-AirDrop/fwfetch
NDK=$HOME/Library/Android/sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/darwin-x86_64
CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=$NDK/bin/aarch64-linux-android21-clang \
  cargo build --release --target aarch64-linux-android
cp target/aarch64-linux-android/release/fwfetch ../module/payload/fwfetch
```

更新二进制后需同步 `module/payload/installation.sha256` 里的 `fwfetch` 哈希并重新
`python3 package.py`（`files.sha256` 会自动重算）。本地可用宿主机构建做端到端验证：

```sh
cargo build --release && ./target/release/fwfetch -o /tmp/s24u-amss20.bin
sha256sum /tmp/s24u-amss20.bin   # 37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f
```
