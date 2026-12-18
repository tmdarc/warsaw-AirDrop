#!/system/bin/sh
# Audited high-speed (EZIF + dynamic multi-peer HW TX A-MPDU + VHT80 2SS MCS9 SGI80 + A-MSDU + RX BA win=256) xos0 backend for native MIShare.
set -eu

R=/data/adb/warsaw-xos
STATE=$R/state
RADIO=$R/radio
NATIVE=$R/native
BB=""
for cand in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
 if test -x "$cand"; then BB="$cand"; break; fi
done
test -n "$BB"
W=/sys/module/qca_cld3_kiwi_v2
AMSS=/vendor/firmware_mnt/image/kiwi/amss20.bin
STOCK=/vendor_dlkm/lib/modules/qca_cld3_kiwi_v2.ko
PCI=/sys/bus/pci/devices/0000:01:00.0/power/control
CANDIDATE=37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f
TABLE=10074
IFACE=xos0
COMPAT=$R/compat
kernel_id=
kernel_ok=0
safe_boot=0
_safe_marker=$(cat "$STATE/safe-boot" 2>/dev/null || true)
if test -n "$_safe_marker" && test "$_safe_marker" = "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)"; then
 safe_boot=1
fi

test "$(id -u)" = 0
test "$(getprop ro.product.device)" = warsaw
if test -f "$COMPAT/lib.sh"; then
 . "$COMPAT/lib.sh"
 kernel_id=$(compat_kernel_resolve "$COMPAT" "$(uname -r)" 2>/dev/null || true)
 case "${1:-status}" in
  status) ;;
  *)
   if test "$safe_boot" != 1 && test -n "$kernel_id" && compat_kernel_stock_ok "$COMPAT" "$kernel_id" "$STOCK" &&
      compat_kernel_config_ok "$COMPAT" "$kernel_id"; then
    kernel_ok=1
   fi ;;
 esac
else
 echo "WARN: compatibility profiles missing; backend will stay inactive" >&2
fi
# Fast query used by the supervisor; no lock or mount namespace needed.
case "${1:-status}" in kernel) test "$kernel_ok" = 1; exit $? ;; esac
if test "$(readlink /proc/self/ns/mnt)" != "$(readlink /proc/1/ns/mnt)"; then
 exec "$BB" nsenter -t 1 -m /system/bin/sh "$R/radio.sh" "$@"
fi
umask 077
mkdir -p "$STATE" "$NATIVE"
exec 9>"$STATE/radio.lock"
if ! "$BB" flock -n 9 9>&9; then
 wait_ticks=0
 while ! "$BB" flock -n 9 9>&9; do
  wait_ticks=$((wait_ticks + 1))
  if test "$wait_ticks" -ge 1200; then
   echo "RADIO_BUSY_TIMEOUT" >&2
   exit 75
  fi
  sleep 0.1
 done
fi

bounded() { "$BB" timeout -s TERM -k 2 25 "$@" 9>&-; }
check() { echo "$1  $2" | sha256sum -c -; }
# Restore must stay possible even if compat/ was removed; enter is already
# blocked by kernel_ok=0 in that case.
firmware_check() {
 if type compat_firmware_ok >/dev/null 2>&1; then
  compat_firmware_ok "$COMPAT" "$AMSS"
 else
  return 0
 fi
}
coexist_enabled() {
 _coexist_value=$(tr -d '\r\n ' < "$R/coexist.mode" 2>/dev/null || true)
 case "$_coexist_value" in on|1|true|yes) return 0 ;; *) return 1 ;; esac
}
# The custom coexist driver cannot serve a SoftAP; keep coexist disarmed while
# the hotspot is active (supervisor re-arms it after the hotspot is turned off
# and Wi-Fi reconnects).
hotspot_active() {
 iw dev 2>/dev/null | grep -qE '^[[:space:]]*type AP$' && return 0
 for _hs in /sys/class/net/ap_br* /sys/class/net/softap* /sys/class/net/swlan*; do
  test -e "$_hs" && return 0
 done
 case "$(getprop sys.wifiap.enabled 2>/dev/null || true)" in 1|true|on) return 0 ;; esac
 case "$(getprop init.svc.vendor.hostapd 2>/dev/null || true):$(getprop init.svc.hostapd 2>/dev/null || true)" in
  running:*|*:running) return 0 ;;
 esac
 dumpsys wifi 2>/dev/null | grep -qE 'SoftAp.*(ENABLED|StartedState|mState=ENABLED)|mApInterfaceName=(ap|swlan|softap)' && return 0
 return 1
}
sync_coexist_prop() {
 if coexist_enabled; then setprop sys.xos.coexist 1; else setprop sys.xos.coexist 0; fi
}
saved_field() {
 sed -n "s/^$1=//p" "$STATE/saved.env" 2>/dev/null | head -n 1
}
coexist_stack_loaded() {
 test "$(saved_field saved_coexist)" = 1 || return 1
 test -e "$W/parameters/pt_sta_coexist" && grep -qx Y "$W/parameters/pt_sta_coexist" || return 1
 grep -q " $AMSS " /proc/1/mountinfo
}
coexist_pt_live() {
 test -e /sys/module/wonder || return 1
 test -e "$W/parameters/pt_activate" || return 1
 grep -q 'phase=3 error=0 closing=0' "$W/parameters/pt_activate" 2>/dev/null
}

setstate() {
 echo "$1" > "$STATE/status"
 echo "$1" > "$NATIVE/status"
 echo "RADIO_STATE=$1"
 case "$1" in
  ENTERING|XOS_READY|RESTORING|COEXIST_PREPARING) setprop sys.xos.exclusive 1 ;;
  *) setprop sys.xos.exclusive 0 ;;
 esac
}

wait_wifi() {
 if test "$(settings get global wifi_on)" != 1; then return 0; fi
 for i in $(seq 1 15); do
  if cmd wifi status 2>/dev/null | grep -q 'Wifi is connected to'; then
   echo WIFI_CONNECTED
   return 0
  fi
  if test "$i" = 2 || test "$i" = 8; then
   cmd wifi start-scan >/dev/null 2>&1 || true
  fi
  sleep 1
 done
 echo WIFI_RECONNECT_RETRY_CYCLE
 cmd wifi set-wifi-enabled disabled >/dev/null 2>&1 || true
 for i in $(seq 1 10); do
  if cmd wifi status 2>/dev/null | grep -q 'Wifi is disabled'; then break; fi
  sleep 0.5
 done
 sleep 2
 cmd wifi set-wifi-enabled enabled >/dev/null 2>&1 || true
 sleep 2
 cmd wifi start-scan >/dev/null 2>&1 || true
 for i in $(seq 1 20); do
  if cmd wifi status 2>/dev/null | grep -q 'Wifi is connected to'; then
   echo WIFI_CONNECTED
   return 0
  fi
  if test "$i" = 8; then
   cmd wifi start-scan >/dev/null 2>&1 || true
  fi
  sleep 1
 done
 echo WIFI_RECONNECT_TIMEOUT
 return 1
}

