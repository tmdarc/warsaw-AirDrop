# houji-airdrop 在 REDMI K90 Ultra（warsaw）上的可行性实测

日期：2026-11-21
设备：REDMI K90 Ultra / M332BF / 代号 `warsaw`，USB 调试直连（adb serial `****`）

## 一、项目存放位置

- 仓库：`/Users/duhuaiyuan/Documents/cherry_work/houji-airdrop`（浅克隆，约 60 MB）
- 探测产物：`device-probe/`（MIShare 5.4.1 / 5.5.0 APK、解包出的 dex 与 so，仅用于分析）

## 二、设备实测结果（全部为只读查询，未改动手机）

| 项目 | 实测值 | 与 houji 对比 |
|---|---|---|
| 代号 / 型号 | `warsaw` / M332BF | — |
| 系统 | HyperOS 4.0.8.0.XHPCNXM / Android 17（SDK 37） | houji 为 HyperOS 2 / Android 14 |
| 内核 | `6.6.118-android15-8-g0908354dac1b-ab16143355-4k` | 项目驱动基线是 **6.1.68** |
| SoC | SM8750（sun 平台） | 同为高通平台，但代际不同 |
| WLAN 驱动模块 | **`qca_cld3_kiwi_v2.ko`**（/vendor/lib/modules） | **同名模块**，有利 |
| WLAN 平台 | devicetree 为 `warsaw-kiwi-cnss-v8.dts` / `qcom,cnss-kiwi` → kiwi（WCN7850 系） | houji 同为 kiwi 系 |
| `wonder.ko` | **不存在**（/vendor/lib/modules 无、/vendor 内无 wonder 组件） | houji 依赖 wonder + bridge |
| 驱动 passthru 参数 | 运行中模块参数只有 `con_mode`、`fwpath` 等，**无任何 `pt_*` 参数** | 项目驱动新增了 pt_remote_multi/ezif 等 |
| 内核配置 | `CONFIG_PACKET=y`、`CONFIG_TUN=y`、`CONFIG_MODULE_SIG_FORCE` 未开启、`DEBUG_FS_ALLOW_ALL=y` | 对独立 App 路线有利 |
| MIShare | `com.miui.mishare.connectivity`，系统版 5.4.1，已升级到 5.5.0 | 有 |
| MIShare 的 AirDrop 代码 | APK 内含 `com.xiaomi.sharop.service.AirDropService`、`AwdlManager`、`_airdrop._tcp.local.`、`com.domestic.xoscomm.IDomesticXOsComm` | **客户端侧与 houji 一致** |
| XOS 服务端 | `service list` 无 `xoscomm`；全盘可读分区找不到 `libxos.so`；无 `xos0` | houji 有 `libxos.so` |
| AirDrop 入口 | `AirDropShareTrampolineActivity` 存在（系统包 dump 可见） | 有 UI 入口 |
| root | **当前无 root**：`su` 不存在、`/data/adb` 不可读；KernelSU 管理器 v3.3.1 已安装但未生效 | 项目要求 KernelSU 环境 |
| 引导状态 | `flash.locked=1`、`secureboot=1`、`verifiedbootstate=orange`（状态略矛盾，需 fastboot 复核） | — |
| 固件 | `/vendor/firmware_mnt` 与驱动文件被 SELinux 拒绝，未 root 无法核对 `amss20.bin`/`ezif` | 待验证 |

## 三、逐层可行性结论

### 1. 无线硬件层：可行（最有利的一档）
K90U 与 houji 同为 kiwi 系（WCN7850 系），且驱动模块名同为 `qca_cld3_kiwi_v2.ko`。项目那套 AWDL / PASSTHRU / ezif 思路在硬件上没有跨平台重写的问题。

### 2. 内核与驱动层：需要移植，工作量最大
- 小米已开源 `warsaw-w-oss`（kernel 6.6.118，WLAN 分支 `LA.VENDOR.15.4`），源码不是问题。
- 但项目驱动覆盖层基于 **6.1.68 + kiwi_v2**，K90U 是 **6.6.118 + sun**，qca-wifi-host-cmn / dp / HTT / 符号表都要逐个 rebase，属于"移植项目"，不能直接套用。
- 运行中的驱动确认是原厂版本（没有任何 `pt_*` 参数），必须重编译并 insmod 自定义模块。
- `wonder.ko` 在 K90U 上完全缺失，需要在 6.6 上重建 wonder + bridge。

