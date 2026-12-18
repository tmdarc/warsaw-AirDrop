#!/system/bin/sh
set -eu
moddir=${0%/*}
R=/data/adb/warsaw-xos
mode_file=$R/coexist.mode
BB=""
for cand in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
 if test -x "$cand"; then BB="$cand"; break; fi
done

current_mode() {
 case "$(tr -d '\r\n ' < "$mode_file" 2>/dev/null || true)" in
  on|1|true|yes) echo on ;;
  *) echo off ;;
 esac
}

lock_toggle() {
 test -n "$BB"
 exec 8>"$R/coexist.lock"
 i=0
 while ! "$BB" flock -n 8 8>&8; do
  i=$((i + 1))
  if test "$i" -ge 600; then
   echo "TOGGLE_BUSY" >&2
   exit 75
  fi
  sleep 0.1
 done
}

radio_run() {
 rc=0
 sh "$R/radio.sh" "$@" || rc=$?
 return "$rc"
}

coexist_ready() {
 test -e "$R/state/saved.env" || return 1
 grep -q '^saved_coexist=1$' "$R/state/saved.env" 2>/dev/null || return 1
 test -e /sys/module/qca_cld3_kiwi_v2/parameters/pt_sta_coexist || return 1
 grep -qx Y /sys/module/qca_cld3_kiwi_v2/parameters/pt_sta_coexist || return 1
 test -e /sys/module/qca_cld3_kiwi_v2/parameters/pt_coex_5g_override || return 1
 grep -qx Y /sys/module/qca_cld3_kiwi_v2/parameters/pt_coex_5g_override || return 1
 grep -q ' /vendor/firmware_mnt/image/kiwi/amss20.bin ' /proc/1/mountinfo || return 1
 return 0
}

status() {
 echo "MODULE_VERSION=$(sed -n 's/^version=//p' "$moddir/module.prop" 2>/dev/null | head -n 1)"
 echo "COEXIST_MODE=$(current_mode)"
 echo "RADIO_STATE=$(cat "$R/state/status" 2>/dev/null || echo UNKNOWN)"
 hook_state=missing
 if pm path org.annibale.xoscompat >/dev/null 2>&1; then
  hook_state=installed
  if test -x /data/adb/lspd/cli && /data/adb/lspd/cli modules ls 2>/dev/null | grep -qE '^org\.annibale\.xoscompat[[:space:]]+[0-9]+[[:space:]]+enabled'; then
   hook_state=enabled
  fi
 fi
 echo "HOOK_STATUS=$hook_state"
 firmware=missing
 if test -f "$moddir/payload/firmware/ezif.bin" && test "$(sha256sum "$moddir/payload/firmware/ezif.bin" 2>/dev/null | awk '{print $1}')" = "37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f"; then
  firmware=present
 fi
 echo "FIRMWARE_STATUS=$firmware"
 if test -f "$R/state/firmware-fetch.error"; then
  echo "FIRMWARE_FETCH_ERROR=$(cat "$R/state/firmware-fetch.error" 2>/dev/null | head -n 1)"
 else
  echo "FIRMWARE_FETCH_ERROR="
 fi
 if test -f "$R/state/boot-attempts" && test "$(cat "$R/state/boot-attempts" 2>/dev/null || echo 1)" != 0 && test "$(cat "$R/state/boot-attempts" 2>/dev/null || echo 1)" != 1; then
  echo "SAFE_BOOT_ACTIVE=1"
 else
  echo "SAFE_BOOT_ACTIVE=0"
 fi
 if cmd wifi status 2>/dev/null | grep -q 'Wifi is connected to'; then
  echo "WIFI_STATE=connected"
  cmd wifi status 2>/dev/null | sed -n 's/^Wifi is connected to /WIFI_SSID=/p' | head -n 1
 else
  echo "WIFI_STATE=disconnected"
  echo "WIFI_SSID="
 fi
 freq=$(iw dev wlan0 link 2>/dev/null | sed -n 's/^[[:space:]]*freq:[[:space:]]*//p' | head -n 1 || true)
 echo "WIFI_FREQ=$freq"
}

case "${1:-status}" in
 on)
  umask 077
  mkdir -p "$R" "$R/state"
  lock_toggle
  printf '%s\n' on > "$mode_file.tmp"
  mv "$mode_file.tmp" "$mode_file"
  setprop sys.xos.coexist 1
  echo "COEXIST_MODE=on"
  state=$(cat "$R/state/status" 2>/dev/null || echo UNKNOWN)
  case "$state" in
   XOS_READY|ENTERING)
    echo "NOTE_SESSION_ACTIVE=1"
    ;;
   *)
    rc=0
    if test -x "$R/radio.sh"; then
     radio_run reconcile >/dev/null 2>&1 || rc=$?
    else
     rc=1
    fi
    if test "$rc" = 0 && coexist_ready; then
     echo "NOTE_SESSION_ACTIVE=0"
     echo "NOTE_PREPARED=1"
    else
     echo "NOTE_SESSION_ACTIVE=0"
     echo "NOTE_PREPARED=0"
     if test "$rc" != 0; then
      echo "NOTE_RADIO_RC=$rc"
      echo "radio reconcile failed (rc=$rc)" >&2
     fi
    fi
    ;;
  esac
  ;;
 off)
  umask 077
  mkdir -p "$R" "$R/state"
  lock_toggle
  printf '%s\n' off > "$mode_file.tmp"
  mv "$mode_file.tmp" "$mode_file"
  echo "COEXIST_MODE=off"
  state=$(cat "$R/state/status" 2>/dev/null || echo UNKNOWN)
  case "$state" in
   XOS_READY|ENTERING)
    saved_coex=$(sed -n 's/^saved_coexist=//p' "$R/state/saved.env" 2>/dev/null | head -n 1 || true)
    if test "$saved_coex" != 1; then
     setprop sys.xos.coexist 0
    fi
    echo "NOTE_SESSION_ACTIVE=1"
    ;;
   *)
    setprop sys.xos.coexist 0
    rc=0
    if test -x "$R/radio.sh"; then
     radio_run reconcile >/dev/null 2>&1 || rc=$?
    else
     rc=1
    fi
    state=$(cat "$R/state/status" 2>/dev/null || echo UNKNOWN)
    saved_coex=$(sed -n 's/^saved_coexist=//p' "$R/state/saved.env" 2>/dev/null | head -n 1 || true)
    mounted=0
    if grep -q ' /vendor/firmware_mnt/image/kiwi/amss20.bin ' /proc/1/mountinfo; then mounted=1; fi
    state_ok=0
    case "$state" in IDLE_READY|UNSUPPORTED_KERNEL) state_ok=1 ;; esac
    if test "$rc" = 0 && test ! -e "$R/state/saved.env" && test "$state_ok" = 1 &&
       test ! -e /sys/module/qca_cld3_kiwi_v2/parameters/pt_sta_coexist && test "$mounted" = 0; then
     echo "NOTE_SESSION_ACTIVE=0"
     echo "NOTE_STOCK_RESTORED=1"
    elif test "$rc" = 0 && { test "$state" = XOS_READY || test "$state" = ENTERING; } && test "$saved_coex" != 1; then
     setprop sys.xos.coexist 0
     echo "NOTE_SESSION_ACTIVE=1"
    else
     echo "NOTE_SESSION_ACTIVE=0"
     echo "NOTE_STOCK_RESTORED=0"
     echo "radio reconcile failed (rc=$rc state=$state)" >&2
     exit 1
    fi
    ;;
  esac
  ;;
 status) status ;;
 *) echo "usage: $0 on|off|status" >&2; exit 2 ;;
esac
