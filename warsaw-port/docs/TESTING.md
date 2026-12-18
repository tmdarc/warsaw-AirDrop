# 测试

## 1. 已验证结果

### OS4.0.11.0（2026-12-15）

- 安装预检 `COMPATIBILITY_PASS`；
- 包内 `files.sha256` 全量校验通过；
- 设备 `/proc/config.gz` 与构建用 `.config` 一致（仅编译器版本差异）；
- AirDrop 实机传输待验证。

### OS4.0.8.0（历史）

环境：REDMI K90 Ultra / warsaw / OS4.0.8.0.XHPCNXM /
6.6.118-android15-8-g0908354dac1b-ab16143355-4k。

| 项目 | 结果 |
|---|---|
| Mac → K90U 100 MB | 完整接收，SHA-256 一致 |
| Mac → K90U 1 GB | 完整接收，SHA-256 一致 |
| 重传 1 GB | 与首次逐字节一致 |
| K90U → Mac | 发送成功 |
| 开机自启 | KernelSU → supervisor → xos 服务，全部通过 |
| 生命周期 | 连续 5 轮进入/退出，0 内核错误 |
| 固件能力位 | `wire_506_passthru_ampdu=1` |
| 恢复 | 退出/失败后原厂驱动和 Wi-Fi 正常回来 |

## 2. 状态与日志

```sh
# 当前状态
adb shell su -c 'cat /data/adb/warsaw-xos/state/status'
# IDLE_READY / XOS_READY / STOCK_RESTORED

# xos 服务
adb shell su -c 'service check com.domestic.xoscomm.IDomesticXOsComm/default'

# 驱动状态
adb shell su -c 'cat /sys/module/qca_cld3_kiwi_v2/parameters/pt_activate'
adb shell su -c 'cat /sys/module/qca_cld3_kiwi_v2/parameters/pt_fw_caps'

# 网卡
adb shell su -c 'ip -6 addr show xos0'

# 日志
adb shell su -c 'tail -20 /data/adb/warsaw-xos/state/supervisor.log'
adb shell su -c 'tail -20 /data/adb/warsaw-xos/state/runner.log'
adb shell su -c 'tail -20 /data/adb/warsaw-xos/state/bridge.log'

# 内核错误
adb shell su -c 'dmesg | grep -E "Oops|WARNING:|BUG:"'
```

## 3. 生命周期压力测试

自动循环：打开接收页 → 等 `XOS_READY` → 强制退出 → 等恢复。

```sh
adb shell su -c 'pm enable --user 0 \
  com.miui.mishare.connectivity/com.xiaomi.sharop.AirDropShareTrampolineActivity'

adb shell su -c 'am start --user 0 -a android.intent.action.SEND -t "image/*" \
  -n com.miui.mishare.connectivity/com.xiaomi.sharop.AirDropShareTrampolineActivity'

# 等 XOS_READY 后
adb shell su -c 'am force-stop com.miui.mishare.connectivity'

# 等 IDLE_READY / STOCK_RESTORED
```

实测 5 轮：

```
enter   3–4 s
restore 14–17 s（含 10 s idle grace）
dmesg   0 错误
内存    7.90G → 7.77G（正常波动）
```

## 4. 速度测试

### 4.1 文件大小采样不可用

MIShare 先写临时文件，传输完成后再移动；接收目录里看到的是完整文件，
无法从文件增长量算速度。

### 4.2 xos0 计数器不可用

`/sys/class/net/xos0/statistics/rx_bytes` 只记录了约 1.6 MB，
而实际传输了 1 GB——owly 的数据路径不经过 TAP 的字节统计。

### 4.3 推荐方法

1. 在 Mac 上准备测试文件；
2. 手机打开接收页，确认 `XOS_READY`；
3. 从 Mac 点发送时开始计时，到手机显示完成停止；
4. 速度 = 文件大小 ÷ 时间。

参考：1 GB 文件在 45 秒内完成，保守下限约 24 MB/s。

### 4.4 各设备组合实测（2026-12-18）

测试文件：1 GiB（1,073,741,824 字节）；时间取发送开始到接收完成，速度 = 1024 MiB ÷ 秒。
“Wi-Fi 开/关”指发送端和接收端各自的 Wi-Fi 开关；K90U 开启 Wi-Fi 时 AirDrop 运行在共存模式，
关闭 Wi-Fi 时运行在独占模式。

