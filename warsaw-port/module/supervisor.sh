#!/system/bin/sh
set -eu
moddir=${0%/*}
root=/data/adb/warsaw-xos
state=$root/state
radio=$root/radio.sh
ksud=/data/adb/ksu/bin/ksud
rule='platform_app_36 default_android_service service_manager { find }'
trampoline=com.miui.mishare.connectivity/com.xiaomi.sharop.AirDropShareTrampolineActivity
bridge=
applied=0
stage=initializing
cleanup() {
 exit_rc=$?
 trap - EXIT TERM INT HUP
 set +e
 echo "SUPERVISOR_EXIT stage=$stage rc=$exit_rc"
 if test -n "$bridge"; then kill "$bridge" 2>/dev/null; wait "$bridge" 2>/dev/null; fi
 policy_rc=0
 if test "$applied" = 1; then
  "$ksud" sepolicy patch "deny $rule"
  policy_rc=$?
  echo "POLICY_REVERT rc=$policy_rc"
 fi
 restore_rc=1
 for i in $(seq 1 30); do
  sh "$radio" restore
  restore_rc=$?
  if test "$restore_rc" = 0; then break; fi
  echo "RESTORE_RETRY attempt=$i rc=$restore_rc"
  sleep 1
 done
 if test "$restore_rc" != 0; then echo RESTORE_FAILED >&2; fi
 if test "$exit_rc" = 0 && { test "$restore_rc" != 0 || test "$policy_rc" != 0; }; then exit_rc=1; fi
 printf 'stage=%s rc=%s restore_rc=%s policy_rc=%s\n' "$stage" "$exit_rc" "$restore_rc" "$policy_rc" > "$state/supervisor.result"
 echo "$exit_rc" > "$state/supervisor.exit"
 rm -f "$state/supervisor.pid"
 echo "SUPERVISOR_DONE rc=$exit_rc restore_rc=$restore_rc policy_rc=$policy_rc"
 exit "$exit_rc"
}
trap cleanup EXIT
trap 'stage=signal; exit 0' TERM INT HUP
step() { stage=$1; shift; echo "STEP_BEGIN $stage"; "$@"; echo "STEP_OK $stage"; }
trampoline_enabled() {
 _tr_out=$(pm query-activities --components -a android.intent.action.SEND -t '*/*' -n "$trampoline" 2>&1) || return 0
 case "$_tr_out" in
  *AirDropShareTrampolineActivity*) return 0 ;;
  *'No activities found'*) return 1 ;;
  *) return 0 ;;
 esac
}
# Re-enabling the trampoline broadcasts PACKAGE_CHANGED, which makes AMS kill
# the foreground MiShare task. Never touch it while a session or AirDrop page
# is active. Coexist standby keeps saved.env (PT session held), so guard on the
# live radio state and foreground task rather than on saved.env.
enable_trampoline() {
 test "$(getprop sys.boot_completed 2>/dev/null || true)" = 1 || return 0
 _tr_status=$(cat "$state/status" 2>/dev/null || true)
 case "$_tr_status" in ENTERING|XOS_READY|RESTORING|COEXIST_PREPARING) return 0 ;; esac
 if trampoline_enabled; then return 0; fi
 _tr_top=$(dumpsys activity activities 2>/dev/null | grep -m1 'topResumedActivity' || true)
 case "$_tr_top" in *com.miui.mishare.connectivity*) return 0 ;; esac
 if pm enable --user 0 "$trampoline" >/dev/null 2>&1; then
  echo "TRAMPOLINE_REENABLED status=$_tr_status"
 fi
}
coexist_mode_on() {
 case "$(tr -d '\r\n ' 2>/dev/null < "$root/coexist.mode" || true)" in
  on|1|true|yes) return 0 ;;
 esac
 return 1
}
coexist_saved() { grep -q '^saved_coexist=1$' "$state/saved.env" 2>/dev/null; }
wifi_connected() { iw dev wlan0 link 2>/dev/null | grep -q 'Connected to '; }
wifi_user_enabled() { test "$(settings get global wifi_on 2>/dev/null || true)" = 1; }
coexist_lost_ticks=0
coexist_up_ticks=0
coexist_hold_ticks=0
coexist_hold_timeout=30
coexist_pt_published() {
 grep -q 'published=1' /sys/module/qca_cld3_kiwi_v2/parameters/pt_activate 2>/dev/null
}
coexist_restore_stock() {
 if ! wifi_user_enabled; then
  # User turned Wi-Fi off while in coexist hold: keep it off after restore.
  sed 's/^saved_wifi=.*/saved_wifi=0/' "$state/saved.env" > "$state/saved.env.tmp" &&
   chmod 600 "$state/saved.env.tmp" && mv "$state/saved.env.tmp" "$state/saved.env"
 fi
 sh "$radio" restore 6>&- || echo COEXIST_STA_LOST_RESTORE_FAILED
}
# The custom qca driver + EZIF firmware in coexist standby does not provide a
# usable SoftAP. When the hotspot is (being) enabled, fall back to the stock
# driver and keep coexist disarmed until the hotspot is gone and Wi-Fi is back.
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
# In coexist hold/standby the PASSTHRU vdev occupies 5GHz channel 149. Once the
# STA link drops, the driver policy can no longer build a valid PCL and 5GHz
# scans fail with START_FAILED (only 2.4GHz results), so the phone cannot find
# or reconnect to 5GHz Wi-Fi. Fall back to the stock driver when Wi-Fi is on
# but unassociated, then re-arm coexist once the STA link is back. A hold
# session left idle for coexist_hold_timeout seconds is torn down to the light
# standby state (PT/wonder/owly released, custom qca kept for STA) to save
# power; it re-activates PT on the next AirDrop open without dropping Wi-Fi.
maintain_coexist() {
 if ! coexist_mode_on; then coexist_lost_ticks=0; coexist_up_ticks=0; coexist_hold_ticks=0; return 0; fi
 _mc_status=$(cat "$state/status" 2>/dev/null || true)
 case "$_mc_status" in IDLE_READY|STOCK_RESTORED) ;; *) coexist_lost_ticks=0; coexist_up_ticks=0; coexist_hold_ticks=0; return 0 ;; esac
 if hotspot_active; then
  coexist_up_ticks=0; coexist_hold_ticks=0
  if coexist_saved; then
   coexist_lost_ticks=0
   echo "COEXIST_HOTSPOT_DETECTED status=$_mc_status restore_stock"
   coexist_restore_stock
  fi
  return 0
 fi
 if coexist_saved; then
  coexist_up_ticks=0
  if coexist_pt_published; then
   if wifi_connected; then
    coexist_lost_ticks=0
    coexist_hold_ticks=$((coexist_hold_ticks + 1))
    if test "$coexist_hold_ticks" -ge "$coexist_hold_timeout"; then
     coexist_hold_ticks=0
     echo "COEXIST_HOLD_TIMEOUT transition_to_standby"
     sh "$radio" standby 6>&- || echo COEXIST_STANDBY_FAILED
    fi
    return 0
   fi
   coexist_hold_ticks=0
   coexist_lost_ticks=$((coexist_lost_ticks + 1))
   if test "$coexist_lost_ticks" -ge 3; then
    coexist_lost_ticks=0
    echo "COEXIST_HOLD_STA_LOST status=$_mc_status restore_stock"
    coexist_restore_stock
   fi
   return 0
  fi
  coexist_hold_ticks=0
  if wifi_connected; then coexist_lost_ticks=0; return 0; fi
  coexist_lost_ticks=$((coexist_lost_ticks + 1))
  if test "$coexist_lost_ticks" -ge 3; then
   coexist_lost_ticks=0
   # Also covers Wi-Fi being switched off by enabling the hotspot or by the
   # user: restore the stock driver instead of keeping the custom one loaded.
   echo "COEXIST_STA_LOST status=$_mc_status restore_stock_for_scan_or_hotspot"
   coexist_restore_stock
  fi
  return 0
 fi
 coexist_hold_ticks=0
 if wifi_connected; then
  coexist_up_ticks=$((coexist_up_ticks + 1))
  if test "$coexist_up_ticks" -ge 5; then
   coexist_up_ticks=0
   echo "COEXIST_REARM status=$_mc_status"
   sh "$radio" idle 6>&- || echo COEXIST_REARM_FAILED
  fi
 else
  coexist_up_ticks=0
 fi
}
echo $$ > "$state/supervisor.pid"
stage=uid_lookup
echo "STEP_BEGIN $stage"
packages=$(cmd package list packages -U com.miui.mishare.connectivity)
uid=$(printf '%s\n' "$packages" | awk '$1 == "package:com.miui.mishare.connectivity" && $2 ~ /^uid:[0-9]+$/ { sub(/^uid:/, "", $2); print $2 }')
case "$uid" in ''|*[!0-9]*) echo "UID_LOOKUP_FAILED output=$packages" >&2; exit 1 ;; esac
echo "STEP_OK uid_lookup uid=$uid"
step compatibility_apk pm path org.annibale.xoscompat
# K90U (OS4.0.x) disables the share trampoline after some sessions; keep it enabled.
enable_trampoline
stage=selinux_enforcing
test "$(getenforce)" = Enforcing
echo "STEP_OK $stage"
step sepolicy_check_allow "$ksud" sepolicy check "allow $rule"
step sepolicy_check_deny "$ksud" sepolicy check "deny $rule"
if sh "$radio" kernel; then
 rm -f "$state/compat-mode"
 step radio_idle sh "$radio" idle
