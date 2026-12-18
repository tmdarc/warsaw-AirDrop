# 实现路径

## 1. 总览

小米互传里已有 AirDrop 客户端（发现、握手、传输、UI），缺的是把无线切到
AWDL 模式的**后端**。本移植补上：

```
小米互传（原版，未修改）
  │ Binder / AIDL: startDomestXOsComm
  ▼
xos 服务（XosBridge）
  │ 调用 bridge-radio.sh
  ▼
radio.sh：idle / enter / restore
  ├─ 自定义 qca 驱动（passthru）
  ├─ wonder.ko（原始 802.11 通道）
  └─ S24U EZIF 固件（bind mount）
        │
        ▼
xos0 虚拟网卡 + owly-xosd（用户态 AWDL）
        │
        ▼
Mac / iPhone
```

## 2. 分层与职责

| 层 | 组件 | 职责 |
|---|---|---|
| 应用 | 小米互传 | AirDrop 发现、握手、传输、接收页 |
| 兼容 | `org.annibale.xoscompat`（Vector/LSPosed 模块） | 修 Wi-Fi 状态判断、mDNS 出站网卡、接收页路由、快捷磁贴 |
| 控制 | XosBridge + supervisor.sh | 注册 xos Binder 服务、管理生命周期、临时 SELinux 放行 |
| 切换 | radio.sh | idle / enter / restore 状态机 |
| 内核 | 自定义 qca、wonder.ko、houji_wonder_bridge.ko | passthru、原始帧、虚拟无线接口 |
| 硬件 | WCN7850 + S24U EZIF 固件 | 802.11 收发、`wire_506` 能力位 |
| 链路 | owly-xosd + xos0 | AWDL 时间同步、跳信道、IPv6 链路 |

## 3. 开机流程

```
KernelSU
  ├─ post-fs-data.sh → early_guard（机型/系统/内核）
  └─ service.sh → bootstrap.sh
        ├─ 等 sys.boot_completed=1
        ├─ verify_package（完整哈希校验）
        └─ backend-action.sh start
              └─ supervisor.sh
                    ├─ pm enable AirDropShareTrampolineActivity
                    ├─ radio.sh idle（加载 bridge + wonder）
                    ├─ 启动 XosBridge（注册 xos 服务）
                    ├─ ksud sepolicy patch（临时放行）
                    └─ 常驻循环（每 30 秒重新 enable 分享入口）
```

## 4. 运行时状态机

| 状态 | 含义 | 无线 |
|---|---|---|
| `IDLE_READY` | bridge + wonder 常驻 | 普通 Wi-Fi 可用 |
| `ENTERING → XOS_READY` | AirDrop 会话 | 射频独占 |
| `RESTORING → STOCK_RESTORED` | 恢复原厂驱动 | 普通 Wi-Fi 回来 |

`radio.sh enter` 的六步：

1. 关 Wi-Fi，停 `vendor.cnd` / `vendor.wifi_hal_legacy`；
2. `rmmod` 原厂 qca；
3. `mount --bind` 替换 `amss20.bin` 为 S24U EZIF；
4. `insmod` 自定义 qca（`pt_exclusive=1` 等）；
5. `insmod wonder.ko`，建立 `wonder0` / `xos0`；
6. 起 `owly-xosd`，锁定 5745 MHz。

检查点：

```
pt_activate   phase=3 error=0 handle=1 freq=5745
pt_fw_caps    wire_506_passthru_ampdu=1
xos0          fe80::/64
```

失败时 `trap EXIT` 自动 `restore`。

## 5. 数据面

```
小米互传
  │ mDNS _airdrop._tcp.local.（IPv6 ff02::fb）
  ▼
xos0（普通二层网卡）
  ▼
owly-xosd（AWDL：时间同步、跳信道、对端表）
  ▼
wonder0（原始 802.11 帧）
  ▼
自定义 qca（passthru）
  ▼
WCN7850 + EZIF 固件
  ▼
空口
```

- owly 只负责链路；
- 小米互传负责 AirDrop 协议（Discover / Ask / Upload）和文件。

## 6. 关键设计

### 6.1 为什么补 AIDL 服务

小米互传只调用 `com.domestic.xoscomm.IDomesticXOsComm/default` 的三个事务。
K90U 没有厂商实现，所以用 `app_process` 跑 `XosBridge` 注册同名服务。
三个事务号必须与客户端一致：1 start、2 stop、3 status。

### 6.2 为什么换驱动和固件

原厂 qca 不含 passthru / AWDL 扩展；固件也不上报
`wire_506_passthru_ampdu`。因此需要：

- 用开源 qca 源码 + annibale 补丁重编驱动；
- 用同芯片家族的 S24U EZIF 固件替换。

### 6.3 为什么编译配置必须与设备一致

这是本项目最重要的教训。曾出现 `insmod` 后整机冷复位，pstore/mtdoops 为空，
看起来像 SMMU/硬件故障。blackbox 分区里的真实 panic：

```
pc : mod_sysfs_setup+0x2c0/0x458
Call trace: mod_sysfs_setup → load_module → __arm64_sys_finit_module
```

`use->target` 读到的是 ARM64 指令字，说明内核把模块机器码当成了
`struct module` 链表。根因是构建配置与设备内核不一致。

修复：用设备真实的 `/proc/config.gz` 重建 `modules_prepare`，重编后加载成功。
详见 [BUILDING.md](BUILDING.md)。

### 6.4 为什么保留 annibale 原版 wonder

重编的 wonder 与设备 mac80211 的 `struct ieee80211_ops` 布局不一致，
`ieee80211_register_hw` 会在 NAN 检查处 WARN 并返回 `-EINVAL`。
最终保留 annibale 已验证的预编译 `wonder.ko`。

### 6.5 为什么加分享入口自动启用

K90U 的 OS4.0.8 会把
`com.xiaomi.sharop.AirDropShareTrampolineActivity` 置为 disabled。
supervisor 启动时和每 30 秒执行一次 `pm enable`，`action.sh` 也会在拉起前执行。

## 7. 文件映射

```
/data/adb/modules/warsaw_airdrop/   模块与 payload
/data/adb/warsaw-xos/               运行时
├── radio.sh                        状态机
├── bridge-radio.sh                 XosBridge 的入口
├── xos-bridge.zip                  AIDL 服务实现
├── qca_cld3_kiwi_v2.ko             自定义驱动
├── radio/*.ko                      wonder / bridge
├── firmware/ezif.bin               S24U 固件
├── owly-xosd / wonder-init
└── state/                          状态、日志、pid、快照
```

## 8. 当前边界

- 仅 `OS4.0.8.0.XHPCNXM` 实机验证，`OS4.0.11.0.XHPCNXM` 通过安装预检；
- v0.4.0 起版本检查数据化：`compat/` 决定“正常激活 / 有限模式”，
  未收录内核可安装但 `radio.sh enter` 会拒绝；
- 未验证 iPhone 双向、取消、锁屏、长时间压力；
- 新内核需要新增驱动集并实机验证；
- 公开包不含 S24U 固件。