stock_clean() {
 test ! -e "$NATIVE/saved.env"
 test ! -e /sys/module/wonder
 test ! -e /sys/module/houji_wonder_bridge
 test ! -e /sys/class/net/wonder0
 test ! -e /sys/class/net/wondertap0
 test ! -e /sys/class/net/owly0
 test ! -e /sys/class/net/"$IFACE"
}

stock_environment() {
 stock_clean
 firmware_check
}

stock_files() {
 stock_environment
 test -e "$W/notes/.note.gnu.build-id"
}

boot_id() { cat /proc/sys/kernel/random/boot_id; }

load_idle() {
 sync_coexist_prop
 if test "$kernel_ok" != 1; then
  setstate UNSUPPORTED_KERNEL
  if test "$safe_boot" = 1; then
   echo "SAFE_BOOT_ACTIVE: previous boot did not stabilize; stock Wi-Fi only until reboot" >&2
  else
   echo "KERNEL_SET_UNSUPPORTED: kernel=$(uname -r) set=${kernel_id:-none}" >&2
  fi
  return 0
 fi
 if test -e "$STATE/saved.env"; then
  if coexist_enabled && coexist_stack_loaded; then
   setstate IDLE_READY
   return 0
  fi
  if coexist_stack_loaded; then
   echo LOAD_IDLE_COEXIST_DISABLED_RESTORE
   restore || return 1
  else
   echo "LOAD_IDLE_ACTIVE_SESSION" >&2
   return 1
  fi
 fi
 if coexist_enabled; then
  if coexist_prepare; then
   boot_id > "$STATE/idle.boot"
   setstate IDLE_READY
   return 0
  fi
  echo "COEXIST_PREPARE_FALLBACK: using stock idle backend"
 fi
 if test "$(cat "$STATE/idle.boot" 2>/dev/null || true)" = "$(boot_id)" &&
    test -d /sys/module/houji_wonder_bridge &&
    test "$(cat /proc/sys/net/wonder/wonder_enable 2>/dev/null || true)" = 1; then
  setstate IDLE_READY
  return
 fi
 stock_files
 (cd "$R" && sha256sum -c installation.sha256)
 bounded insmod "$RADIO/houji_wonder_bridge.ko"
 if ! bounded insmod "$RADIO/wonder.ko" synthetic_provider=1; then
  bounded rmmod houji_wonder_bridge
  return 1
 fi
 if test "$(cat /proc/sys/net/wonder/wonder_enable 2>/dev/null || true)" != 1; then
  bounded rmmod wonder
  bounded rmmod houji_wonder_bridge
  return 1
 fi
 boot_id > "$STATE/idle.boot"
 setstate IDLE_READY
}

unload_idle() {
 if test "$(cat "$STATE/idle.boot" 2>/dev/null || true)" != "$(boot_id)"; then
  return 0
 fi
 if test -d /sys/module/wonder; then bounded rmmod wonder; fi
 if test -d /sys/module/houji_wonder_bridge; then bounded rmmod houji_wonder_bridge; fi
 rm "$STATE/idle.boot"
}

clean_routes() {
 for priority in 10980 10981 10982; do
  while ip -6 rule del priority "$priority" 2>/dev/null; do :; done
 done
 ip -6 route flush table "$TABLE" 2>/dev/null || true
}

ensure_rule() {
 prio="$1"
 pattern="$2"
 shift 2
 matches=$(printf '%s\n' "$rules_dump" | grep -cE "^$prio:[[:space:]]+$pattern[[:space:]]*$" || true)
 total=$(printf '%s\n' "$rules_dump" | grep -cE "^$prio:[[:space:]]" || true)
 if test "$matches" = 1 && test "$total" = 1; then
  return 0
 fi
 while ip -6 rule del priority "$prio" 2>/dev/null; do :; done
 ip -6 rule add priority "$prio" "$@"
}

routes() {
 addr=$(ip -6 -o addr show dev "$IFACE" scope link 2>/dev/null | grep -vE 'tentative|dadfailed' | awk '$3=="inet6"{sub(/\/.*/, "", $4); print $4; exit}')
 case "$addr" in fe80:*) ;; *) return 1 ;; esac
 ip -6 route replace fe80::/64 dev "$IFACE" table "$TABLE"
 ip -6 route replace ff00::/8 dev "$IFACE" table "$TABLE"
 rules_dump=$(ip -6 rule show 2>/dev/null || true)
 ensure_rule 10980 "from all[[:space:]]+to fe80::/64[[:space:]]+oif $IFACE[[:space:]]+uidrange 0-0[[:space:]]+lookup $TABLE" to fe80::/64 oif "$IFACE" uidrange 0-0 lookup "$TABLE"
 ensure_rule 10981 "from all[[:space:]]+to ff00::/8[[:space:]]+oif $IFACE[[:space:]]+uidrange 0-0[[:space:]]+lookup $TABLE" to ff00::/8 oif "$IFACE" uidrange 0-0 lookup "$TABLE"
 ensure_rule 10982 "from $addr(/128)?[[:space:]]+lookup $TABLE" from "$addr/128" lookup "$TABLE"
}

runner_alive() {
 pid=$(cat "$STATE/runner.pid" 2>/dev/null || true)
 case "$pid" in ''|*[!0-9]*) return 1 ;; esac
 if ! kill -0 "$pid" 2>/dev/null; then return 1; fi
 tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q "owly-xosd $IFACE "
}

stop_runner() {
 pid=$(cat "$STATE/runner.pid" 2>/dev/null || true)
 case "$pid" in
  ''|*[!0-9]*) ;;
  *)
   if kill -0 "$pid" 2>/dev/null && tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -qE "(owly-xosd|houji-owly-app) $IFACE "; then
    kill -TERM "$pid" 2>/dev/null || true
    for i in $(seq 1 15); do
     if ! kill -0 "$pid" 2>/dev/null; then break; fi
     sleep 0.2
    done
    if kill -0 "$pid" 2>/dev/null; then
     kill -KILL "$pid" 2>/dev/null || true
     sleep 0.5
    fi
   fi ;;
 esac
 rm -f "$STATE/runner.pid"
 for i in $(seq 1 15); do
  if test ! -e "/sys/class/net/$IFACE"; then break; fi
  sleep 0.2
 done
 test ! -e "/sys/class/net/$IFACE"
 if test -e /sys/class/net/wonder0; then iw dev wonder0 del 2>/dev/null || true; fi
 clean_routes
}

restore_service() {
 if test "$(getprop "init.svc.$1")" != "$2"; then
  case "$2" in
   running) start "$1" ;;
   stopped) stop "$1" ;;
   *) return 1 ;;
  esac
 fi
 for i in $(seq 1 12); do
  if test "$(getprop "init.svc.$1")" = "$2"; then return 0; fi
  sleep 1
 done
 return 1
}