| 发送端 | 接收端 | 1 GiB 耗时 | 平均速度 |
|---|---|---:|---:|
| K90U（Wi-Fi 关） | MacBook（Wi-Fi 开） | 1m08s | ≈15.1 MiB/s |
| K90U（Wi-Fi 开） | MacBook（Wi-Fi 关） | 50s | ≈20.5 MiB/s |
| iPad（Wi-Fi 开） | iPad Pro（Wi-Fi 开） | 47s | ≈21.8 MiB/s |
| iPad（Wi-Fi 关） | iPad Pro（Wi-Fi 关） | 21s | ≈48.8 MiB/s |
| iPad Pro（Wi-Fi 关） | MacBook（Wi-Fi 开） | 1m22s | ≈12.5 MiB/s |
| iPad Pro（Wi-Fi 关） | MacBook（Wi-Fi 关） | 17s | ≈60.2 MiB/s |
| K90U（Wi-Fi 关） | MacBook（Wi-Fi 关） | 27s | ≈37.9 MiB/s |

结论：

- 两端都关闭 Wi-Fi 最快：K90U → MacBook 27 s（≈37.9 MiB/s，约为 Mac Wi-Fi 开启时的 2.5 倍）；
- **MacBook 开 Wi-Fi 是最大瓶颈**：iPad Pro → MacBook 从 17 s 慢到 1m22s（约 4.8 倍），
  K90U → MacBook 从 27 s 慢到 1m08s（约 2.5 倍）；原因是 macOS `awdl0` 与普通 Wi-Fi
  共用射频并限制 AWDL 占空比；
- 任一端 Wi-Fi 开启都会降速：iPad → iPad Pro 两端关闭 21 s，两端开启 47 s；
- K90U 开启 Wi-Fi 时为共存模式（Wi-Fi STA 与 AWDL PT 共用同一 5GHz 射频分时），
  大文件传输建议关闭共存开关（独占模式），并尽量关闭 Mac 的 Wi-Fi 或改用有线网络。

## 5. 文件完整性

```sh
adb shell su -c 'sha256sum /sdcard/Download/MiShare/AirDrop/<file>'
```

与 Mac 端：

```sh
shasum -a 256 <Mac 上的文件>
```

对比即可。

## 6. 恢复

```sh
# 正常退出
adb shell su -c 'am force-stop com.miui.mishare.connectivity'

# 手动恢复原厂
adb shell su -c 'sh /data/adb/warsaw-xos/radio.sh restore'

# 状态异常
adb shell su -c 'cat /data/adb/warsaw-xos/state/status'
```

如果 `saved.env` 损坏（全 0），删除后重新 restore：

```sh
adb shell su -c 'rm -f /data/adb/warsaw-xos/state/saved.env'
adb shell su -c 'sh /data/adb/warsaw-xos/radio.sh restore'
```

## 7. 未验证

- iPhone ↔ K90U；
- 传输中取消；
- 锁屏接收；
- 长时间/多轮重复发现；
- 内存压力；
- 其他 HyperOS 4 版本。

## 8. 已知现象

| 现象 | 说明 |
|---|---|
| 应用列表图标 | v0.4.10 起为简洁平面蓝底白色三角弧线自适应图标（应用名 `K90 Ultra`） |
| 分享入口偶尔消失 | OS4.0.x 会禁用 trampoline，supervisor 定时重新 enable |
| AirDrop 期间 Wi-Fi 断开 | 正常，射频被 AWDL 独占，退出后恢复 |
| `vendor` 版本是 4.0.10.1 | 系统层 4.0.11.0，vendor 层不同，`verify.sh` 按实际值校验 |
| 共存模式断连后搜不到 5GHz Wi-Fi | v0.4.11 修复：常驻会话 PT 占用 5GHz 时 STA 断连会导致 5GHz 扫描 `START_FAILED`；supervisor 检测到 Wi-Fi 开但未关联会自动退回原厂驱动恢复扫描，STA 重连稳定 5 秒后自动重新预热共存待机 |
| 共存模式退出后长时间占用 149 信道 | v0.4.12：退出 AirDrop 后保留 PT 会话 30 秒（可秒开）；超时自动 `radio.sh standby` 释放 PT/wonder/owly 回到低功耗 standby（Wi-Fi 重连一次，下次打开 AirDrop 约数秒） |