### 3. 固件层：未知，需 root 后验证
项目验证的 `ezif-amss20.bin` 来自三星 S24 Ultra（`7850.wlanfw`）。K90U 同为 WCN7850 系，理论上可尝试，但必须确认固件签名、板级校准与 ezif/passthru 能力。当前无 root，无法读取 `/vendor/firmware_mnt` 核对。

### 4. 系统集成层：客户端在，服务端不在
- K90U 的 MIShare **完整保留了 AWDL 与 XOS 客户端代码**（`IDomesticXOsComm`、`_airdrop._tcp.local.`、`AirDropService`），入口 Activity 也在。
- 但 `libxos.so` / `xoscomm` 服务在 K90U 上不存在，所以 AirDrop 当前不可用。
- 这反而与项目主线 `owly-xos` 的架构一致：项目本来就是**自己提供 AIDL 服务替代原厂 `libxos.so`**，再由原版 MIShare 复用分享菜单。因此系统层不是死路，前提是我们能部署自己的 bridge 守护并拿到 root。

### 5. Root 层：当前最大硬门槛
- KernelSU 管理器装了但未生效，`su` 不可用。
- 现有内核 build ID（`g0908354...`）对应的 GhostLock 临时 root 配置未匹配（4.0.4.0 更新后已知失效，本机是 4.0.8.0）。
- ChimeraTool 虽已支持 K90 Ultra 临时 root，但为付费方案；BL 解锁的免费离线漏洞只适用于 2026-01 及更早安全补丁，本机为 2026-10 补丁，基本堵死。

## 四、总评

| 路线 | 可行性 | 说明 |
|---|---|---|
| 原生集成（owly-xos，复用 MIShare 菜单） | **中等，有明确路径** | 需 root + 驱动 6.6 移植 + 自建 AIDL 服务 + 固件验证 |
| 独立 App（owly + AF_PACKET/TUN） | **中等偏下** | 内核支持 PACKET/TUN，但仍需 wonder 驱动与 root |
| 直接复刻 houji 产物 | **不可行** | 内核 6.1.68 模块无法在 6.6.118 上加载 |

**瓶颈排序：root ＞ 驱动 6.6 移植 ＞ 固件验证 ＞ MIShare AIDL 兼容。**

## 五、下一步建议

1. **先解决 root**：确认 BL 是否真的解锁（`fastboot getvar unlocked`），评估 GhostLock 新版 profile / ChimeraTool / 售后降级；没有 root，其余都不用谈。
2. **拿到 root 后先只读核对**：
   - `/vendor/firmware_mnt/image` 下 `amss20.bin`、`bdwlan*.bin`、`ezif*.bin`
   - `modinfo qca_cld3_kiwi_v2.ko` 的 vermagic 与符号
   - `dumpsys package com.miui.mishare.connectivity` 的 AIDL 事务数
3. **把驱动覆盖层对 `warsaw-w-oss` 6.6 做逐文件 diff**，先评估可编译性，再谈功能。
4. 若只想用 AirDrop：优先等 HyperOS 4 把"与 Apple 设备互传"下放到 K90 系列，或使用 LocalSend / Quick Share 二维码，成本远低于本项目。

## 六、root 后补充实测（2026-11-21）

用户授予 shell root 后重新验证：`su -c id` → `uid=0(root) ... context=u:r:ksu:s0`，KernelSU 生效。

### 1. 固件实况
- `/vendor/firmware_mnt/image/kiwi/` 只有 **`amss.bin` / `amss20.bin`**，**没有任何 `ezif-*` 文件**。
- 设备 `amss20.bin`（6,422,592 字节，SHA-256 `3044b0b5…92e359`）：
  - `IMAGE_VARIANT_STRING=7850.wlanfw.eval_v2_TOQ`
  - `QC_IMAGE_VERSION_STRING=WLAN.HMT.2.0-02977-QCAHMTSWPL_V1.0_V2.0_SILICONZ-1.117143.17`