restore_stock_settings() {
 echo "$saved_pci" > "$PCI" 2>/dev/null || true
 restore_service vendor.cnd "$saved_cnd" || echo "WARN: vendor.cnd restore failed"
 restore_service vendor.wifi_hal_legacy "$saved_hal" || echo "WARN: wifi_hal_legacy restore failed"
 if test "$saved_hal" = running; then
  for i in $(seq 1 16); do
   if test -e /sys/class/net/wlan0; then break; fi
   sleep 0.5
  done
 fi
 setprop sys.xos.exclusive 0
 if test "$saved_scan" = 1; then
  cmd wifi set-scan-always-available enabled >/dev/null 2>&1 || true
 else
  cmd wifi set-scan-always-available disabled >/dev/null 2>&1 || true
 fi
 if test "${saved_wifi:-1}" = 1; then
  cmd wifi set-wifi-enabled enabled >/dev/null 2>&1 || true
  wait_wifi || echo WIFI_RECONNECT_PENDING
 else
  cmd wifi set-wifi-enabled disabled >/dev/null 2>&1 || true
 fi
 test "$(getprop init.svc.vendor.cnd)" = "$saved_cnd" || echo "WARN: vendor.cnd state mismatch"
 test "$(getprop init.svc.vendor.wifi_hal_legacy)" = "$saved_hal" || echo "WARN: wifi_hal_legacy state mismatch"
 test "$(settings get global wifi_on)" = "${saved_wifi:-1}" || echo "WARN: wifi_on state mismatch"
 test "$(settings get global wifi_scan_always_enabled)" = "$saved_scan" || echo "WARN: wifi_scan_always_enabled state mismatch"
 test "$(cat "$PCI")" = "$saved_pci" || echo "WARN: pci power state mismatch"
 return 0
}

snapshot() {
 test ! -e "$STATE/saved.env"
 case "$(getprop sys.xos.exclusive)" in ''|0) ;; *) return 1 ;; esac
 stock_files
 wifi=$(settings get global wifi_on)
 scan=$(settings get global wifi_scan_always_enabled)
 cnd=$(getprop init.svc.vendor.cnd)
 hal=$(getprop init.svc.vendor.wifi_hal_legacy)
 pci=$(cat "$PCI")
 case "$wifi" in 0|1) ;; *) return 1 ;; esac
 case "$scan" in 0|1) ;; *) return 1 ;; esac
 case "$cnd:$hal" in running:running|stopped:stopped|running:stopped|stopped:running) ;; *) return 1 ;; esac
 case "$pci" in auto|on) ;; *) return 1 ;; esac
 country=$(cmd wifi get-country-code | sed -n 's/^Wifi Country Code = \([A-Z][A-Z]\)$/\1/p')
 phy=$(iw dev wlan0 info 2>/dev/null | awk '$1 == "wiphy" { print $2 }')
 if test -n "$phy" && test -n "$country"; then
  case "$phy" in ''|*[!0-9]*) return 1 ;; esac
  iw phy "phy$phy" reg get > "$STATE/stock-reg.txt"
 elif test -s "$STATE/stock-reg.txt"; then
  country=$(sed -n 's/^country \([A-Z][A-Z]\):.*/\1/p' "$STATE/stock-reg.txt" | head -n 1)
 else
  return 1
 fi
 test -n "$country"
 grep -q "^country $country:" "$STATE/stock-reg.txt"
 awk '
  {
    rule=$0
    gsub(/[()@,]/, " ", rule)
    sub(/^[[:space:]]+/, "", rule)
    split(rule, f, /[[:space:]]+/)
    if (f[2] == "-" && f[1] + 0 <= 5735 && f[3] + 0 >= 5815 &&
        f[4] + 0 >= 80 && $0 !~ /NO-IR|PASSIVE-SCAN|DFS/) allowed=1
  }
  END { exit !allowed }
 ' "$STATE/stock-reg.txt"
 coexist=0
 coex_5g=0
 sta_freq=0
 if coexist_enabled && test "$wifi" = 1; then
  sta_freq=$(iw dev wlan0 link 2>/dev/null | sed -n 's/^[[:space:]]*freq:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1 || true)
  case "$sta_freq" in ''|*[!0-9]*) sta_freq=0 ;; esac
  if test "$sta_freq" -ge 2412 && test "$sta_freq" -le 2472; then
   coexist=1
   coex_5g=0
  elif { test "$sta_freq" -ge 5180 && test "$sta_freq" -le 5240; } || \
       { test "$sta_freq" -ge 5745 && test "$sta_freq" -le 5825; }; then
   coexist=1
   coex_5g=1
  fi
  if test "$coexist" = 1; then
   echo "COEXIST_PLAN sta_freq=$sta_freq coex_5g=$coex_5g"
  else
   echo "COEXIST_FALLBACK sta_freq=$sta_freq reason=unsupported_or_not_connected"
  fi
 fi
 umask 077
 printf 'saved_wifi=%s\nsaved_scan=%s\nsaved_cnd=%s\nsaved_hal=%s\nsaved_pci=%s\nsaved_boot=%s\nsaved_coexist=%s\nsaved_coex_5g=%s\nsaved_sta_freq=%s\nsaved_country=%s\n' \
  "$wifi" "$scan" "$cnd" "$hal" "$pci" "$(cat /proc/sys/kernel/random/boot_id)" "$coexist" "$coex_5g" "$sta_freq" "$country" > "$STATE/snapshot.tmp"
 mv "$STATE/snapshot.tmp" "$STATE/saved.env"
 echo "REGULATORY_COUNTRY=$country WIDTH80_ALLOWED=yes"
}

capture_session_stats() {
 test -d "$W/parameters" || return 0
 (
  umask 077
  if test -s "$STATE/last-session-stats.txt"; then
   cp "$STATE/last-session-stats.txt" "$STATE/prev-session-stats.txt" || true
  fi
  {
   for p in pt_remote_rx_window pt_fw_caps pt_rate_stats pt_ampdu_peak pt_rx_msdu_stats pt_remote_peer_ctl pt_remote_peer_stats pt_tx_stats pt_hdd_tx_stats pt_tx_observe; do
    if test -r "$W/parameters/$p"; then
     printf '== %s ==\n' "$p"
     cat "$W/parameters/$p" || true
     printf '\n'
    fi
   done
  } > "$STATE/last-session-stats.txt"
 ) 2>/dev/null || true
}

