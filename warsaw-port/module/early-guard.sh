#!/system/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Earliest possible gate (post-fs-data). Only the device identity is hard:
# an unsupported kernel is reported and leaves the backend inactive instead of
# disabling the whole module.
early_guard() {
 dir=${moddir:-${0%/*}}
 test -f "$dir/compat/device.conf" || { echo EARLY_BOOT_REJECTED_PROFILE; return 1; }
 . "$dir/compat/device.conf"
 check_prop() {
  key=$1
  expected=$2
  actual=$(getprop "$key")
  test "$actual" = "$expected" || { echo "EARLY_BOOT_REJECTED: $key expected=$expected actual=$actual"; return 1; }
 }
 check_prop ro.product.device "${device:-warsaw}" || return 1
 check_prop ro.product.model "${model:-M332BF}" || return 1
 check_prop ro.soc.model "${soc_model:-SM8750}" || return 1
 check_prop ro.board.platform "${platform:-sun}" || return 1
 sdk=$(getprop ro.build.version.sdk)
 test "$sdk" -ge "${sdk_min:-37}" 2>/dev/null || { echo "EARLY_BOOT_REJECTED: ro.build.version.sdk expected>=$sdk_min actual=$sdk"; return 1; }
 if test -f "$dir/compat/lib.sh"; then
  . "$dir/compat/lib.sh"
  set_id=$(compat_kernel_resolve "$dir/compat" "$(uname -r)" 2>/dev/null || true)
  if test -n "$set_id"; then
   echo "EARLY_BOOT_KERNEL_SET=$set_id"
  else
   echo "EARLY_BOOT_WARN_KERNEL: $(uname -r) has no driver set; backend will stay inactive"
  fi
 fi
 echo EARLY_BOOT_PASS
}