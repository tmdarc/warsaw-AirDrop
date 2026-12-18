#!/system/bin/sh
set -eu
moddir=${0%/*}
R=/data/adb/warsaw-xos
mode_file=$R/coexist.mode

current_mode() {
 case "$(tr -d '\r\n ' < "$mode_file" 2>/dev/null || true)" in
  on|1|true|yes) echo on ;;
  *) echo off ;;
 esac
}

status() {
 echo "MODULE_VERSION=$(sed -n 's/^version=//p' "$moddir/module.prop" 2>/dev/null | head -n 1)"
 echo "COEXIST_MODE=$(current_mode)"
 echo "RADIO_STATE=$(cat "$R/state/status" 2>/dev/null || echo UNKNOWN)"
 hook_state=missing
 if pm path org.annibale.xoscoexist >/dev/null 2>&1; then
  hook_state=installed
  if test -x /data/adb/lspd/cli && /data/adb/lspd/cli modules ls 2>/dev/null | grep -qE '^org\.annibale\.xoscoexist[[:space:]]+[0-9]+[[:space:]]+enabled'; then
   hook_state=enabled
  fi
 fi
 echo "HOOK_STATUS=$hook_state"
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
  mkdir -p "$R"
  printf '%s\n' on > "$mode_file.tmp"
  mv "$mode_file.tmp" "$mode_file"
  setprop sys.xos.coexist 1
  echo "COEXIST_MODE=on"
  if test -e "$R/state/saved.env"; then
   echo "NOTE_SESSION_ACTIVE=1"
  else
   echo "NOTE_SESSION_ACTIVE=0"
   if test -x "$R/radio.sh"; then
    if sh "$R/radio.sh" idle >/dev/null 2>&1; then
     if grep -q '^saved_coexist=1$' "$R/state/saved.env" 2>/dev/null &&
        test -e /sys/module/qca_cld3_kiwi_v2/parameters/pt_sta_coexist &&
        grep -qx Y /sys/module/qca_cld3_kiwi_v2/parameters/pt_sta_coexist; then
      echo "NOTE_PREPARED=1"
     else
      echo "NOTE_PREPARED=0"
     fi
    else
     echo "NOTE_PREPARED=0"
    fi
   else
    echo "NOTE_PREPARED=0"
   fi
  fi
  ;;
 off)
  umask 077
  mkdir -p "$R"
  printf '%s\n' off > "$mode_file.tmp"
  mv "$mode_file.tmp" "$mode_file"
  echo "COEXIST_MODE=off"
  state=$(cat "$R/state/status" 2>/dev/null || echo UNKNOWN)
  case "$state" in
   XOS_READY|ENTERING|RESTORING)
    echo "NOTE_SESSION_ACTIVE=1"
    ;;
   *)
    setprop sys.xos.coexist 0
    if test -e "$R/state/saved.env" && test -x "$R/radio.sh"; then
     sh "$R/radio.sh" restore >/dev/null 2>&1 || true
     sh "$R/radio.sh" idle >/dev/null 2>&1 || true
    fi
    echo "NOTE_SESSION_ACTIVE=0"
    echo "NOTE_STOCK_RESTORED=1"
    ;;
  esac
  ;;
 status) status ;;
 *) echo "usage: $0 on|off|status" >&2; exit 2 ;;
esac
