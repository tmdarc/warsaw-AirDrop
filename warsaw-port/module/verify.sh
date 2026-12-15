#!/system/bin/sh
fail() { echo "INSTALL_REJECTED: $*" >&2; return 1; }
require_equal() { test "$2" = "$3" || { fail "$1 expected=$2 actual=$3"; return 1; }; }
require_prop() { require_equal "$1" "$2" "$(getprop "$1")"; }
module_version() { sed -n 's/^versionCode=//p' "$1/module.prop" | head -n 1; }
check_hash() { echo "$1  $2" | sha256sum -c - || { fail "Stock file mismatch: $2"; return 1; }; }
verify_package() {
 package_dir=$1
 require_equal KSU true "${KSU:-false}" || return 1
 require_equal BOOTMODE true "${BOOTMODE:-false}" || return 1
 require_equal root 0 "$(id -u)" || return 1
 require_prop ro.product.device warsaw || return 1
 require_prop ro.product.model M332BF || return 1
 require_prop ro.soc.manufacturer QTI || return 1
 require_prop ro.soc.model SM8750 || return 1
 require_prop ro.board.platform sun || return 1
 require_prop ro.hardware qcom || return 1
 require_prop ro.product.cpu.abi arm64-v8a || return 1
 require_prop ro.build.version.sdk 37 || return 1
 require_prop ro.build.version.incremental OS4.0.11.0.XHPCNXM || return 1
 require_prop ro.vendor.build.version.incremental OS4.0.10.1.XHPCN || return 1
 require_prop ro.build.fingerprint Redmi/warsaw/warsaw:17/CP2A.260605.016/OS4.0.11.0.XHPCNXM:user/release-keys || return 1
 grep -qF 'Linux version 6.6.118-android15-8-g0908354dac1b-ab16143355-4k ' /proc/version || { fail "Kernel ABI mismatch"; return 1; }
 # warsaw port: /proc/version hash differs by build metadata; prefix check above is authoritative.
 test "$(cat /sys/bus/pci/devices/0000:01:00.0/vendor 2>/dev/null)" = 0x17cb || echo "WARN: unexpected WLAN PCI vendor" >&2
 test "$(cat /sys/bus/pci/devices/0000:01:00.0/device 2>/dev/null)" = 0x1107 || echo "WARN: unexpected WLAN PCI device" >&2
 require_equal SELinux Enforcing "$(getenforce)" || return 1
 test -x /data/adb/ksu/bin/ksud && test -x /data/adb/ksu/bin/busybox || { fail "KernelSU tools missing"; return 1; }
 test -x /data/adb/ksu/bin/ksud || { fail "ksud missing"; return 1; }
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
 echo "INFO: Xposed framework=$xposed versionCode=$xposed_ver" >&2
 zygisk_ver=$(module_version /data/adb/modules/zygisksu); test "$zygisk_ver" = 880 || echo "WARN: ZygiskNext versionCode=$zygisk_ver (expected 880)" >&2
 pidof vectord >/dev/null || pidof lspd >/dev/null || { fail "Xposed framework daemon (vectord/lspd) is not running"; return 1; }
 for applet in flock nsenter setsid timeout; do
  /data/adb/ksu/bin/busybox --list | grep -qx "$applet" || { fail "busybox missing $applet"; return 1; }
 done
 test ! -e /data/adb/warsaw-xos/state/saved.env && test ! -e /sys/class/net/xos0 &&
 test ! -e /sys/module/wonder && test ! -e /sys/module/houji_wonder_bridge || { fail "Turn AirDrop OFF and restore stock Wi-Fi before installing"; return 1; }
 exclusive=$(getprop sys.xos.exclusive)
 case "$exclusive" in ''|0) ;; *) fail "EXCLUSIVE expected=unset_or_0 actual=$exclusive"; return 1 ;; esac
 check_hash af0297242e836badb3b2fb1aedb20adb2f7ff187bd9ce43a72a11ae7a29eb9d2 /vendor_dlkm/lib/modules/qca_cld3_kiwi_v2.ko || return 1
 check_hash 3044b0b5452b8b42405705121332ecb7f23ff1c63c519472d2f87f5abd92e359 /vendor/firmware_mnt/image/kiwi/amss20.bin || return 1
 test -e /sys/module/qca_cld3_kiwi_v2/notes/.note.gnu.build-id || { fail "WLAN build-id note missing"; return 1; }
 native_path=$(pm path --user 0 com.miui.mishare.connectivity 2>&1) || { fail "MIShare missing"; return 1; }
 case "$native_path" in package:*/base.apk) native_path=${native_path#package:} ;; *) fail "Unsupported MIShare layout"; return 1 ;; esac
 check_hash 94b8c8914fdb58e8bfa28a5890e827ecae5fd967d9fe1b597d96a6a9b7e9f1bb "$native_path" || { fail "Requires MIShare 5.5.1_20261126_2148 (50501)"; return 1; }
 /data/adb/ksu/bin/ksud sepolicy check 'allow platform_app_36 default_android_service service_manager { find }' || { fail "Unsupported policy API"; return 1; }
 /data/adb/ksu/bin/ksud sepolicy check 'deny platform_app_36 default_android_service service_manager { find }' || { fail "Unsupported policy API"; return 1; }
 verify_archive "$package_dir" "${2:-complete}" || return 1
 echo COMPATIBILITY_PASS
}

# The public archive omits exactly one external input. Its expected digest is
# still present in files.sha256; boot/runtime always verify the complete list.
verify_archive() {
 if test "${2:-complete}" = external-pending; then
  (cd "$1" && sed '\|  payload/firmware/ezif.bin$|d' files.sha256 | sha256sum -c -) || { fail "Archive checksum mismatch"; return 1; }
 else
  (cd "$1" && sha256sum -c files.sha256) || { fail "Archive checksum mismatch"; return 1; }
 fi
}