start_coexist_session() {
 # Custom qca is already loaded in pt_sta_coexist mode and EZIF is mounted.
 if ! iw dev wlan0 link 2>/dev/null | grep -q 'Connected to '; then
  cmd wifi set-wifi-enabled enabled >/dev/null 2>&1 || true
  wait_wifi >/dev/null 2>&1 || true
 fi
 {
  echo '=== CMD_WIFI_STATUS_BEFORE_PT ==='
  cmd wifi status 2>&1 || true
  echo '=== IW_WLAN0_LINK_BEFORE_PT ==='
  iw dev wlan0 link 2>&1 || true
 } > "$STATE/coexist-wlan0-before.txt"
 if grep -q 'Connected to ' "$STATE/coexist-wlan0-before.txt"; then
  echo COEXIST_WLAN0_CONNECTED=1
 else
  echo COEXIST_WLAN0_CONNECTED=0
 fi
 echo on > "$PCI"
 pt_ok=0
 for i in $(seq 1 10); do
  if bounded sh -c 'echo 1 > /sys/module/qca_cld3_kiwi_v2/parameters/pt_activate' 2>/dev/null; then
   pt_ok=1
   break
  fi
  sleep 1
 done
 test "$pt_ok" = 1
 cat "$W/parameters/pt_fw_caps" > "$STATE/fw-caps.txt"
 bounded insmod "$RADIO/wonder.ko" synthetic_provider=1
 phy=$(iw phy | awk '$0 == "Wiphy wonder" { found=1; next } found && $1 == "wiphy" && $2 == "index:" { print $3; exit }')
 case "$phy" in ''|*[!0-9]*) return 1 ;; esac
 bounded "$R/wonder-init" create "$phy"
 bounded "$R/wonder-init" cache "$phy" "$(cat /sys/class/net/wonder0/ifindex)" vht80-2ss-mcs9-sgi "$country" 149
 ip link set dev wonder0 mtu 8192
 bounded ip link set dev wonder0 up
 if ! iw dev wonder0 info | grep -q 'channel 149 (5745 MHz)'; then
  bounded iw dev wonder0 set channel 149 HT20
 fi
 iw dev wonder0 info | grep -q 'channel 149 (5745 MHz)'
 grep -q 'phase=3 error=0 closing=0 handle=1 freq=5745 ' "$W/parameters/pt_activate"
 grep -q 'wire_506_passthru_ampdu=1' "$W/parameters/pt_fw_caps"
 {
  echo '=== CMD_WIFI_STATUS_DURING_WONDER ==='
  cmd wifi status 2>&1 || true
  echo '=== IW_WLAN0_LINK_DURING_WONDER ==='
  iw dev wlan0 link 2>&1 || true
  echo '=== IW_WONDER0_INFO ==='
  iw dev wonder0 info 2>&1 || true
 } > "$STATE/coexist-wlan0-during.txt"
 if grep -q 'Connected to ' "$STATE/coexist-wlan0-during.txt"; then
  echo COEXIST_WLAN0_CONNECTED_DURING_WONDER=1
 else
  echo COEXIST_WLAN0_CONNECTED_DURING_WONDER=0
 fi
 start_xos
}

coexist_prepare() (
 # One-time switch from stock qca to custom qca in STA-coexist standby mode.
 # Wi-Fi reconnects here; later AirDrop enter/leave keep the same STA link.
 set -e
 test ! -e "$STATE/saved.env"
 if hotspot_active; then
  echo "COEXIST_PREPARE_FALLBACK sta_freq=0 reason=hotspot"
  return 1
 fi
 if test -e /sys/module/wonder || test -e /sys/module/houji_wonder_bridge; then
  unload_idle
 fi
 snapshot
 if test "${coexist:-0}" != 1; then
  rm -f "$STATE/saved.env"
  echo "COEXIST_PREPARE_FALLBACK sta_freq=${sta_freq:-0} reason=unsupported_or_not_connected"
  return 1
 fi
 . "$STATE/saved.env"
 trap 'rc=$?; trap - EXIT; if test "$rc" != 0; then echo "COEXIST_PREPARE_FAILED=$rc"; restore || setstate RESTORE_FAILED; fi; exit "$rc"' EXIT
 setstate COEXIST_PREPARING
 amss_ok=0
 if test -f "$RADIO/amss20.bin" && check "$CANDIDATE" "$RADIO/amss20.bin" >/dev/null 2>&1; then
  amss_ok=1
 else
  rm -f "$RADIO/amss20.bin"
  cp "$R/firmware/ezif.bin" "$RADIO/amss20.bin"
 fi
 chown system:system "$RADIO/amss20.bin"
 chmod 440 "$RADIO/amss20.bin"
 chcon u:object_r:firmware_file:s0 "$RADIO/amss20.bin"
 if test "$amss_ok" != 1; then
  check "$CANDIDATE" "$RADIO/amss20.bin"
 fi
 cmd wifi set-scan-always-available disabled >/dev/null 2>&1 || true
 cmd wifi set-wifi-enabled disabled >/dev/null 2>&1 || true
 for i in $(seq 1 80); do
  if cmd wifi status 2>/dev/null | grep -q 'Wifi is disabled'; then break; fi
  sleep 0.1
 done
 stop vendor.cnd
 stop vendor.wifi_hal_legacy
 for i in $(seq 1 240); do
  if test "$(getprop init.svc.vendor.cnd):$(getprop init.svc.vendor.wifi_hal_legacy)" = stopped:stopped && test "$(cat "$W/refcnt")" = 0; then break; fi
  if test $((i % 20)) = 0; then stop vendor.wifi_hal_legacy; fi
  sleep 0.05
 done
 test "$(getprop init.svc.vendor.cnd):$(getprop init.svc.vendor.wifi_hal_legacy)" = stopped:stopped
 test "$(cat "$W/refcnt")" = 0
 test -z "$(ls -A "$W/holders")"
 bounded rmmod qca_cld3_kiwi_v2
 test ! -e /dev/wlan
 mount --bind "$RADIO/amss20.bin" "$AMSS"
 "$BB" mount -i -o remount,bind,ro,nosuid,relatime "$RADIO/amss20.bin" "$AMSS"
 insmod "$RADIO/houji_wonder_bridge.ko"
 echo on > "$PCI"
 bounded insmod "$R/qca_cld3_kiwi_v2.ko" \
  country_code="${saved_country:-$country}" \
  pt_exclusive=0 \
  pt_sta_coexist=1 \
  pt_zero_serial=1 \
  pt_rx_metadata=1 \
  pt_vht80=1 \
  pt_vht80_2ss=1 \
  pt_rx_capacity_4224=1 \
  pt_rate_observe="${OWLY_RATE_OBSERVE:-0}" \
  pt_tx_observe="${OWLY_TX_OBS:-0}" \
  pt_single_ring="${OWLY_SINGLE_RING:-0}" \
  pt_rx_phy_peer=02:00:00:00:00:01 \
  pt_remote_multi=1 \
  pt_remote_assoc=0 \
  pt_remote_ast_override=1 \
  pt_remote_hash_override=1 \
  pt_remote_reo=2 \
  pt_remote_rx_window=256 \
  pt_tx_ampdu=1 \
  pt_dynamic_rate="${OWLY_DYNAMIC_RATE:-1}" \
  pt_tx_backpressure="${OWLY_TX_BACKPRESSURE:-1}" \
  pt_fw_addba=0 \
  pt_rx_msdu_buf=1 \
  pt_rx_ezif_marked=1 \
  pt_coex_5g_override=1
 test "$(cat "$W/parameters/pt_vht80")" = Y
 test "$(cat "$W/parameters/pt_vht80_2ss")" = Y
 test "$(cat "$W/parameters/pt_rx_capacity_4224")" = Y
 test "$(cat "$W/parameters/pt_sta_coexist")" = Y
 test "$(cat "$W/parameters/pt_coex_5g_override")" = Y
 test "$(cat "$W/parameters/pt_remote_multi")" = Y
 test "$(cat "$W/parameters/pt_remote_rx_window")" = 256
 test "$(cat "$W/parameters/pt_tx_ampdu")" = Y
 test "$(cat "$W/parameters/pt_rx_msdu_buf")" = Y
 test "$(cat "$W/parameters/pt_rx_ezif_marked")" = Y
 echo on > "$PCI"
 restore_service vendor.cnd "$saved_cnd"
 restore_service vendor.wifi_hal_legacy "$saved_hal"
 for i in $(seq 1 16); do
  if test -e /sys/class/net/wlan0; then break; fi
  sleep 0.5
 done
 test -e /sys/class/net/wlan0
 cmd wifi set-scan-always-available disabled >/dev/null 2>&1 || true
 cmd wifi set-wifi-enabled enabled >/dev/null 2>&1 || true
 wait_wifi
 network_ready=0
 for network_try in $(seq 1 30); do
  if ip -4 addr show dev wlan0 | grep -q 'inet ' && ip -4 route show table all dev wlan0 | grep -q '^default '; then
   network_ready=1
   break
  fi
  sleep 1
 done
 {
  echo '=== CMD_WIFI_STATUS_STANDBY ==='
  cmd wifi status 2>&1 || true
  echo '=== IW_WLAN0_LINK_STANDBY ==='
  iw dev wlan0 link 2>&1 || true
  echo '=== IP_ADDR_WLAN0_STANDBY ==='
  ip -4 addr show dev wlan0 2>&1 || true
  echo '=== IP_ROUTE_WLAN0_STANDBY ==='
  ip -4 route show table all dev wlan0 2>&1 || true
 } > "$STATE/coexist-wlan0-standby.txt"
 test "$network_ready" = 1
 grep -q 'Connected to ' "$STATE/coexist-wlan0-standby.txt"
 echo COEXIST_STANDBY_READY
 trap - EXIT
)

