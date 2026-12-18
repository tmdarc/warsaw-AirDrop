# 安装与使用

## 1. 前置条件

- REDMI K90 Ultra（warsaw / M332BF），Android SDK >= 37；
- KernelSU 或 SukiSU 已工作；
- **Vector 或 LSPosed** 任一已启用，并启用 Zygisk；
- S24U EZIF 固件 `s24u-amss20.bin`。

系统/内核/MIShare 版本不再硬性拒绝，而是分级：

| 情况 | 安装 | AirDrop 后端 |
|---|---|---|
| 内核、stock qca、MIShare、固件都在 `compat/` 已知列表 | 通过 | 激活 |
| 内核未收录，或 stock qca 哈希不同 | 继续（WARN） | 不激活，普通 Wi-Fi 正常 |
| MIShare/固件未收录 | 继续（WARN） | 视内核匹配情况；固件未收录时不激活 |

已收录组合见 `warsaw-port/module/compat/`。

## 2. 准备固件

任选其一：

1. 已由模块内置（含固件包）；
2. 放到手机的 `/sdcard/Download/s24u-amss20.bin`；
3. 在电脑上运行 annibale 仓库的：

```sh
python firmware/get_amss20.py --push
```

固定哈希：

```
37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f
```

## 3. 刷入模块

1. 打开 KernelSU 管理器 → 模块 → 从本地安装；
2. 选择
   `warsaw-AirDrop-KernelSU-v0.4.14-warsaw1.zip`（或含固件包）；
3. 安装器会硬性校验机型/SoC/平台/框架，并检查内核、原厂驱动、固件、MIShare；
4. 版本类不匹配会输出 `WARN:`，安装继续；只有 `INSTALL_REJECTED:` 才会中止；
5. 自动安装兼容 APK；
6. **重启手机**。

如果安装器输出 `INSTALL_REJECTED:`，把后面的字段发出来，说明设备或 root
环境不满足，不要强刷。`WARN:` 不阻止安装，但会进入有限模式。

## 4. 启用兼容模块

重启后：

1. 打开 Vector / LSPosed；
2. 启用 `org.annibale.xoscompat`；
3. 作用域只勾选 **小米互传**；
4. 不需要给这个应用单独 root。

## 5. 有限兼容模式

未收录的内核 / stock qca / 固件会进入有限模式：

- 模块照常安装、开机，兼容 APK 和磁贴保留；
- supervisor 跳过 `radio idle`，不加载任何自定义 `.ko`；
- 进入 AirDrop 时 `radio.sh enter` 返回 `KERNEL_SET_UNSUPPORTED`；
- 普通 Wi-Fi 不受影响。

查看原因：

```sh
adb shell su -c 'cat /data/adb/warsaw-xos/state/compat-warn'
adb shell su -c 'cat /data/adb/warsaw-xos/state/boot-guard.log'
```

要恢复完整功能，需要为当前内核新增一个驱动集（见 `AGENTS.md`「版本与兼容」），
或刷回已收录的系统版本。不要手工去掉 stock qca 校验来强行激活。

## 6. 使用

- 相册/文件 → 分享 → “与 Apple 设备互传”；
- 或控制中心“接收 Apple 文件”磁贴；
- 手机保持在 AirDrop 页面，等待 Mac/iPhone 发现；
- 默认独占模式：传输期间普通 Wi-Fi 会断开，退出后约 5 秒缓冲 + 恢复步骤回到 Wi-Fi。

### 实验性：AirDrop 与 Wi-Fi 共存（v0.4.5）

在 KernelSU / SukiSU 管理器里打开本模块的 WebUI，开启“实验性：AirDrop 与 Wi-Fi 共存”；
也可以执行：

```sh
adb shell su -c 'sh /data/adb/modules/warsaw_airdrop/coexist.sh on'
adb shell su -c 'sh /data/adb/modules/warsaw_airdrop/coexist.sh off'
adb shell su -c 'sh /data/adb/modules/warsaw_airdrop/coexist.sh status'
```

- 开启开关（或共存模式下重启）会一次性切到共存驱动并重连一次 Wi-Fi；之后打开/退出 AirDrop
  期间 Wi-Fi 不再断链（退出后保留 PT 会话供下次复用，直到关闭开关/重启）；
- 支持 Wi-Fi 位于 2.4 GHz 或非 DFS 5 GHz（5180–5240 / 5745–5825 MHz）；其他情况自动回退独占；
- 5 GHz 需要 `K90 Ultra`（`org.annibale.xoscompat`）在 Vector/LSPosed 中启用（作用域：小米互传）；共存 Hook 自 v0.4.14 起已合并进该应用；
  WebUI 会显示 Hook 状态；
- 权衡：PT 常驻期间普通 Wi-Fi 数据可用，但扫描/漫游可能受限；关闭开关或重启恢复原厂驱动
  （Wi-Fi 重连一次）；实验功能，传输体验可能不如独占模式稳定。

## 7. 验证

```sh
adb shell su -c 'service check com.domestic.xoscomm.IDomesticXOsComm/default'
# Service ...: found

adb shell su -c 'cat /data/adb/warsaw-xos/state/status'
# IDLE_READY
```

进入 AirDrop 后：

```sh
adb shell su -c 'cat /data/adb/warsaw-xos/state/status'
# XOS_READY
```

## 8. 应用列表里的空白应用

它是 `org.annibale.xoscompat` 的 `ControlActivity`，不是故障。

- 不要卸载整个包（Vector Hook 依赖它）；
- 想隐藏图标：在桌面长按 → 隐藏应用，或设置 → 桌面 → 隐藏应用；
- 不建议禁用 `ControlActivity`，磁贴可能依赖它。

## 9. 排障

| 现象 | 处理 |
|---|---|
| `INSTALL_REJECTED:` | 核对机型/SoC/平台/SDK/root 框架；这是硬性条件 |
| `WARN:` 后安装成功 | 有限模式；查看 `state/compat-warn`，需要该内核的驱动集 |
| 进入 AirDrop 报 `KERNEL_SET_UNSUPPORTED` | 当前内核没有匹配的驱动集，普通 Wi-Fi 正常 |
| 重启后没有 Wi-Fi | 进 KernelSU 禁用 `warsaw_airdrop` 后重启 |
| AirDrop 入口消失 / 共存重启后打不开 | 升级 v0.4.8；确认 `state/status` 不是 `RESTORING`，必要时 `sh /data/adb/modules/warsaw_airdrop/backend-action.sh start` |
| 卡在 AirDrop 页面 | 返回键退出，或 `am force-stop com.miui.mishare.connectivity` |
| Wi-Fi 不恢复 | `sh /data/adb/warsaw-xos/radio.sh restore` |
| 开机异常 | KernelSU 安全模式（开机按住音量下）禁用模块 |

## 10. 注意

- 未收录版本可以安装，但**不等于已验证可用**；只能用有限模式；
- 内核变化后不要手工放宽 `compat/kernels/<id>.conf` 的 stock qca 校验；
- 含固件的包仅限本地使用，不建议公开分发。