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
 on|off)
  umask 077
  mkdir -p "$R"
  printf '%s\n' "$1" > "$mode_file.tmp"
  mv "$mode_file.tmp" "$mode_file"
  if test "$1" = on; then setprop sys.xos.coexist 1; else setprop sys.xos.coexist 0; fi
  echo "COEXIST_MODE=$1"
  if test -e "$R/state/saved.env"; then
   echo "NOTE_SESSION_ACTIVE=1"
  else
   echo "NOTE_SESSION_ACTIVE=0"
  fi
  ;;
 status) status ;;
 *) echo "usage: $0 on|off|status" >&2; exit 2 ;;
esac
