SKIPMOUNT=true
. "$MODPATH/verify.sh"
ui_print "- Checking hardware, OS, ABI, WLAN, framework and payload..."
verify_package "$MODPATH" external-pending || abort "! Compatibility failed; no APK changes were made."
. "$MODPATH/import-firmware.sh"
ui_print "- Importing verified external firmware (or fetching it automatically)..."
if ! import_firmware "$MODPATH"; then
 ui_print "- Firmware not available yet; install continues. The module will fetch it"
 ui_print "  automatically after boot, or tap '获取固件' in the module WebUI."
fi
verify_archive "$MODPATH" || abort "! Complete payload verification failed; no APK changes were made."
set_perm_recursive "$MODPATH" 0 0 0700 0600
for script in action.sh backend-action.sh coexist.sh fetch-firmware.sh post-fs-data.sh service.sh bootstrap.sh uninstall.sh; do set_perm "$MODPATH/$script" 0 0 0700; done
test -f "$MODPATH/payload/fwfetch" && set_perm "$MODPATH/payload/fwfetch" 0 0 0700
apk_stage=$(mktemp /data/local/tmp/annibale-apk.XXXXXX) || abort "! Cannot stage APK."
cp "$MODPATH/companion/Annibale-XOS-Compat.apk" "$apk_stage" || { rm -f "$apk_stage"; abort "! APK staging failed."; }
chmod 644 "$apk_stage"
chcon u:object_r:shell_data_file:s0 "$apk_stage" || { rm -f "$apk_stage"; abort "! Cannot label APK."; }
ui_print "- Installing integrated LSPosed app..."
apk_result=$(pm install -r --user 0 "$apk_stage" 2>&1)
apk_rc=$?
rm -f "$apk_stage"
if test "$apk_rc" != 0 || ! printf '%s\n' "$apk_result" | grep -q '^Success$'; then
 ui_print "$apk_result"
 abort "! APK install failed; incompatible old signatures are not force-removed."
fi
cmd appops set org.annibale.xoscompat android:write_settings allow >/dev/null 2>&1 || true
cmd statusbar remove-tile org.annibale.xoscompat/.AirDropTile >/dev/null 2>&1 || true
ui_print "- Reboot, then activate K90 AirDrop in LSPosed (MIShare scope only)."
ui_print "- No separate app root authorization is required."
# The Wi-Fi coexist hook is now merged into K90 Ultra (org.annibale.xoscompat).
# Remove the old separate hook package if upgrading from v0.4.13 or older.
if pm path org.annibale.xoscoexist >/dev/null 2>&1; then
 ui_print "- Removing old separate coexist hook (merged into K90 Ultra)..."
 pm uninstall --user 0 org.annibale.xoscoexist >/dev/null 2>&1 || true
fi
