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

compat_check_sha() { echo "$1  $2" | sha256sum -c - >/dev/null 2>&1; }

# $1: space separated hashes, $2: file
compat_check_any() {
 for hash in $1; do
  compat_check_sha "$hash" "$2" && return 0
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
 dir=$1
 release=${2:-$(uname -r)}
 for id in $(compat_kernel_ids "$dir"); do
  test -f "$dir/kernels/$id.conf" || continue
  matched=$(
   . "$dir/kernels/$id.conf"
   if test -n "${kernel_release:-}" && test "$kernel_release" = "$release"; then
    echo 1
   elif test -n "${kernel_prefix:-}" && test "${release#"$kernel_prefix"}" != "$release"; then
    echo 1
   fi
  )
  if test "$matched" = 1; then
   echo "$id"
   return 0
  fi
 done
 return 1
}

# Verify the bundled driver files for a set against their manifest hashes.
# $1: compat dir, $2: set id, $3: root the paths are relative to
compat_kernel_set_ok() {
 dir=$1
 id=$2
 root=$3
 test -n "$id" || return 1
 test -f "$dir/kernels/$id.conf" || return 1
 qca=$(compat_kernel_field "$dir" "$id" qca) || return 1
 qca_sha=$(compat_kernel_field "$dir" "$id" qca_sha) || return 1
 bridge=$(compat_kernel_field "$dir" "$id" bridge) || return 1
 bridge_sha=$(compat_kernel_field "$dir" "$id" bridge_sha) || return 1
 wonder=$(compat_kernel_field "$dir" "$id" wonder) || return 1
 wonder_sha=$(compat_kernel_field "$dir" "$id" wonder_sha) || return 1
 compat_check_sha "$qca_sha" "$root/$qca" || return 1
 compat_check_sha "$bridge_sha" "$root/$bridge" || return 1
 compat_check_sha "$wonder_sha" "$root/$wonder" || return 1
 config_sha=$(compat_kernel_field "$dir" "$id" config_sha)
 if test -n "$config_sha"; then
  test -r /proc/config.gz || return 1
  compat_check_sha "$config_sha" /proc/config.gz || return 1
 fi
 return 0
}

# The device's stock qca module must be one of the builds this set was made for.
compat_kernel_stock_ok() {
 ( . "$1/kernels/$2.conf"; compat_check_any "${stock_qca_sha:-}" "$3" )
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