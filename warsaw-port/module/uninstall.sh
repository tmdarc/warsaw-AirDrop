#!/system/bin/sh
# Full cleanup when warsaw_airdrop is uninstalled.
root=/data/adb/warsaw-xos
cleanup=/data/adb/service.d/warsaw_airdrop_cleanup.sh
tile=org.annibale.xoscompat/.AirDropTile

# Remove quick settings tile (best effort).
cmd statusbar remove-tile "$tile" >/dev/null 2>&1 || true

# Ask a running supervisor/XosBridge to stop and restore the stock WLAN driver.
if test -d "$root/state"; then
 touch "$root/state/stop-broker" "$root/state/stop-supervisor" 2>/dev/null || true
fi
pid=$(cat "$root/state/supervisor.pid" 2>/dev/null || true)
case "$pid" in ''|*[!0-9]*) pid= ;; esac
if test -n "$pid" && kill -0 "$pid" 2>/dev/null; then
 i=0
 while test "$i" -lt 45 && kill -0 "$pid" 2>/dev/null; do
  sleep 1
  i=$((i + 1))
 done
 if kill -0 "$pid" 2>/dev/null; then
  kill -TERM "$pid" 2>/dev/null || true
  sleep 3
 fi
fi
runner=$(cat "$root/state/runner.pid" 2>/dev/null || true)
case "$runner" in ''|*[!0-9]*) ;; *) kill -TERM "$runner" 2>/dev/null || true ;; esac
pkill -f XosBridge >/dev/null 2>&1 || true

# Remove runtime directory (drivers, firmware copy, logs, saved.env, state).
rm -rf "$root"

# Immediate cleanup of companion APKs and temporary install files.
pm uninstall --user 0 org.annibale.xoscompat >/dev/null 2>&1 || true
pm uninstall --user 0 org.annibale.xoscoexist >/dev/null 2>&1 || true
rm -f /data/local/tmp/warsaw-*.zip /data/local/tmp/compat-new.apk /data/local/tmp/devcompat.apk 2>/dev/null || true

# Deferred cleanup at next boot: handles early post-fs-data timing and /sdcard.
mkdir -p /data/adb/service.d 2>/dev/null || true
cat > "$cleanup" <<'INNER'
#!/system/bin/sh
# One-shot cleanup left by warsaw_airdrop uninstall.sh.
# If the module was reinstalled before this boot, keep the new install intact.
if test -f /data/adb/modules/warsaw_airdrop/module.prop && test ! -e /data/adb/modules/warsaw_airdrop/remove; then
 rm -f "$0"
 exit 0
fi
for i in $(seq 1 60); do
 [ "$(getprop sys.boot_completed)" = 1 ] && break
 sleep 1
done
pm uninstall --user 0 org.annibale.xoscompat >/dev/null 2>&1 || true
pm uninstall --user 0 org.annibale.xoscoexist >/dev/null 2>&1 || true
cmd statusbar remove-tile org.annibale.xoscompat/.AirDropTile >/dev/null 2>&1 || true
rm -rf /data/adb/warsaw-xos
rm -f /data/local/tmp/warsaw-*.zip /data/local/tmp/compat-new.apk /data/local/tmp/devcompat.apk
rm -f "$0"
INNER
chmod 700 "$cleanup" 2>/dev/null || true
chown root:root "$cleanup" 2>/dev/null || true