coexist_standby() (
 # Tear down a COEXIST_HOLD_SESSION (PT/wonder/owly live on channel 149) and
 # return to the light coexist standby state (custom qca loaded for STA, PT not
 # active, no wonder/owly). Requires a single driver reload, so Wi-Fi reconnects
 # once.
 set -e
 sync_coexist_prop
 test "$kernel_ok" = 1
 test -e "$STATE/saved.env"
 test "$(saved_field saved_coexist)" = 1
 test "$(saved_field saved_boot)" = "$(boot_id)"
 . "$STATE/saved.env"
 echo COEXIST_STANDBY_TRANSITION
 trap 'rc=$?; trap - EXIT; if test "$rc" != 0; then echo "COEXIST_STANDBY_FAILED=$rc"; restore || setstate RESTORE_FAILED; fi; exit "$rc"' EXIT
 setstate COEXIST_PREPARING
 capture_session_stats
 stop_runner
 if test -e /sys/module/wonder; then
  test -z "$(ls -A /sys/module/wonder/holders)"
  bounded rmmod wonder
 fi
 if test -e /sys/module/houji_wonder_bridge; then
  if test -e "$W/parameters/pt_activate" && grep -q 'sealed=0' "$W/parameters/pt_activate" 2>/dev/null; then
   echo COEXIST_STANDBY_CLEANUP
  else
   for release_try in $(seq 1 15); do
    bounded sh -c 'echo 1 > /sys/module/houji_wonder_bridge/parameters/pt_release' || true
    if grep -qx 'armed=0 releasing=0 released=1 result=0' /sys/module/houji_wonder_bridge/parameters/pt_release; then break; fi
    sleep 0.2
   done
   grep -qx 'armed=0 releasing=0 released=1 result=0' /sys/module/houji_wonder_bridge/parameters/pt_release
   test -e "$W/parameters/pt_activate" && grep -qE '^exclusive=[01] published=0 pinned=0 sealed=1$' "$W/parameters/pt_activate"
  fi
  if test -e "$W"; then
   echo COEXIST_TEARDOWN
   cmd wifi set-scan-always-available disabled >/dev/null 2>&1 || true
   cmd wifi set-wifi-enabled disabled >/dev/null 2>&1 || true
   for i in $(seq 1 16); do
    if cmd wifi status 2>/dev/null | grep -q 'Wifi is disabled'; then break; fi
    sleep 0.5
   done
   stop vendor.cnd
   stop vendor.wifi_hal_legacy
   for i in $(seq 1 12); do
    if test "$(getprop init.svc.vendor.cnd):$(getprop init.svc.vendor.wifi_hal_legacy)" = stopped:stopped && test "$(cat "$W/refcnt")" = 0; then break; fi
    stop vendor.wifi_hal_legacy
    sleep 1
   done
   test "$(getprop init.svc.vendor.cnd):$(getprop init.svc.vendor.wifi_hal_legacy)" = stopped:stopped
   test "$(cat "$W/refcnt")" = 0
   test -z "$(ls -A "$W/holders")"
   bounded rmmod qca_cld3_kiwi_v2
  fi
  bounded rmmod houji_wonder_bridge
 fi
 if grep -q " $AMSS " /proc/1/mountinfo; then
  check "$CANDIDATE" "$AMSS"
  umount "$AMSS"
 fi
 test ! -e /dev/wlan
 amss_ok=0
 if test -f "$RADIO/amss20.bin" && check "$CANDIDATE" "$RADIO/amss20.bin" >/dev/null 2>&1; then
  amss_ok=1
 else
  rm -f "$RADIO/amss20.bin"
  cp "$R/firmware/ezif.bin" "$RADIO/amss20.bin"
 fi
 chown system:system "$RADIO/amss20.bin"
 chmod 440 "$RADIO/amss20.bin"
 chcon u:object_r:firmware_file:s0 "$RADIO/amss20.bin"
 if test "$amss_ok" != 1; then
  check "$CANDIDATE" "$RADIO/amss20.bin"
 fi
 mount --bind "$RADIO/amss20.bin" "$AMSS"
 "$BB" mount -i -o remount,bind,ro,nosuid,relatime "$RADIO/amss20.bin" "$AMSS"
 insmod "$RADIO/houji_wonder_bridge.ko"
 echo on > "$PCI"
 bounded insmod "$R/qca_cld3_kiwi_v2.ko" \
  country_code="${saved_country:-$country}" \
  pt_exclusive=0 \
  pt_sta_coexist=1 \
  pt_zero_serial=1 \
  pt_rx_metadata=1 \
  pt_vht80=1 \
  pt_vht80_2ss=1 \
  pt_rx_capacity_4224=1 \
  pt_rate_observe="${OWLY_RATE_OBSERVE:-0}" \
  pt_tx_observe="${OWLY_TX_OBS:-0}" \
  pt_single_ring="${OWLY_SINGLE_RING:-0}" \
  pt_rx_phy_peer=02:00:00:00:00:01 \
  pt_remote_multi=1 \
  pt_remote_assoc=0 \
  pt_remote_ast_override=1 \
  pt_remote_hash_override=1 \
  pt_remote_reo=2 \
  pt_remote_rx_window=256 \
  pt_tx_ampdu=1 \
  pt_dynamic_rate="${OWLY_DYNAMIC_RATE:-1}" \
  pt_tx_backpressure="${OWLY_TX_BACKPRESSURE:-1}" \
  pt_fw_addba=0 \
  pt_rx_msdu_buf=1 \
  pt_rx_ezif_marked=1 \
  pt_coex_5g_override=1
 test "$(cat "$W/parameters/pt_vht80")" = Y
 test "$(cat "$W/parameters/pt_vht80_2ss")" = Y
 test "$(cat "$W/parameters/pt_rx_capacity_4224")" = Y
 test "$(cat "$W/parameters/pt_sta_coexist")" = Y
 test "$(cat "$W/parameters/pt_coex_5g_override")" = Y
 test "$(cat "$W/parameters/pt_remote_multi")" = Y
 test "$(cat "$W/parameters/pt_remote_rx_window")" = 256
 test "$(cat "$W/parameters/pt_tx_ampdu")" = Y
 test "$(cat "$W/parameters/pt_rx_msdu_buf")" = Y
 test "$(cat "$W/parameters/pt_rx_ezif_marked")" = Y
 echo on > "$PCI"
 restore_service vendor.cnd "$saved_cnd"
 restore_service vendor.wifi_hal_legacy "$saved_hal"
 for i in $(seq 1 16); do
  if test -e /sys/class/net/wlan0; then break; fi
  sleep 0.5
 done
 test -e /sys/class/net/wlan0
 cmd wifi set-scan-always-available disabled >/dev/null 2>&1 || true
 cmd wifi set-wifi-enabled enabled >/dev/null 2>&1 || true
 wait_wifi
 network_ready=0
 for network_try in $(seq 1 30); do
  if ip -4 addr show dev wlan0 | grep -q 'inet ' && ip -4 route show table all dev wlan0 | grep -q '^default '; then
   network_ready=1
   break
  fi
  sleep 1
 done
 {
  echo '=== CMD_WIFI_STATUS_STANDBY ==='
  cmd wifi status 2>&1 || true
  echo '=== IW_WLAN0_LINK_STANDBY ==='
  iw dev wlan0 link 2>&1 || true
  echo '=== IP_ADDR_WLAN0_STANDBY ==='
  ip -4 addr show dev wlan0 2>&1 || true
  echo '=== IP_ROUTE_WLAN0_STANDBY ==='
  ip -4 route show table all dev wlan0 2>&1 || true
 } > "$STATE/coexist-wlan0-standby.txt"
 test "$network_ready" = 1
 grep -q 'Connected to ' "$STATE/coexist-wlan0-standby.txt"
 boot_id > "$STATE/idle.boot"
 echo COEXIST_STANDBY_READY
 trap - EXIT
 setstate IDLE_READY
)

