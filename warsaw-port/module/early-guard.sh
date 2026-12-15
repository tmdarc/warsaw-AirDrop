#!/system/bin/sh
early_guard() {
 for field in 'ro.product.device=warsaw' 'ro.product.model=M332BF' 'ro.soc.model=SM8750' 'ro.board.platform=sun' 'ro.build.version.sdk=37' 'ro.build.version.incremental=OS4.0.11.0.XHPCNXM'; do
  key=$(printf '%s' "$field" | cut -d= -f1)
  expected=$(printf '%s' "$field" | cut -d= -f2-)
  actual=$(getprop "$key")
  test "$actual" = "$expected" || { echo "EARLY_BOOT_REJECTED: $key expected=$expected actual=$actual"; return 1; }
 done
 grep -qF 'Linux version 6.6.118-android15-8-g0908354dac1b-ab16143355-4k ' /proc/version || { echo EARLY_BOOT_REJECTED_KERNEL; return 1; }
 echo EARLY_BOOT_PASS
}
