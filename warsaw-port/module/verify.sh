#!/system/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Install and boot guard.
#
# Hard failures mean "not this device" or "not this root environment"; the
# installer aborts and the boot guard disables the module.
#
# Version drift (HyperOS build, vendor build, MIShare build, kernel build) is a
# warning: the package installs and boots, but the radio backend stays inactive
# unless a kernel driver set matches exactly. Profiles live in ./compat.

VERIFY_WARNINGS=
fail() { echo "INSTALL_REJECTED: $*" >&2; return 1; }
warn() { VERIFY_WARNINGS="$VERIFY_WARNINGS;$*"; echo "WARN: $*" >&2; }
info() { echo "INFO: $*" >&2; }
require_equal() { test "$2" = "$3" || { fail "$1 expected=$2 actual=$3"; return 1; }; }
require_prop() { require_equal "$1" "$2" "$(getprop "$1")"; }
require_min() { test "$3" -ge "$2" 2>/dev/null || { fail "$1 expected>=$2 actual=$3"; return 1; }; }
module_version() { sed -n 's/^versionCode=//p' "$1/module.prop" | head -n 1; }
check_hash() { echo "$1  $2" | sha256sum -c - || { fail "Stock file mismatch: $2"; return 1; }; }

verify_package() {
 VERIFY_WARNINGS=
 package_dir=$1
 compat=$package_dir/compat
 test -f "$compat/lib.sh" || { fail "Compatibility profiles missing"; return 1; }
 . "$compat/lib.sh"
 . "$compat/device.conf"

 # ---- hard: root environment and device identity -------------------------
 require_equal KSU true "${KSU:-false}" || return 1
 require_equal BOOTMODE true "${BOOTMODE:-false}" || return 1
 require_equal root 0 "$(id -u)" || return 1
 require_prop ro.product.device "$device" || return 1
 require_prop ro.product.model "$model" || return 1
 require_prop ro.soc.manufacturer "$soc_manufacturer" || return 1
 require_prop ro.soc.model "$soc_model" || return 1
 require_prop ro.board.platform "$platform" || return 1
 require_prop ro.hardware "$hardware" || return 1
 require_prop ro.product.cpu.abi "$abi" || return 1
 require_min ro.build.version.sdk "$sdk_min" "$(getprop ro.build.version.sdk)" || return 1
 require_equal SELinux Enforcing "$(getenforce)" || return 1

 # ---- hard: KernelSU, busybox, Xposed/Zygisk -----------------------------
 test -x /data/adb/ksu/bin/ksud && test -x /data/adb/ksu/bin/busybox || { fail "KernelSU tools missing"; return 1; }
 xposed=
 for candidate in zygisk_vector zygisk_lsposed; do
  if test -f "/data/adb/modules/$candidate/module.prop" && test ! -e "/data/adb/modules/$candidate/disable" && test ! -e "/data/adb/modules/$candidate/remove"; then
   xposed=$candidate
   break
  fi
 done
 test -n "$xposed" || { fail "Xposed framework missing or disabled (Vector/LSPosed)"; return 1; }
 test -f /data/adb/modules/zygisksu/module.prop && test ! -e /data/adb/modules/zygisksu/disable && test ! -e /data/adb/modules/zygisksu/remove || { fail "zygisksu missing or disabled"; return 1; }
 xposed_ver=$(module_version "/data/adb/modules/$xposed")
 info "Xposed framework=$xposed versionCode=$xposed_ver"
 zygisk_ver=$(module_version /data/adb/modules/zygisksu); test "$zygisk_ver" = 880 || warn "ZygiskNext versionCode=$zygisk_ver (expected 880)"
 pidof vectord >/dev/null || pidof lspd >/dev/null || { fail "Xposed framework daemon (vectord/lspd) is not running"; return 1; }
 for applet in flock nsenter setsid timeout; do
  /data/adb/ksu/bin/busybox --list | grep -qx "$applet" || { fail "busybox missing $applet"; return 1; }
 done

 # ---- hard: no AirDrop session in flight ---------------------------------
 test ! -e /data/adb/warsaw-xos/state/saved.env && test ! -e /sys/class/net/xos0 &&
 test ! -e /sys/module/wonder && test ! -e /sys/module/houji_wonder_bridge || { fail "Turn AirDrop OFF and restore stock Wi-Fi before installing"; return 1; }
 exclusive=$(getprop sys.xos.exclusive)
 case "$exclusive" in ''|0) ;; *) fail "EXCLUSIVE expected=unset_or_0 actual=$exclusive"; return 1 ;; esac

 # ---- hard: SELinux policy API used by the supervisor --------------------
 /data/adb/ksu/bin/ksud sepolicy check 'allow platform_app_36 default_android_service service_manager { find }' || { fail "Unsupported policy API"; return 1; }
 /data/adb/ksu/bin/ksud sepolicy check 'deny platform_app_36 default_android_service service_manager { find }' || { fail "Unsupported policy API"; return 1; }

 # ---- soft: system, vendor and kernel build drift ------------------------
 info "system=$(getprop ro.build.version.incremental) vendor=$(getprop ro.vendor.build.version.incremental)"
 info "fingerprint=$(getprop ro.build.fingerprint)"
 kernel_release=$(uname -r)
 info "kernel=$kernel_release"
 kernel_id=$(compat_kernel_resolve "$compat" "$kernel_release" 2>/dev/null || true)
 if test -z "$kernel_id"; then
  warn "kernel $kernel_release has no driver set; package installs, AirDrop backend stays inactive"
 else
  info "kernel set=$kernel_id"
  compat_kernel_set_ok "$compat" "$kernel_id" "$package_dir/payload" ||
   warn "driver payload for kernel set $kernel_id failed its own hash check"
  config_sha=$(compat_kernel_field "$compat" "$kernel_id" config_sha)
  if test -n "$config_sha"; then
   compat_check_sha "$config_sha" /proc/config.gz ||
    warn "kernel config differs from set $kernel_id; activation will be blocked"
  fi
  if compat_kernel_stock_ok "$compat" "$kernel_id" /vendor_dlkm/lib/modules/qca_cld3_kiwi_v2.ko; then
   info "stock WLAN driver matches set $kernel_id"
  else
   warn "stock qca_cld3_kiwi_v2.ko differs from set $kernel_id; activation will be blocked"
  fi
 fi

 wlan_pci=/sys/bus/pci/devices/0000:01:00.0
 test "$(cat "$wlan_pci/vendor" 2>/dev/null)" = 0x17cb || warn "unexpected WLAN PCI vendor"
 test "$(cat "$wlan_pci/device" 2>/dev/null)" = 0x1107 || warn "unexpected WLAN PCI device"
 test -e /sys/module/qca_cld3_kiwi_v2/notes/.note.gnu.build-id ||
  warn "WLAN build-id note missing (stock driver not loaded?)"

 if compat_firmware_ok "$compat" /vendor/firmware_mnt/image/kiwi/amss20.bin; then
  info "stock amss20.bin is a known image"
 else
  warn "stock amss20.bin is not in firmware.conf; activation will be blocked, restore stays safe"
 fi

 # ---- soft: MIShare build ------------------------------------------------
 native_path=$(pm path --user 0 com.miui.mishare.connectivity 2>&1) || { fail "MIShare missing"; return 1; }
 case "$native_path" in package:*/base.apk) native_path=${native_path#package:} ;; *) fail "Unsupported MIShare layout"; return 1 ;; esac
 mishare_ver=$(dumpsys package com.miui.mishare.connectivity 2>/dev/null | sed -n 's/^ *versionName=//p' | head -n 1)
 if compat_app_known "$compat" "$native_path"; then
  info "MIShare ${mishare_ver:-unknown} is a tested build"
 else
  warn "MIShare ${mishare_ver:-unknown} is untested (expected $(compat_app_expected "$compat")); install continues but verify AirDrop before relying on it"
 fi

 # ---- hard: bundled payload integrity ------------------------------------
 verify_archive "$package_dir" "${2:-complete}" || return 1

 if test -n "$VERIFY_WARNINGS"; then
  echo COMPATIBILITY_WARN
 else
  echo COMPATIBILITY_PASS
 fi
 return 0
}

# The public archive omits exactly one external input (the S24 Ultra EZIF
# firmware), which is fetched from Samsung on demand. Its expected digest
# stays in files.sha256; everything else is always verified. A missing
# firmware is not a hard failure: the module boots normally and fetches it.
verify_archive() {
 (cd "$1" && sed '\|  payload/firmware/ezif.bin$|d' files.sha256 | sha256sum -c -) || { fail "Archive checksum mismatch"; return 1; }
 if test -f "$1/payload/firmware/ezif.bin"; then
  (cd "$1" && grep '  payload/firmware/ezif.bin$' files.sha256 | sha256sum -c -) || { fail "Firmware checksum mismatch"; return 1; }
 else
  info "firmware not present yet; it will be fetched automatically when online"
 fi
}