restore() {
 sync_coexist_prop
 if test ! -e "$STATE/saved.env"; then
  if test "$kernel_ok" != 1; then
   setstate STOCK_RESTORED
   return 0
  fi
  unload_idle
  stock_files
  setstate STOCK_RESTORED
  return 0
 fi
 . "$STATE/saved.env"
 setstate RESTORING
 if test "${saved_boot:-}" != "$(cat /proc/sys/kernel/random/boot_id)"; then
  # Fresh boot: vendor init already loaded stock WLAN/firmware and Wi-Fi services
  # are still coming up. Never call cmd wifi here (it may fail mid-boot and abort
  # bootstrap under set -e); just clear stale session state and let Android connect.
  stock_clean
  if ! firmware_check; then
   echo "WARN: unrecognized stock amss20.bin; restoring without firmware hash gate" >&2
  fi
  if test ! -e "$W"; then bounded insmod "$STOCK"; fi
  stock_files
  clean_routes
  test -z "${saved_pci:-}" || echo "$saved_pci" > "$PCI" 2>/dev/null || true
  setprop sys.xos.exclusive 0
  mv "$STATE/saved.env" "$STATE/previous-boot.env"
  setstate STOCK_RESTORED
  return 0
 fi
 capture_session_stats
 stop_runner
 if test -e /sys/module/wonder; then
  test -z "$(ls -A /sys/module/wonder/holders)"
  bounded rmmod wonder
 fi
 if test -e /sys/module/houji_wonder_bridge; then
  if test -e "$W/parameters/pt_activate" && grep -q 'sealed=0' "$W/parameters/pt_activate" 2>/dev/null; then
   echo COEXIST_STANDBY_CLEANUP
  else
   for release_try in $(seq 1 15); do
    bounded sh -c 'echo 1 > /sys/module/houji_wonder_bridge/parameters/pt_release' || true
    if grep -qx 'armed=0 releasing=0 released=1 result=0' /sys/module/houji_wonder_bridge/parameters/pt_release; then break; fi
    sleep 0.2
   done
   grep -qx 'armed=0 releasing=0 released=1 result=0' /sys/module/houji_wonder_bridge/parameters/pt_release
   test -e "$W/parameters/pt_activate" && grep -qE '^exclusive=[01] published=0 pinned=0 sealed=1$' "$W/parameters/pt_activate"
  fi
  if test -e "$W"; then
   if test "${saved_coexist:-0}" = 1; then
    echo COEXIST_TEARDOWN
    cmd wifi set-scan-always-available disabled >/dev/null 2>&1 || true
    cmd wifi set-wifi-enabled disabled >/dev/null 2>&1 || true
    for i in $(seq 1 16); do
     if cmd wifi status 2>/dev/null | grep -q 'Wifi is disabled'; then break; fi
     sleep 0.5
    done
    stop vendor.cnd
    stop vendor.wifi_hal_legacy
    for i in $(seq 1 12); do
     if test "$(getprop init.svc.vendor.cnd):$(getprop init.svc.vendor.wifi_hal_legacy)" = stopped:stopped && test "$(cat "$W/refcnt")" = 0; then break; fi
     stop vendor.wifi_hal_legacy
     sleep 1
    done
    test "$(getprop init.svc.vendor.cnd):$(getprop init.svc.vendor.wifi_hal_legacy)" = stopped:stopped
   fi
   test "$(cat "$W/refcnt")" = 0
   test -z "$(ls -A "$W/holders")"
   bounded rmmod qca_cld3_kiwi_v2
  fi
  bounded rmmod houji_wonder_bridge
 fi
 if grep -q " $AMSS " /proc/1/mountinfo; then
  check "$CANDIDATE" "$AMSS"
  umount "$AMSS"
 fi
 if ! firmware_check; then
  echo "WARN: unrecognized stock amss20.bin; skipping firmware hash gate during restore" >&2
 fi
 if test ! -e "$W"; then bounded insmod "$STOCK"; fi
 stock_files
 restore_stock_settings
 mv "$STATE/saved.env" "$STATE/last-restored.env"
 setstate STOCK_RESTORED
}

