# SPDX-License-Identifier: GPL-2.0-only
# Compatibility helpers shared by the installer, the boot guard and the radio
# state machine.
#
# Profiles live next to this file:
#   device.conf          hard device identity
#   app.conf             MIShare builds known to work with the XosBridge AIDL
#   firmware.conf        known stock amss20.bin hashes
#   kernels/index.conf   list of supported driver sets
#   kernels/<id>.conf    one driver set (paths are relative to the payload root)
#
# Adding a kernel never requires editing a script: add an id to index.conf and
# a matching <id>.conf next to it.
#
# Every temporary uses a _compat_ prefix. These functions are sourced by the
# boot guard, so a generic name such as "root" would silently overwrite the
# caller's runtime directory and break startup.

compat_check_sha() { echo "$1  $2" | sha256sum -c - >/dev/null 2>&1; }

# $1: space separated hashes, $2: file
compat_check_any() {
 for _compat_hash in $1; do
  compat_check_sha "$_compat_hash" "$2" && return 0
 done
 return 1
}

compat_kernel_ids() {
 test -f "$1/kernels/index.conf" || return 1
 sed -n 's/^id=//p' "$1/kernels/index.conf"
}

compat_kernel_field() {
 case "$3" in ''|*[!a-z0-9_]*) return 1 ;; esac
 ( . "$1/kernels/$2.conf" && eval "printf '%s' \"\${$3:-}\"" )
}

# Print the matching set id for a kernel release (default: uname -r).
compat_kernel_resolve() {
 _compat_dir=$1
 _compat_release=${2:-$(uname -r)}
 for _compat_id in $(compat_kernel_ids "$_compat_dir"); do
  test -f "$_compat_dir/kernels/$_compat_id.conf" || continue
  _compat_matched=$(
   . "$_compat_dir/kernels/$_compat_id.conf"
   if test -n "${kernel_release:-}" && test "$kernel_release" = "$_compat_release"; then
    echo 1
   elif test -n "${kernel_prefix:-}" && test "${_compat_release#"$kernel_prefix"}" != "$_compat_release"; then
    echo 1
   fi
  )
  if test "$_compat_matched" = 1; then
   echo "$_compat_id"
   return 0
  fi
 done
 return 1
}

# Verify the bundled driver files for a set against their manifest hashes.
# $1: compat dir, $2: set id, $3: root the paths are relative to
compat_kernel_set_ok() {
 _compat_dir=$1
 _compat_id=$2
 _compat_root=$3
 test -n "$_compat_id" || return 1
 test -f "$_compat_dir/kernels/$_compat_id.conf" || return 1
 _compat_qca=$(compat_kernel_field "$_compat_dir" "$_compat_id" qca) || return 1
 _compat_qca_sha=$(compat_kernel_field "$_compat_dir" "$_compat_id" qca_sha) || return 1
 _compat_bridge=$(compat_kernel_field "$_compat_dir" "$_compat_id" bridge) || return 1
 _compat_bridge_sha=$(compat_kernel_field "$_compat_dir" "$_compat_id" bridge_sha) || return 1
 _compat_wonder=$(compat_kernel_field "$_compat_dir" "$_compat_id" wonder) || return 1
 _compat_wonder_sha=$(compat_kernel_field "$_compat_dir" "$_compat_id" wonder_sha) || return 1
 compat_check_sha "$_compat_qca_sha" "$_compat_root/$_compat_qca" || return 1
 compat_check_sha "$_compat_bridge_sha" "$_compat_root/$_compat_bridge" || return 1
 compat_check_sha "$_compat_wonder_sha" "$_compat_root/$_compat_wonder" || return 1
 _compat_config_sha=$(compat_kernel_field "$_compat_dir" "$_compat_id" config_sha)
 if test -n "$_compat_config_sha"; then
  test -r /proc/config.gz || return 1
  compat_check_sha "$_compat_config_sha" /proc/config.gz || return 1
 fi
 return 0
}

# The device's stock qca module must be one of the builds this set was made for.
compat_kernel_stock_ok() {
 ( . "$1/kernels/$2.conf"; compat_check_any "${stock_qca_sha:-}" "$3" )
}

# Optional exact kernel /proc/config.gz match (skipped when config_sha is empty).
compat_kernel_config_ok() {
 _compat_config_sha=$(compat_kernel_field "$1" "$2" config_sha)
 if test -n "$_compat_config_sha"; then
  test -r /proc/config.gz || return 1
  compat_check_sha "$_compat_config_sha" /proc/config.gz || return 1
 fi
 return 0
}

compat_firmware_ok() {
 ( . "$1/firmware.conf"; compat_check_any "${amss20_sha:-}" "$2" )
}

compat_app_known() {
 ( . "$1/app.conf"; compat_check_any "${mishare_sha:-}" "$2" )
}

compat_app_expected() {
 ( . "$1/app.conf"; printf '%s' "${mishare_expected:-}" )
}