- 项目用的三星 EZIF 固件是 `HMT.2.0.c3-00424.1-…`，服务位 `506=1`；设备原厂固件是否带该位，**必须用实验驱动启动后才能读**，静态字符串里没有 `ezif/wire506/passthru` 字样。
- 芯片确认：运行时设备节点为 `qcom,cnss-kiwi`，驱动日志前缀 `kiwi_v2`，与 houji 同系。

### 2. 原厂驱动实况
- 驱动文件 `/vendor/lib/modules/qca_cld3_kiwi_v2.ko`（与 `/vendor_dlkm` 同一份，MD5 `a27ba9c0…`，19 MB）。
- **vermagic = `6.6.57-android15-8-4k`**，设备内核是 6.6.118；说明该机型走 GKI KMI（android15-8）兼容，模块不要求次版本号完全一致。
- 模块内 **没有任何 `awdl` / `xos` / `wonder` / `pt_remote` / `passthru` 符号**，只有标准 NAN social channel 代码 → **原厂驱动不含小米 XOS/AWDL 扩展**，必须自编译驱动。

### 3. MIShare AIDL 精确比对（重要利好）
用 dexdump 反编译设备 MIShare 5.4.1 的 `classes.dex`，`com.domestic.xoscomm.IDomesticXOsComm` 只有 3 个方法，事务号与项目 `XosBridge` **完全一致**：

| 事务 | 方法 | 参数 |
|---|---|---|
| 1 | `startDomestXOsComm` | `IBinder, int` |
| 2 | `stopDomestXOsComm` | 无 |
| 3 | `getStatus` | 返回 String |

也就是说：**项目为 houji 写的 bridge 协议可以直接用于 K90U 的 MIShare**，不需要改 AIDL 版本。设备上仍然没有 `libxos.so`、没有注册 `xoscomm` 服务，需要由我们部署守护进程（这正是项目主线在做的事）。

### 4. 驱动移植量化的初步结果
把项目 `driver/wlan/` 的 138 个覆盖文件与小米开源的 `warsaw-w-oss`（6.6）分支逐路径比对：

- **100 个文件在 warsaw 分支存在对应文件**，38 个是项目新增文件（passthru / wondertap / pt_* 等头文件）。
- 对 100 个共有文件，houji 基线（WLAN commit `a4da9e3`）与 warsaw 分支本身的差异为：
  **89 个文件不同，+45,644 / −11,977 行**。
- 结论：覆盖层不能直接套用，需要一次真正的三方合并 + 6.6 API 适配；工作量集中在 `qcacld-3.0/core/{mac,sme,wma}`、`qca-wifi-host-cmn/dp`、`hal_kiwi`。

### 5. 其他环境确认
- `CONFIG_PACKET=y`、`CONFIG_TUN=y`、`CONFIG_MODULE_SIG_FORCE` 未开启、`DEBUG_FS_ALLOW_ALL=y`。
- 设备有 GMS，但 K90U 不在 Quick Share–AirDrop 支持名单里。
- MIShare 5.5.0 仍保留完整 AirDrop 代码与入口 Activity。

### 6. 修正后的判断

| 环节 | 状态 |
|---|---|
| root | ✅ 已具备（KernelSU） |
| 芯片/驱动家族 | ✅ kiwi / qca_cld3_kiwi_v2，与 houji 同源 |
| MIShare AIDL 兼容 | ✅ 3 个事务完全一致 |
| 内核/WLAN 源码 | ✅ `warsaw-w-oss` 已开源 |
| 原厂驱动支持 AWDL | ❌ 无任何相关符号，必须自编译 |
| 固件 EZIF/506 服务位 | ❓ 设备固件无 ezif 文件，需实验驱动实测 |
| 驱动移植量 | ⚠️ 89 文件 / 约 5.7 万行差异，属数周级工程 |

**最终结论：不再是“能不能”的问题，而是“愿不愿意投入一次 6.1→6.6 的驱动移植”。协议层（AIDL）和硬件层都对得上，最大的技术风险转移到驱动移植与固件服务位验证。**

## 七、本次已知边界

- 未做任何写入、刷机、重启或 root 操作。
- 固件与模块二进制因 SELinux 限制未能读取。
- AIDL 事务细节仅从 dex 字符串推断，未反编译比对全部方法签名。