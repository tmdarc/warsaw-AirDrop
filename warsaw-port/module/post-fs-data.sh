#!/system/bin/sh
moddir=${0%/*}
root=/data/adb/warsaw-xos
state=$root/state
umask 077
mkdir -p "$state"
rm -f "$state/boot-approved" "$state/page-active"

# Boot watchdog: every boot is counted until bootstrap.sh confirms it stayed up
# after the backend started. A crash/reset before that point leaves boot-ok
# unset; the next boot sees the abnormal boot reason and raises the counter.
#   attempts == 2 : safe boot (stock Wi-Fi only, custom drivers blocked)
#   attempts >= 3 : module disables itself so the phone always boots
# A clean user shutdown/reboot ("reboot*", "*shutdown*") resets the counter.
if test -f "$state/auto-disabled"; then
 # Module is running again after an automatic disable: the user re-enabled it.
 rm -f "$state/auto-disabled" "$state/safe-boot"
 echo 0 > "$state/boot-attempts"
 echo "WATCHDOG_REARMED boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null) $(date 2>/dev/null)" >> "$state/boot-watchdog.log"
fi
. "$moddir/early-guard.sh"
if ! early_guard > "$state/early-boot-guard.log" 2>&1; then
 touch "$moddir/disable"
 exit 0
fi

boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
if test -f "$state/safe-boot" && test "$(cat "$state/safe-boot" 2>/dev/null)" != "$boot_id"; then
 rm -f "$state/safe-boot"
fi
attempts=$(cat "$state/boot-attempts" 2>/dev/null || echo 0)
case "$attempts" in ''|*[!0-9]*) attempts=0 ;; esac
bootreason=$(getprop ro.boot.bootreason 2>/dev/null || true)
case "$bootreason" in
 reboot*|*shutdown*) attempts=0 ;;
 *userrequested*) attempts=0 ;;
esac
attempts=$((attempts + 1))
echo "$attempts" > "$state/boot-attempts"
if test "$attempts" -ge 3; then
 echo "WATCHDOG_DISABLED attempts=$attempts boot=$boot_id reason=$bootreason $(date 2>/dev/null)" >> "$state/boot-watchdog.log"
 echo "$boot_id" > "$state/auto-disabled"
 echo "自动保护：连续 $attempts 次开机未稳定完成，已自动禁用模块以保证正常开机。请查看 /data/adb/warsaw-xos/state/boot-watchdog.log，确认无异常后在 KernelSU 管理器中重新启用。" > "$state/boot-watchdog-reason"
 touch "$moddir/disable"
 exit 0
fi
if test "$attempts" -ge 2; then
 echo "$boot_id" > "$state/safe-boot"
 echo "WATCHDOG_SAFE_BOOT attempts=$attempts boot=$boot_id reason=$bootreason $(date 2>/dev/null)" >> "$state/boot-watchdog.log"
fi