else
 echo "STEP_SKIP radio_idle reason=kernel_unsupported"
 echo "kernel_unsupported" > "$state/compat-mode"
 mkdir -p "$root/native"
 echo UNSUPPORTED_KERNEL > "$state/status"
 echo UNSUPPORTED_KERNEL > "$root/native/status"
fi
stage=bridge_registration
echo "STEP_BEGIN $stage"
CLASSPATH="$root/xos-bridge.zip" XOS_RADIO_SCRIPT="$moddir/bridge-radio.sh" XOS_IDLE_GRACE_SEC=5 app_process /system/bin XosBridge "$uid" &
bridge=$!
for i in $(seq 1 20); do
 if service check com.domestic.xoscomm.IDomesticXOsComm/default | grep -q ': found$'; then break; fi
 kill -0 "$bridge"
 sleep 0.2
done
service check com.domestic.xoscomm.IDomesticXOsComm/default | grep -q ': found$'
echo "STEP_OK $stage pid=$bridge"
applied=1
step sepolicy_apply "$ksud" sepolicy patch "allow $rule"
stage=running
echo SUPERVISOR_READY
while test ! -e "$state/stop-supervisor" && test ! -e "$moddir/disable" && test ! -e "$moddir/remove"; do
 if ! kill -0 "$bridge" 2>/dev/null; then stage=bridge_exited; exit 1; fi
 enable_trampoline
 maintain_coexist
 sleep 1
done
stage=stop_requested
