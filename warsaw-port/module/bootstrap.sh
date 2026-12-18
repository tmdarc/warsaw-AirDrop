#!/system/bin/sh
set -eu
moddir=${0%/*}
root=/data/adb/warsaw-xos
bb=/data/adb/ksu/bin/busybox
exec 6>"$root/state/bootstrap.lock"
"$bb" flock -n 6 6>&6 || exit 0
for i in $(seq 1 180); do test "$(getprop sys.boot_completed)" = 1 && break; sleep 1; done
test "$(getprop sys.boot_completed)" = 1
test ! -e "$moddir/disable" && test ! -e "$moddir/remove"
pid=$(cat "$root/state/supervisor.pid" 2>/dev/null || true)
case "$pid" in
 ''|*[!0-9]*) ;;
 *) if grep -zaq "$moddir/supervisor.sh" "/proc/$pid/cmdline" 2>/dev/null; then echo NATIVE_SUPERVISOR_ALREADY_RUNNING; exit 0; fi ;;
esac
. "$moddir/verify.sh"
if test -e "$root/state/saved.env"; then
 "$bb" timeout -s TERM -k 3 90 /system/bin/sh "$root/radio.sh" restore 6>&- || echo BOOT_RESTORE_FAILED >&2
 if test -e "$root/state/saved.env"; then
  mv "$root/state/saved.env" "$root/state/previous-boot.env" 2>/dev/null || true
 fi
fi
rm -f "$root/state/boot-approved" "$root/state/page-active" "$root/background-receive.enabled"
rm -f "$root/state/stop-supervisor" "$root/state/stop-broker"
verify_rc=0
KSU=true BOOTMODE=true verify_package "$moddir" >"$root/state/boot-guard.log" 2>&1 || verify_rc=$?
root=/data/adb/warsaw-xos
if test "$verify_rc" != 0; then
 cat "$root/state/boot-guard.log"
 echo BOOT_GUARD_BLOCKED
 touch "$moddir/disable"
 reason=$(grep 'INSTALL_REJECTED:' "$root/state/boot-guard.log" | tail -n 1)
 notification_result=$(cmd notification post -t 'K90 AirDrop disabled after compatibility change' k90_airdrop_guard "$reason" 2>&1) || true
 exit 1
fi
cat "$root/state/boot-guard.log"
if grep -q '^COMPATIBILITY_WARN$' "$root/state/boot-guard.log"; then
 reason=$(grep '^WARN:' "$root/state/boot-guard.log" | head -n 1)
 test -n "$reason" || reason='kernel or app build is not covered by compat/'
 echo "$reason" > "$root/state/compat-warn"
 if ! grep -qxF "$reason" "$root/state/compat-warn-notified" 2>/dev/null; then
  cmd notification post -t 'K90 AirDrop: limited compatibility mode' k90_airdrop_compat \
   "$reason. Normal Wi-Fi is unaffected; the AirDrop backend stays inactive." >/dev/null 2>&1 || true
  echo "$reason" > "$root/state/compat-warn-notified"
 fi
else
 rm -f "$root/state/compat-warn" "$root/state/compat-warn-notified"
fi
boot_id=$(cat /proc/sys/kernel/random/boot_id)
if test -f "$root/state/safe-boot" && test "$(cat "$root/state/safe-boot" 2>/dev/null || true)" = "$boot_id"; then
 echo 'SAFE_BOOT_MODE: 上次开机未稳定完成，本次仅保留原厂 Wi-Fi（不加载自定义驱动）；重启后会重新尝试。' > "$root/state/compat-warn"
 cmd notification post -t 'K90 AirDrop: 安全模式' k90_airdrop_safeboot \
  '上次开机未稳定完成，本次仅保留原厂 Wi-Fi，重启后自动重试。' >/dev/null 2>&1 || true
fi
manifest=$(sha256sum "$moddir/files.sha256" | awk '{print $1}')
printf '%s:%s\n' "$boot_id" "$manifest" > "$root/state/boot-approved"
cmd appops set org.annibale.xoscompat android:write_settings allow >/dev/null 2>&1 || true
start_rc=0
sh "$moddir/backend-action.sh" start 6>&- || start_rc=$?
# Stability confirmation for the boot watchdog (post-fs-data.sh): once the
# backend has been up for a settle window without a reset, the boot counts as
# successful and the failure counter is cleared. A crash earlier keeps the
# counter, so the next boot falls back to safe mode and then self-disables.
settle=${K90_BOOT_SETTLE_SEC:-20}
(
 sleep "$settle"
 test "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)" = "$boot_id" || exit 0
 test ! -e "$moddir/disable" && test ! -e "$moddir/remove" || exit 0
 echo 0 > "$root/state/boot-attempts"
 echo "$boot_id" > "$root/state/boot-ok"
 rm -f "$root/state/safe-boot"
 echo "WATCHDOG_CONFIRMED boot=$boot_id backend_rc=$start_rc $(date 2>/dev/null)" >> "$root/state/boot-watchdog.log"
) 6>&- </dev/null >/dev/null 2>&1 &
# Firmware auto-fetch: when the verified EZIF image is not installed yet,
# obtain it from Samsung FUS in the background (throttled to one attempt/hour).
if test ! -f "$moddir/payload/firmware/ezif.bin" && test -f "$moddir/fetch-firmware.sh"; then
 last=$(cat "$root/state/firmware-fetch.attempt" 2>/dev/null || echo 0)
 case "$last" in ''|*[!0-9]*) last=0 ;; esac
 now=$(date +%s 2>/dev/null || echo 0)
 case "$now" in ''|*[!0-9]*) now=0 ;; esac
 if test "$now" -eq 0 || test $((now - last)) -ge 3600; then
  echo "$now" > "$root/state/firmware-fetch.attempt" 2>/dev/null || true
  (
   sleep 15
   sh "$moddir/fetch-firmware.sh" -q >/dev/null 2>&1 || true
  ) 6>&- </dev/null >/dev/null 2>&1 &
 fi
fi
echo NATIVE_SESSION_BRIDGE_READY