start_xos() {
 rm -f "$STATE/runner.log"
 (
  for fd in 3 4 5 6 7 8 9; do eval "exec $fd>&-" 2>/dev/null || true; done
  exec "$BB" setsid env \
   HOUJI_OWLY_OUTGOING_VHT=2 \
   HOUJI_OWLY_ACCEPT_ADDBA=2 \
   HOUJI_OWLY_TX_ADDBA=2 \
   HOUJI_OWLY_RX_GAPS="${HOUJI_OWLY_RX_GAPS:-0}" \
   OWLY_COALESCE_US=1000 \
   "$R/owly-xosd" "$IFACE" amsdu ack </dev/null >"$STATE/runner.log" 2>&1
 ) &
 echo $! > "$STATE/runner.pid"
 ready=0
 for i in $(seq 1 300); do
  if grep -q "^OWLY_READY iface=$IFACE " "$STATE/runner.log" 2>/dev/null && \
     ip -6 -o addr show dev "$IFACE" scope link 2>/dev/null | grep -vE 'tentative|dadfailed' | grep -q 'fe80:'; then
   ready=1
   break
  fi
  runner_alive
  sleep 0.05
 done
 test "$ready" = 1
 routes
 setstate XOS_READY
}

enter() {
 sync_coexist_prop
 if test "$kernel_ok" != 1; then
  if test "$safe_boot" = 1; then
   echo "SAFE_BOOT_ACTIVE: previous boot did not stabilize; reboot to retry" >&2
  else
   echo "KERNEL_SET_UNSUPPORTED: kernel=$(uname -r) set=${kernel_id:-none}" >&2
  fi
  setstate UNSUPPORTED_KERNEL
  return 3
 fi
 if test -e "$STATE/saved.env"; then
  if coexist_enabled && coexist_stack_loaded; then
   if coexist_pt_live; then
    if runner_alive && \
       ip link show dev "$IFACE" 2>/dev/null | grep -q 'UP' && \
       ip -6 -o addr show dev "$IFACE" scope link 2>/dev/null | grep -vE 'tentative|dadfailed' | grep -q 'fe80:'; then
     routes
     setstate XOS_READY
     return 0
    fi
    start_xos
    return 0
   fi
   . "$STATE/saved.env"
   country=${saved_country:-}
   trap 'rc=$?; trap - EXIT; if test "$rc" != 0; then echo "ENTER_FAILED=$rc"; restore || setstate RESTORE_FAILED; fi; exit "$rc"' EXIT
   setstate ENTERING
   start_coexist_session
   trap - EXIT
   return 0
  fi
  if test "$(saved_field saved_coexist)" != 1 && \
     test -e "$W/parameters/pt_exclusive" && \
     { grep -qx Y "$W/parameters/pt_exclusive" || grep -qx Y "$W/parameters/pt_sta_coexist"; } && \
     grep -q 'phase=3 error=0 closing=0' "$W/parameters/pt_activate" 2>/dev/null; then
   if runner_alive && \
      ip link show dev "$IFACE" 2>/dev/null | grep -q 'UP' && \
      ip -6 -o addr show dev "$IFACE" scope link 2>/dev/null | grep -vE 'tentative|dadfailed' | grep -q 'fe80:'; then
    routes
    setstate XOS_READY
    return 0
   fi
   stop_runner
   start_xos
   return 0
  fi
  echo "Unhealthy existing xos/owly session; restoring first" >&2
  restore
 fi
 # Only a new session needs the stock image; a resumed one has EZIF mounted.
 if ! firmware_check; then
  echo "FIRMWARE_UNSUPPORTED: stock amss20.bin is not in firmware.conf" >&2
  setstate UNSUPPORTED_FIRMWARE
  return 4
 fi
 if test ! -f "$R/firmware/ezif.bin"; then
  echo "FIRMWARE_MISSING: S24 Ultra EZIF firmware not fetched yet; run fetch-firmware.sh" >&2
  return 4
 fi

 cd "$R"
 sha256sum -c installation.sha256
 grep -qx "$CANDIDATE  firmware/ezif.bin" installation.sha256
 for artifact in qca_cld3_kiwi_v2.ko radio/houji_wonder_bridge.ko radio/wonder.ko owly-xosd wonder-init; do
  awk -v path="$artifact" '$2 == path && length($1) == 64 { found=1 } END { exit !found }' installation.sha256
 done

 unload_idle
 snapshot
 . "$STATE/saved.env"
 trap 'rc=$?; trap - EXIT; if test "$rc" != 0; then echo "ENTER_FAILED=$rc"; restore || setstate RESTORE_FAILED; fi; exit "$rc"' EXIT
 setstate ENTERING
 amss_ok=0
 if test -f "$RADIO/amss20.bin" && check "$CANDIDATE" "$RADIO/amss20.bin" >/dev/null 2>&1; then
  amss_ok=1
 else
  rm -f "$RADIO/amss20.bin"
  cp "$R/firmware/ezif.bin" "$RADIO/amss20.bin"
 fi
 chown system:system "$RADIO/amss20.bin"
 chmod 440 "$RADIO/amss20.bin"
 chcon u:object_r:firmware_file:s0 "$RADIO/amss20.bin"
 if test "$amss_ok" != 1; then
  check "$CANDIDATE" "$RADIO/amss20.bin"
 fi

 cmd wifi set-scan-always-available disabled >/dev/null 2>&1 || true
 cmd wifi set-wifi-enabled disabled >/dev/null 2>&1 || true
 for i in $(seq 1 80); do
  if cmd wifi status 2>/dev/null | grep -q 'Wifi is disabled'; then break; fi
  sleep 0.1
 done
 stop vendor.cnd
 stop vendor.wifi_hal_legacy
 for i in $(seq 1 240); do
  if test "$(getprop init.svc.vendor.cnd):$(getprop init.svc.vendor.wifi_hal_legacy)" = stopped:stopped && test "$(cat "$W/refcnt")" = 0; then break; fi
  if test $((i % 20)) = 0; then stop vendor.wifi_hal_legacy; fi
  sleep 0.05
 done
 test "$(getprop init.svc.vendor.cnd):$(getprop init.svc.vendor.wifi_hal_legacy)" = stopped:stopped
 test "$(cat "$W/refcnt")" = 0
 test -z "$(ls -A "$W/holders")"
 bounded rmmod qca_cld3_kiwi_v2
 test ! -e /dev/wlan

 mount --bind "$RADIO/amss20.bin" "$AMSS"
 "$BB" mount -i -o remount,bind,ro,nosuid,relatime "$RADIO/amss20.bin" "$AMSS"
 insmod "$RADIO/houji_wonder_bridge.ko"
 echo on > "$PCI"
 if test "$saved_coexist" = 1; then
  pt_exclusive_param=0
  pt_sta_coexist_param=1
 else
  pt_exclusive_param=1
  pt_sta_coexist_param=0
 fi
 bounded insmod "$R/qca_cld3_kiwi_v2.ko" \
  country_code="$country" \
  pt_exclusive="$pt_exclusive_param" \
  pt_sta_coexist="$pt_sta_coexist_param" \
  pt_zero_serial=1 \
  pt_rx_metadata=1 \
  pt_vht80=1 \
  pt_vht80_2ss=1 \
  pt_rx_capacity_4224=1 \
  pt_rate_observe="${OWLY_RATE_OBSERVE:-0}" \
  pt_tx_observe="${OWLY_TX_OBS:-0}" \
  pt_single_ring="${OWLY_SINGLE_RING:-0}" \
  pt_rx_phy_peer=02:00:00:00:00:01 \
  pt_remote_multi=1 \
  pt_remote_assoc=0 \
  pt_remote_ast_override=1 \
  pt_remote_hash_override=1 \
  pt_remote_reo=2 \
  pt_remote_rx_window=256 \
  pt_tx_ampdu=1 \
  pt_dynamic_rate="${OWLY_DYNAMIC_RATE:-1}" \
  pt_tx_backpressure="${OWLY_TX_BACKPRESSURE:-1}" \
  pt_fw_addba=0 \
  pt_rx_msdu_buf=1 \
  pt_rx_ezif_marked=1 \
  pt_coex_5g_override="$saved_coex_5g"
 test "$(cat "$W/parameters/pt_vht80")" = Y
 test "$(cat "$W/parameters/pt_vht80_2ss")" = Y
 test "$(cat "$W/parameters/pt_rx_capacity_4224")" = Y
 if test "$saved_coexist" = 1; then
  test "$(cat "$W/parameters/pt_sta_coexist")" = Y
 else
  test "$(cat "$W/parameters/pt_sta_coexist")" = N
 fi
 if test "$saved_coex_5g" = 1; then expected_5g=Y; else expected_5g=N; fi
 test "$(cat "$W/parameters/pt_coex_5g_override")" = "$expected_5g"
 test "$(cat "$W/parameters/pt_remote_multi")" = Y
 test "$(cat "$W/parameters/pt_remote_rx_window")" = 256
 test "$(cat "$W/parameters/pt_tx_ampdu")" = Y
 test "$(cat "$W/parameters/pt_rx_msdu_buf")" = Y
 test "$(cat "$W/parameters/pt_rx_ezif_marked")" = Y
 echo on > "$PCI"
 if test "$saved_coexist" = 1; then
  restore_service vendor.cnd "$saved_cnd"
  restore_service vendor.wifi_hal_legacy "$saved_hal"
  for i in $(seq 1 16); do
   if test -e /sys/class/net/wlan0; then break; fi
   sleep 0.5
  done
  test -e /sys/class/net/wlan0
  cmd wifi set-scan-always-available disabled >/dev/null 2>&1 || true
  cmd wifi set-wifi-enabled enabled >/dev/null 2>&1 || true
  wait_wifi
  network_ready=0
  for network_try in $(seq 1 30); do
   if ip -4 addr show dev wlan0 | grep -q 'inet ' && ip -4 route show table all dev wlan0 | grep -q '^default '; then
    network_ready=1
    break
   fi
   sleep 1
  done
  {
   echo '=== CMD_WIFI_STATUS_BEFORE_PT ==='
   cmd wifi status 2>&1 || true
   echo '=== IW_WLAN0_LINK_BEFORE_PT ==='
   iw dev wlan0 link 2>&1 || true
   echo '=== IP_ADDR_WLAN0_BEFORE_PT ==='
   ip -4 addr show dev wlan0 2>&1 || true
   echo '=== IP_ROUTE_WLAN0_BEFORE_PT ==='
   ip -4 route show dev wlan0 2>&1 || true
  } > "$STATE/coexist-wlan0-before.txt"
  test "$network_ready" = 1
  grep -q 'Connected to ' "$STATE/coexist-wlan0-before.txt"
  echo COEXIST_WLAN0_CONNECTED=1
  pt_ok=0
  for i in $(seq 1 10); do
   if bounded sh -c 'echo 1 > /sys/module/qca_cld3_kiwi_v2/parameters/pt_activate' 2>/dev/null; then
    pt_ok=1
    break
   fi
   sleep 1
  done
  test "$pt_ok" = 1
 else
  activated=0
  for i in $(seq 1 100); do
   if grep -q '^ready=1 ' "$W/parameters/pt_fw_caps" 2>/dev/null && \
      sh -c 'echo 1 > /sys/module/qca_cld3_kiwi_v2/parameters/pt_activate' 2>/dev/null && \
      grep -q 'published=1' "$W/parameters/pt_activate" 2>/dev/null; then
    activated=1
    break
   fi
   sleep 0.05
  done
  if test "$activated" != 1; then
   echo on > "$PCI"
   bounded sh -c 'echo 1 > /sys/module/qca_cld3_kiwi_v2/parameters/pt_activate'
  fi
 fi
 cat "$W/parameters/pt_fw_caps" > "$STATE/fw-caps.txt"
 insmod "$RADIO/wonder.ko" synthetic_provider=1
 phy=$(iw phy | awk '$0 == "Wiphy wonder" { found=1; next } found && $1 == "wiphy" && $2 == "index:" { print $3; exit }')
 case "$phy" in ''|*[!0-9]*) return 1 ;; esac
 bounded "$R/wonder-init" create "$phy"
 bounded "$R/wonder-init" cache "$phy" "$(cat /sys/class/net/wonder0/ifindex)" vht80-2ss-mcs9-sgi "$country" 149
 ip link set dev wonder0 mtu 8192
 bounded ip link set dev wonder0 up
 if ! iw dev wonder0 info | grep -q 'channel 149 (5745 MHz)'; then
  bounded iw dev wonder0 set channel 149 HT20
 fi
 iw dev wonder0 info | grep -q 'channel 149 (5745 MHz)'
 grep -q 'phase=3 error=0 closing=0 handle=1 freq=5745 ' "$W/parameters/pt_activate"
 grep -q 'wire_506_passthru_ampdu=1' "$W/parameters/pt_fw_caps"
 if test "$saved_coexist" = 1; then
  {
   echo '=== CMD_WIFI_STATUS_DURING_WONDER ==='
   cmd wifi status 2>&1 || true
   echo '=== IW_WLAN0_LINK_DURING_WONDER ==='
   iw dev wlan0 link 2>&1 || true
   echo '=== IW_WONDER0_INFO ==='
   iw dev wonder0 info 2>&1 || true
  } > "$STATE/coexist-wlan0-during.txt"
  grep -q 'Connected to ' "$STATE/coexist-wlan0-during.txt"
  echo COEXIST_WLAN0_CONNECTED_DURING_WONDER=1
 fi
 start_xos
 trap - EXIT
}

leave_session() {
 if coexist_enabled && coexist_stack_loaded && coexist_pt_live; then
  echo COEXIST_HOLD_SESSION
  setstate IDLE_READY
  return 0
 fi
 restore && load_idle
}

reconcile() {
 sync_coexist_prop
 state=$(cat "$STATE/status" 2>/dev/null || echo UNKNOWN)
 case "$state" in
  XOS_READY|ENTERING)
   echo RECONCILE_SESSION_ACTIVE
   return 0
   ;;
 esac
 if coexist_enabled; then
  load_idle
  return $?
 fi
 if test -e "$STATE/saved.env"; then
  restore || return 1
 fi
 load_idle
}

case "${1:-status}" in
 enter) enter ;;
 idle) load_idle ;;
 restore) restore ;;
 standby) coexist_standby ;;
 leave) leave_session ;;
 reconcile) reconcile ;;
 status)
  cat "$STATE/status" 2>/dev/null || echo UNKNOWN
  cmd wifi status 2>/dev/null || true ;;
 *) exit 2 ;;
esac
