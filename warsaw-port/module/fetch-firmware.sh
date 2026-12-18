#!/system/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Obtain the S24 Ultra EZIF firmware (amss20.bin) without manual distribution:
#   1. reuse a verified copy already on the device (module, /data, Download);
#   2. otherwise fetch the few needed MB from Samsung's official FUS server with
#      the bundled fwfetch helper and verify the fixed SHA-256.
# Prints FIRMWARE_READY / FIRMWARE_FETCH_FAILED / FIRMWARE_BUSY and exits 0 only
# when a verified payload/firmware/ezif.bin is in place.
set -u
moddir=${0%/*}
root=/data/adb/warsaw-xos
state=$root/state
expected=37d409044902fb5e4eb47aff5c543adb0dfd6a56e4e38ff723feb823bc8b522f
target=/sdcard/Download/s24u-amss20.bin
log=$state/firmware-fetch.log
quiet=0
force=0
for arg in "$@"; do
 case "$arg" in
  -q|--quiet) quiet=1 ;;
  -f|--force) force=1 ;;
 esac
done
bb=
for cand in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
 test -x "$cand" && { bb=$cand; break; }
done
umask 077
mkdir -p "$state" "$moddir/payload/firmware" "$root/firmware" 2>/dev/null || true

say() { test "$quiet" = 1 || echo "$@"; }

file_sha() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }
ok_file() { test -f "$1" && test "$(file_sha "$1")" = "$expected"; }

install_copy() {
 src=$1
 dst=$moddir/payload/firmware/ezif.bin
 mkdir -p "${dst%/*}" || return 1
 cp "$src" "$dst.pending" && ok_file "$dst.pending" && chmod 600 "$dst.pending" && mv "$dst.pending" "$dst" || { rm -f "$dst.pending"; return 1; }
 mkdir -p "$root/firmware" 2>/dev/null || true
 cp "$dst" "$root/firmware/ezif.bin" && ok_file "$root/firmware/ezif.bin" && chmod 600 "$root/firmware/ezif.bin" || true
 rm -f "$state/firmware-fetch.error"
 touch "$state/firmware-fetched"
 return 0
}

# 1. Already installed.
if test "$force" != 1 && ok_file "$moddir/payload/firmware/ezif.bin"; then
 install_copy "$moddir/payload/firmware/ezif.bin" || true
 say "FIRMWARE_READY source=module"
 exit 0
fi

# 2. Local verified copies (no network needed).
if test "$force" != 1; then
 for src in "$target" /sdcard/Download/ezif.bin "$root/firmware/ezif.bin"; do
  if ok_file "$src"; then
   install_copy "$src" || continue
   say "FIRMWARE_READY source=$src"
   exit 0
  fi
 done
fi

# 3. Fetch from Samsung FUS.
if test -n "$bb"; then
 exec 7>"$state/firmware-fetch.lock"
 if ! "$bb" flock -n 7 7>&7; then
  say "FIRMWARE_BUSY"
  exit 75
 fi
fi

helper_src=$moddir/payload/fwfetch
helper=$root/fwfetch.run
if test ! -x "$helper_src" && test ! -f "$helper_src"; then
 echo "FIRMWARE_FETCH_FAILED reason=helper_missing"
 echo "helper_missing" > "$state/firmware-fetch.error"
 exit 1
fi
mkdir -p "$state" || exit 1
cp "$helper_src" "$helper.pending" && chmod 700 "$helper.pending" && mv "$helper.pending" "$helper" || {
 echo "FIRMWARE_FETCH_FAILED reason=helper_copy"
 echo "helper_copy" > "$state/firmware-fetch.error"
 exit 1
}
rm -rf "$state/fwfetch-tmp" 2>/dev/null || true
mkdir -p "$state/fwfetch-tmp" || exit 1
fetch_out=$target
if test "$force" = 1; then
 fetch_out=$state/fwfetch-out.bin
 rm -f "$fetch_out" 2>/dev/null || true
fi
: > "$log"
if test -n "$bb"; then
 "$bb" timeout -s TERM -k 5 300 "$helper" -o "$fetch_out" --work-dir "$state/fwfetch-tmp" >"$log" 2>&1
 rc=$?
else
 "$helper" -o "$fetch_out" --work-dir "$state/fwfetch-tmp" >"$log" 2>&1
 rc=$?
fi
rm -rf "$state/fwfetch-tmp" 2>/dev/null || true
rm -f "$helper" 2>/dev/null || true
if test "$rc" != 0 || ! ok_file "$fetch_out"; then
 reason=$(tail -n 1 "$log" 2>/dev/null)
 test -n "$reason" || reason="fetch_rc=$rc"
 echo "FIRMWARE_FETCH_FAILED reason=$reason"
 echo "$reason" > "$state/firmware-fetch.error"
 exit 1
fi
install_copy "$fetch_out" || {
 echo "FIRMWARE_FETCH_FAILED reason=install_copy"
 echo "install_copy" > "$state/firmware-fetch.error"
 exit 1
}
test "$force" = 1 && rm -f "$fetch_out" 2>/dev/null || true
say "FIRMWARE_READY source=samsung_fus"
exit 0
