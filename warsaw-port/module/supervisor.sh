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
# Re-enabling the trampoline broadcasts PACKAGE_CHANGED, which makes AMS kill
# the foreground MiShare task. Never touch it while a session or AirDrop page
# is active.
enable_trampoline() {
 test ! -e "$state/saved.env" || return 0
 _tr_status=$(cat "$state/status" 2>/dev/null || true)
 case "$_tr_status" in ENTERING|XOS_READY|RESTORING) return 0 ;; esac
 _tr_top=$(dumpsys activity activities 2>/dev/null | grep -m1 'topResumedActivity' || true)
 case "$_tr_top" in *com.miui.mishare.connectivity*) return 0 ;; esac
 pm enable --user 0 "$trampoline" >/dev/null 2>&1 || true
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
tick=0
while test ! -e "$state/stop-supervisor" && test ! -e "$moddir/disable" && test ! -e "$moddir/remove"; do
 if ! kill -0 "$bridge" 2>/dev/null; then stage=bridge_exited; exit 1; fi
 tick=$((tick + 1))
 if test $((tick % 30)) = 0; then
  enable_trampoline
 fi
 sleep 1
done
stage=stop_requested
