# K90U（warsaw）AirDrop 实机测试 · 阶段 2

日期：2026-11-21
设备：REDMI K90 Ultra / M332BF / warsaw / OS4.0.8.0.XHPCNXM / 内核 6.6.118-android15-8-g0908354dac1b-ab16143355-4k
基线：annibale-AirDrop v0.3.6 + 为本机重编的 qca_cld3_kiwi_v2.ko

## 一、结论摘要

| 环节 | 结果 |
|---|---|
| KernelSU root | ✅ 可用（重启后需打开一次 KernelSU 管理器，`/system/bin/su` 才会就绪） |
| bridge + wonder 加载 | ✅ 成功，`wonder_enable=1`，`wonder` 注册成功 |
| `radio.sh idle` | ✅ `IDLE_READY` |
| 原厂驱动恢复 | ✅ 每次失败后 `RADIO_STATE=STOCK_RESTORED`，Wi-Fi 正常 |
| 自定义 qca 驱动加载 | ❌ 符号 CRC 不一致（已修复）；修复后内核在 probe 阶段静默重启 |

## 二、符号 CRC 问题（已定位、已修复）

首次 `radio.sh enter` 失败：

```
insmod: failed to load .../qca_cld3_kiwi_v2.ko: Invalid argument
qca_cld3_kiwi_v2: disagrees about version of symbol cnss_wonder_provider_publish
qca_cld3_kiwi_v2: Unknown symbol cnss_wonder_provider_publish (err -22)
... pin_adopt / provider_retire / provider_put 同样
```

原因：qca 模块的 `__versions` 记录的是另一套构建的 CRC：

| 符号 | qca 期望 | 当前 bridge 导出 |
|---|---|---|
| cnss_wonder_pin_adopt | 0x33e4e296 | 0xada4bffe |
| cnss_wonder_provider_publish | 0x2697d189 | 0xb29b7212 |
| cnss_wonder_provider_retire | 0x86286cf0 | 0x7ecbbe64 |
| cnss_wonder_provider_put | 0xe0fbabc1 | 0x59eb6c0a |

两者源码相同、ABI 相同，差异来自两次构建的 modversions CRC 计算环境不同。
处理：直接把 qca 的 `__versions` 中这 4 个 8 字节 CRC 改为 bridge 实际导出的值
（仅这 4 项，其余 569 项不动）。

- 修复后 qca：`8ca0bf2dce8beb58bf7c7c36b8c5fbc063e6523736cd35322365cf49ca75199d`
- bridge（与 qca 配对）：`48d6899921b0220bff150b9687b3419bc983c5c0f01ba838868492baccd80cfe`
- wonder：`cc018d1a31784519e6f6a6cfa938e52a8872fcf97ac031d36809aa89ed4e7b61`

修复后符号全部解析，insmod 不再报 `Unknown symbol`，但进入下一阶段（见三）。

## 三、当前阻塞：qca probe 阶段整机静默重启

现象：`insmod qca_cld3_kiwi_v2.ko` 执行后 adb 立刻断开，手机重启；无 `Kernel panic` / `Oops` 文本。
证据：

- `kernel.panic_on_rcu_stall=1`、`ftrace_dump_on_oops`、`mtdoops.dump_oops=1` 已开启，但
  `/dev/block/by-name/oops` 里只有上一次 `REASON: Restart`，没有本次 panic 记录；
- `/sys/fs/pstore` 为空；
- 重启后原厂 qca 正常加载、系统正常。

**后续已推翻“硬件级复位”的判断**：Xiaomi 的 blackbox 分区（`/dev/block/by-name/blackbox`）
里保存了每次启动的 kernel log 和 panic 摘要。实际是**内核 Oops**：

```
pc : mod_sysfs_setup+0x2c0/0x458
Call trace:
 mod_sysfs_setup
 load_module
 __arm64_sys_finit_module
Kernel panic - not syncing: Oops: Fatal exception
```

崩溃点对应 `kernel/module/sysfs.c` 的 `add_usage_links()`：

