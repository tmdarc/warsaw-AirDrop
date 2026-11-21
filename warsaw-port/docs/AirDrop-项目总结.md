# K90U AirDrop 项目总结

日期：2026-11-21

## 一、最终路线

经过两条路线的对比，最终采用 **annibale-AirDrop 基线适配 warsaw**，而不是从 houji-airdrop 的 6.1 覆盖层硬移植。

原因：

| 项 | houji 路线 | annibale 路线 |
|---|---|---|
| 基线内核 | 6.1.68 | 6.6.118（与 K90U 同 build ID） |
| 覆盖层文件 | 138 个，34 冲突 | 2.3 万行补丁，仅 1 张表冲突 |
| 编译结果 | 可编译，但剩 21 冲突/5 符号 | 0 错误，符号全解析 |
| 运行栈 | 需要自己拼装 | 自带 bridge/wonder/owly/app/模块脚本 |

## 二、关键事实

K90U（warsaw）与 K90（annibale）几乎同平台：

- SoC：SM8750 / sun / kiwi（WCN7850 系）
- 内核：`6.6.118-android15-8-g0908354dac1b-ab16143355-4k`
- MIShare APK SHA-256：`2af77172c368557f85df2286c955a9122de05210e9ccd340de2bf4d75c9209f8`（5.5.0）
- 原厂固件 SHA-256：`3044b0b5452b8b42405705121332ecb7f23ff1c63c519472d2f87f5abd92e359`
- 原厂 qca 模块（K90U）：`8c9a514268a722762e078f9808a2a24097f964cbc34cbcada985b090d1ce2b35`
- WLAN 基线 annibale 与 warsaw 仅 24 个文件不同

## 三、annibale 的实现要点

1. **AIDL 接管**：`com.domestic.xoscomm.IDomesticXOsComm/default` 三个事务（start/stop/getStatus），用 `app_process` 跑 `xos-bridge.zip`。
2. **SELinux**：`ksud sepolicy patch` 临时 allow，退出时 deny，保持 Enforcing。
3. **无线生命周期**：`radio.sh` 负责 enter/restore；空闲驻留 bridge，AirDrop 时独占无线，退出恢复原厂 Wi-Fi。
4. **驱动**：自定义 `qca_cld3_kiwi_v2.ko` 提供 PASSTHRU、动态多 peer、EZIF 硬件 TX A-MPDU、REO、VHT80 2SS。
5. **固件**：bind-mount 三星 S24U EZIF `amss20.bin`，取得 `wire_506_passthru_ampdu` 能力位。
6. **wonder**：`wonder.ko` 提供原始 802.11 收发，`houji_wonder_bridge.ko` 衔接 cnss/qca。
7. **xos0**：L2 TAP，给 MIShare 做 mDNS 发现和文件传输。
8. **LSPosed**：修复 MIShare 的 Wi-Fi 状态判断、mDNS 出站网卡、接收页路由、快捷磁贴。
9. **安全门**：机型/系统/内核/驱动/固件/MIShare 哈希校验，失败自动 disable。

## 四、构建环境（可复现）

- 容器：Ubuntu 24.04 arm64（OrbStack）
- 编译器：clang 18.1.3
- 内核：ACK `0908354dac1b8a65a215da1ca0c9c78dcd83014f`（6.6.118）
- WLAN：MiCode `warsaw-w-oss` + annibale `k90-wlan-current.patch`
- IPA 头文件：annibale `driver/houji-support/include/dataipa`
- 配置：annibale `driver/build-reference/compiled.config`
- 符号：`combined.symvers` + 自编 bridge `Module.symvers`

产物：
- `qca_cld3_kiwi_v2.ko`：0 错误，vermagic `6.6.118-4k`，无未解析符号
- `houji_wonder_bridge.ko`、`wonder.ko`：0 错误，同 vermagic

## 五、踩过的坑

1. **Vermagic 必须对齐**：MiCode 6.6.57 源码编出来是 `6.6.57-android15-8-4k`，设备自定义模块需要 `6.6.118-4k`，必须用 ACK 6.6.118。
2. **IPA 头文件版本**：直接拿 houji 的 dataipa 会报 `ipa_get_smmu_params` 未声明；要换匹配的 sm8750 版本。
3. **Kconfig 缺失**：MiCode 树缺 `hwid`、`mca` 等小米私有 Kconfig，要补空实现。
4. **网络过滤源码缺失**：`xt_DSCP.c`、`xt_TCPMSS.c` 不存在，需关闭对应 CONFIG 才能编 vmlinux。
5. **symvers 重复导出**：`combined.symvers` 与内核自带 Module.symvers 同时传会报 exported twice；只保留一份。
6. **AIDL 不是障碍**：K90U MIShare 的事务号和 XosBridge 完全一致。
7. **策略表差异**：warsaw 与 annibale 的 2x2 DBS 表不同，当前使用 warsaw 原表，`PM_PASSTHRU_MODE` 条目未补，属于待验证项。
8. **K90U 没有 `libxos.so`**：必须自建服务，正好是 annibale 的做法。
9. **系统更新会破坏 root 和驱动适配**：冻结 OTA，记录 build ID。

## 六、当前交付物

- `warsaw-AirDrop/dist/warsaw-AirDrop-KernelSU-v0.3.6-warsaw1-with-firmware.zip`（推荐测试）
- `warsaw-AirDrop/dist/warsaw-AirDrop-KernelSU-v0.3.6-warsaw1.zip`（无固件）
- `warsaw-AirDrop/dist/warsaw-AirDrop-KernelSU-v0.3.6-warsaw1-annibale-ko-with-firmware.zip`（备用）
- `warsaw-AirDrop/README-测试说明.md`

## 七、待办

1. K90U 实机刷入、加载、AirDrop 双向传输验证。
2. 失败时抓 dmesg / supervisor.log / logcat。
3. 若 warsaw 策略表导致并发问题，补 `PM_PASSTHRU_MODE` 条目。
4. 通过后补 20–50 轮重复发现、大文件、取消、锁屏、内存压力测试。