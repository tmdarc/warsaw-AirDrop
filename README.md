# warsaw-AirDrop

REDMI K90 Ultra（`warsaw` / M332BF）的原生小米互传 AirDrop 后端移植，基于
[RyanChanUnknown/annibale-AirDrop](https://github.com/RyanChanUnknown/annibale-AirDrop)。

当前版本：**模块 v0.4.8-warsaw1**（KernelSU 模块，公开包不含固件）。

> v0.4.8 修复关闭/开启共存开关后立即打开 AirDrop 时的 radio 并发与状态竞态，以及切换窗口期页面不触发 XOS 的问题；
> v0.4.7 修复共存模式重启后 AirDrop 打不开（开机 restore 在 Wi-Fi 服务未就绪时中止，导致 XosBridge 未启动）；
> v0.4.6 调整实验性 AirDrop+Wi-Fi 共存策略：开启开关时预热共存驱动（仅重连一次 Wi-Fi），
> AirDrop 打开/退出期间不再断链并保留 PT 会话供下次复用；关闭开关或重启恢复原厂驱动。
> 配套 Hook `org.annibale.xoscoexist` 避免小米互传在 5GHz 主动断 Wi-Fi；退出缓冲 5 秒。
> 设备上已验证连续 ping 0% 丢包与恢复；Mac 端共存传输、2.4GHz STA 共存未实测。

## 下载

[Releases](https://github.com/tmdarc/warsaw-AirDrop/releases) 提供可直接交给
KernelSU / SukiSU 刷入的 ZIP，已集成 LSPosed 兼容 APK。

公开包**不含**三星 S24 Ultra EZIF 固件。刷入前需把
`s24u-amss20.bin` 放到手机 `/sdcard/Download/`：

```text
SHA-256 37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f
```

## 支持范围

硬性条件只有设备和 root 环境：

```text
warsaw / M332BF / SM8750 / sun / qcom / arm64
Android SDK >= 37
KernelSU/SukiSU + Vector 或 LSPosed + Zygisk
```

系统、vendor、内核、MIShare、原厂固件通过
[`warsaw-port/module/compat/`](warsaw-port/module/compat/) 中的 profile 匹配：

| 情况 | 安装 | 开机 | AirDrop 后端 | 普通 Wi-Fi |
|---|---|---|---|---|
| 内核、stock qca、固件、MIShare 都在已知列表 | 通过 | 正常 | 激活 | 正常 |
| 内核未收录，或 stock qca / 固件不匹配 | 成功（WARN） | 正常 | 不激活 | 不受影响 |
| MIShare 未收录 | 成功（WARN） | 正常 | 内核匹配时仍尝试 | 不受影响 |
| 非 warsaw / SoC 不符 / root 框架缺失 | 拒绝 | — | — | — |

有限模式下模块不会加载自定义 `qca` / `wonder` / `bridge`，也不会停原厂
WLAN 服务，`sys.xos.exclusive` 保持 0；只有真正进入 AirDrop 会话时才会
独占射频、断开 Wi-Fi。

### 已收录组合

```text
系统      OS4.0.11.0.XHPCNXM
vendor    OS4.0.10.1.XHPCN
内核      6.6.118-android15-8-g0908354dac1b-ab16143355-4k
MIShare   5.5.1_20261126_2148（94b8c891…）
原厂 qca  af029724…
原厂 amss20 3044b0b5…
```

同一驱动集也覆盖 `OS4.0.8.0.XHPCNXM`（stock qca `8c9a5142…`、
MIShare `5.5.0_20261029_1004`），通过 555 个共同导入符号 CRC 审计。

### MIShare

目前 allowlist 两个精确 APK 版本：

- `5.5.0_20261029_1004` — `2af77172…`
- `5.5.1_20261126_2148` — `94b8c891…`

其他版本会标记为未验证但允许安装；Hook 只挂 framework API，不依赖 MIShare
内部类，不过 xos AIDL 契约仍需自行实测。

## 安装

1. 退出 AirDrop 页面，确认原厂 Wi-Fi 已恢复（不能有
   `/data/adb/warsaw-xos/state/saved.env`）；
2. 把 `s24u-amss20.bin` 放到 `/sdcard/Download/`；
3. 在 KernelSU / SukiSU 管理器刷入 Release 中的
   `warsaw-AirDrop-KernelSU-v0.4.8-warsaw1.zip`；
4. 重启；
5. 在 Vector / LSPosed 中启用 `org.annibale.xoscompat`，作用域只选“小米互传”；
6. 控制中心添加“接收 Apple 文件”磁贴（模块会自动尝试添加）。

`INSTALL_REJECTED:` 表示设备或 root 环境不满足，会中止安装；
`WARN:` 不阻止安装，但会进入有限模式。

详细说明见 [warsaw-port/README-测试说明.md](warsaw-port/README-测试说明.md)。

## 新增内核

不需要改脚本：用目标内核的 `/proc/config.gz` 重编三个 `.ko`，新建
`warsaw-port/module/compat/kernels/<id>.conf` 并在 `index.conf` 登记，
重新打包后在真机验证即可。

## 仓库结构

| 目录 | 内容 |
|---|---|
| `warsaw-port/module/` | KernelSU 模块、`compat/` profile、payload |
| `warsaw-port/package.py` | 打包脚本（公开包 / 含固件包） |
| `warsaw-port/docs/` | K90U 实机测试与项目记录 |
| `warsaw-port/README-测试说明.md` | 测试包安装、状态与恢复说明 |
| `app/`、`module/`、`driver/` | annibale 上游源码与驱动基线 |

## 上游与许可

感谢 [RyanChanUnknown/annibale-AirDrop](https://github.com/RyanChanUnknown/annibale-AirDrop)、
[ha0xin/houji-airdrop](https://github.com/ha0xin/houji-airdrop)、
[AdenXie/pandora-airdrop](https://github.com/AdenXie/pandora-airdrop)、
[MiCode](https://github.com/MiCode) 及 [t4t5/owly](https://github.com/t4t5/owly)。

新增兼容及打包代码沿用 GPL-2.0-only；已有文件的版权与许可证声明优先。
各组件边界见 [NOTICE.md](NOTICE.md) 和 [LICENSES](LICENSES)。