```c
list_for_each_entry(use, &mod->target_list, target_list)
    sysfs_create_link(use->target->holders_dir, &mod->mkobj.kobj, mod->name);
```

寄存器里 `use->target` 的值是 `0x900016f6910003fd`，正是 **ARM64 指令字**
（`adrp` + `add x29, sp, #0` 的函数序言）。也就是说，内核遍历的
`mod->target_list` 指向了模块的机器码，`struct module` 的字段布局和编译产物不一致。

**根因：编译用的内核配置/构建目录与设备内核不匹配。** 验证：

- 用 `build-ack`（缺 `CONFIG_DEBUG_INFO_BTF*`）编出的 bridge → 必崩；
- 用设备真实 `/proc/config.gz` 作为 `.config`、重新 `modules_prepare` 并编译的
  同一个 bridge → **insmod 成功（RC=0）**。

因此修复方向是：**所有模块（bridge / wonder / qca）都用设备真实 config 重编**，
而不是继续手工修 CRC 或猜硬件问题。

### 固件隔离实验（已完成）

把 `radio.sh` 复制成 `radio-nofw.sh`，跳过 `mount --bind ezif.bin`，改用原厂 `amss20.bin`，
用同一个 CRC 修复版 qca 再跑 `enter`：

```
REGULATORY_COUNTRY=CN WIDTH80_ALLOWED=yes
RADIO_STATE=ENTERING
→ adb 断开，手机再次静默重启
```

**当时的结论是“固件不是触发点”，这一点是对的；但把原因归到驱动 probe 本身是错误的。**
后续用 blackbox 日志和重编对照实验确认：崩溃发生在内核模块加载器，根因是编译配置不一致。

## 四、根因与修复（最终结论）

1. 崩溃栈在 `mod_sysfs_setup → add_usage_links`，`use->target` 是 ARM64 指令字，
   说明 `struct module` 布局与设备内核不一致。
2. 用 `build-ack`（缺 `CONFIG_DEBUG_INFO_BTF*`）编出的 bridge 必崩；
   用设备真实 `/proc/config.gz` 重新 `modules_prepare` 编出的同一个 bridge **加载成功**。
3. 因此所有模块都必须用设备真实 config 重编：
   - bridge：重编后加载成功；
   - wonder：**保留 annibale 原版预编译二进制**（重编版与设备 mac80211 的
     `struct ieee80211_ops` 布局不一致，`ieee80211_register_hw` 会在 NAN 检查处 WARN 并返回 -EINVAL）；
   - qca：用设备 config 重编后，probe 全程无崩溃。

## 五、本次修复的代码问题

`warsaw-AirDrop/module/payload/radio.sh` 第 411 行仍在校验 annibale 的原厂驱动哈希
`b1148d70…`，K90U 原厂是 `8c9a5142…`，会在 `enter` 刚开始就失败。已改为：

```
check 8c9a514268a722762e078f9808a2a24097f964cbc34cbcada985b090d1ce2b35 "$STOCK"
```

## 五、设备侧运行时目录（本次手工部署）

```
/data/adb/warsaw-xos/
├── radio.sh, owly-xosd, wonder-init, xos-bridge.zip
├── qca_cld3_kiwi_v2.ko            # 设备 config 重编版
├── installation.sha256
├── firmware/ezif.bin              # S24U EZIF，6,447,168 B
└── radio/{houji_wonder_bridge.ko, wonder.ko}
```

`radio.sh idle / enter / restore` 均已实测可执行；`enter` 失败会自动回滚到 STOCK_RESTORED。

## 六、阶段 3：修复后成功运行（2026-11-21 16:10）

用设备 config 重编 bridge 和 qca、保留 annibale 原版 wonder 后，实测：

```
RADIO_STATE=IDLE_READY
...
RADIO_STATE=XOS_READY
ENTER_RC=0
```

关键状态：

