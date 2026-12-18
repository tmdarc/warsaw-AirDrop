SKIPMOUNT=true
. "$MODPATH/verify.sh"
ui_print "- Checking hardware, OS, ABI, WLAN, framework and payload..."
verify_package "$MODPATH" external-pending || abort "! Compatibility failed; no APK changes were made."
. "$MODPATH/import-firmware.sh"
ui_print "- Importing verified external firmware (or reusing previous installation)..."
import_firmware "$MODPATH" || abort "! Firmware missing or incompatible; no APK changes were made."
verify_archive "$MODPATH" || abort "! Complete payload verification failed; no APK changes were made."
set_perm_recursive "$MODPATH" 0 0 0700 0600
for script in action.sh backend-action.sh coexist.sh post-fs-data.sh service.sh bootstrap.sh uninstall.sh; do set_perm "$MODPATH/$script" 0 0 0700; done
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
ui_print "- Reboot, then activate K90 AirDrop in LSPosed (MIShare scope only)."
ui_print "- No separate app root authorization is required."
hook_apk="$MODPATH/companion/AirDrop-Coexist-Hook.apk"
if test -f "$hook_apk"; then
 ui_print "- Installing experimental AirDrop + Wi-Fi coexist hook..."
 hook_stage=$(mktemp /data/local/tmp/airdrop-coexist-hook.XXXXXX) || hook_stage=
 if test -n "$hook_stage"; then
  cp "$hook_apk" "$hook_stage"
  chmod 644 "$hook_stage"
  chcon u:object_r:shell_data_file:s0 "$hook_stage" || true
  hook_result=$(pm install -r --user 0 "$hook_stage" 2>&1)
  hook_rc=$?
  rm -f "$hook_stage"
  if test "$hook_rc" = 0 && printf '%s
' "$hook_result" | grep -q '^Success$'; then
   if test -x /data/adb/lspd/cli; then
    /data/adb/lspd/cli modules enable org.annibale.xoscoexist >/dev/null 2>&1 || true
    /data/adb/lspd/cli scope add org.annibale.xoscoexist com.miui.mishare.connectivity/0 >/dev/null 2>&1 || true
   fi
   ui_print "- Coexist hook installed. Enable it in LSPosed/Vector for MIShare if not enabled automatically."
  else
   ui_print "! WARN: coexist hook APK install failed; coexist mode may disconnect Wi-Fi on 5GHz"
  fi
 else
  ui_print "! WARN: could not stage coexist hook APK"
 fi
fi
