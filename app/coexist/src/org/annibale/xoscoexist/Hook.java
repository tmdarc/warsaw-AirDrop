package org.annibale.xoscoexist;

import android.net.wifi.WifiInfo;
import android.util.Log;
import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.callbacks.XC_LoadPackage;
import java.lang.reflect.Method;

public final class Hook implements IXposedHookLoadPackage {
    private static final String PACKAGE = "com.miui.mishare.connectivity";
    private static final String TAG = "AnnibaleXosCoexist";
    private static final String PROP = "sys.xos.coexist";
    private Method getProperty;

    @Override
    public void handleLoadPackage(XC_LoadPackage.LoadPackageParam loaded) throws Throwable {
        if (!PACKAGE.equals(loaded.packageName)) return;
        getProperty = Class.forName("android.os.SystemProperties")
                .getDeclaredMethod("get", String.class, String.class);
        XposedBridge.hookMethod(WifiInfo.class.getDeclaredMethod("getFrequency"),
                new XC_MethodHook() {
                    @Override
                    protected void afterHookedMethod(MethodHookParam param) {
                        if (!coexistActive()) return;
                        Object result = param.getResult();
                        if (result instanceof Integer) {
                            int freq = (Integer) result;
                            if (freq >= 5000 && freq < 6000) {
                                param.setResult(2412);
                                Log.i(TAG, "COEXIST_HIDE_5GHZ freq=" + freq);
                            }
                        }
                    }
                });
        Log.i(TAG, "COEXIST_HOOK_ACTIVE");
    }

    private boolean coexistActive() {
        try {
            return "1".equals(getProperty.invoke(null, PROP, "0"));
        } catch (Throwable error) {
            return false;
        }
    }
}