```
pt_activate: exclusive=1 published=1 pinned=1 phase=3 error=0 handle=1 freq=5745
pt_fw_caps:  ready=1 wire_506_valid=1 wire_506_passthru_ampdu=1 max_peers=17
xos0:        UP, inet6 fe80::60ee:2fff:fea5:30a6/64
owly-xosd:   running
```

owly 日志显示已经发出 AWDL action 帧，并看到 `OWLY_PEERS count=1`（当时附近有对端）。
`restore` 后原厂驱动重新加载、Wi-Fi 自动连回，`STOCK_RESTORED`。

## 七、端到端验证（Mac ↔ K90U）

2026-11-21 16:24，完整 MIShare 会话链路打通：

- `XosBridge` 注册 `com.domestic.xoscomm.IDomesticXOsComm/default`；
- MIShare 调 `startDomestXOsComm` → `START_OK requested_channel=149`；
- 接收页 `Transfer to and from Apple devices` 正常显示；
- **Mac → K90U：20,375,780 字节文件完整接收**，落在
  `/sdcard/Download/MiShare/AirDrop/OpenWhisp.dmg`，
  SHA-256 `5d41657dc4082170d4bfb00112eb789fe6dd338ccc8246350f15df0cab7ca51d`；
- **K90U → Mac：发送成功**；
- 退出后 `STOP_OK reason=client-stop`，Wi-Fi 自动恢复。

链路统计（owly）：

```
tx_action 1498  rx_action 830  rx_data 120  delivered 146
air_tx_submitted 1695  air_tx_amsdu_mpdu 5  air_rx_invalid 0
```

## 八、产物（最终版）

- `dist/warsaw-AirDrop-KernelSU-v0.3.6-warsaw1.zip`
  SHA-256 `1db05f2131ccd122eb383c56444990e01eaa5d96d1aa5df14ac3b39ed508ea7b`
- `dist/warsaw-AirDrop-KernelSU-v0.3.6-warsaw1-with-firmware.zip`
  SHA-256 `8106b0c45c8b694475bb49663af78234e2dba2bd56ab271192ec75412936229f`

安装前置检查已实测通过（`COMPATIBILITY_PASS`）。K90U 的
`ro.vendor.build.version.incremental` 实际是 `OS4.0.5.1.XHPCN`（系统层是 4.0.8.0），
`verify.sh` 已按实际值修正。

模块哈希：

```
9df9599c...  qca_cld3_kiwi_v2.ko          (设备 config 重编)
1f071678...  radio/houji_wonder_bridge.ko (设备 config 重编)
cce5ae80...  radio/wonder.ko              (annibale 原版预编译)
```

> 最终版在 `supervisor.sh` 和 `action.sh` 中加入了
> `pm enable ... AirDropShareTrampolineActivity`，解决 OS4.0.8 自动禁用分享入口的问题。

## 九、正式安装与开机自启验证（2026-11-21 16:50）

模块已通过 KernelSU 正式刷入并重启：

```
/data/adb/modules/warsaw_airdrop   id=warsaw_airdrop version=0.3.6-warsaw1
boot-guard.log                     COMPATIBILITY_PASS
state/status                       XOS_READY
service check                       found
supervisor.log                     START_OK requested_channel=149
```

重启后未做任何手工操作，MIShare 直接通过 xos 服务拉起后端并完成传输；
`pt_fw_caps` 仍为 `wire_506_passthru_ampdu=1`。开机自启路径验证通过。

## 十、尚未验证

- iPhone → K90U / K90U → iPhone（本轮端到端用的是 Mac）；
- 多轮重复发现、大文件、取消、锁屏、内存压力；
- 系统 OTA 后的兼容性（内核/WLAN 变化会使 vermagic 与哈希校验失效）。

Vector 兼容已实测：设备为 **Vector v2.2 (3119, JingMatrix)**，通过
`/data/adb/lspd/cli modules enable org.annibale.xoscompat`、
`scope set ... com.miui.mishare.connectivity/0` 启用后，Hook 正常注入小米互传。