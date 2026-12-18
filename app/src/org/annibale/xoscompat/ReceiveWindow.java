package org.annibale.xoscompat;

import android.app.Service;
import android.content.ContentResolver;
import android.content.Intent;
import android.database.ContentObserver;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import java.lang.reflect.Method;

/**
 * AirDrop receiving follows Xiaomi Share's own visibility switch
 * ({@code Settings.System mishare_switch_status}: 0 off, 1 same account,
 * 2 everyone). Xiaomi Share turns "everyone" back after 10 minutes, so the
 * Control Center tile / Settings switch becomes Apple's "Everyone for
 * 10 Minutes" AirDrop window without a separate receive page.
 */
final class ReceiveWindow {
    static final String SWITCH = "mishare_switch_status";
    static final int SWITCH_EVERYONE = 2;
    private static final String TAG = "AnnibaleXosCompat";
    private static final String FORCE_START = "com.miui.mishare.action.AIRDROP_FORCE_START_RECEIVE";
    private static final String FORCE_STOP = "com.miui.mishare.action.AIRDROP_FORCE_STOP_RECEIVE";
    private static final String MISHARE_SERVICE = "com.miui.mishare.connectivity.MiShareService";
    private static final String AIRDROP_SERVICE = "com.xiaomi.sharop.service.AirDropService";

    private final Handler handler = new Handler(Looper.getMainLooper());
    private Service miShare;
    private Service airDrop;
    private ContentObserver observer;
    private boolean receiving;
    private Method stopSession;
    private Method sendingDiscovery;

    static void install(ClassLoader loader) {
        try {
            ReceiveWindow window = new ReceiveWindow();
            Class<?> miShareClass = loader.loadClass(MISHARE_SERVICE);
            Class<?> airDropClass = loader.loadClass(AIRDROP_SERVICE);
            window.stopSession = airDropClass.getMethod("stopSharopSession", boolean.class);
            window.sendingDiscovery = airDropClass.getMethod("isSendingDiscoveryRunning");
            XposedBridge.hookMethod(miShareClass.getDeclaredMethod("onCreate"), new XC_MethodHook() {
                @Override
                protected void afterHookedMethod(MethodHookParam param) {
                    window.attach((Service) param.thisObject);
                }
            });
            XposedBridge.hookMethod(miShareClass.getDeclaredMethod("onDestroy"), new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    if (window.miShare == param.thisObject) {
                        window.detach();
                    }
                }
            });
            XposedBridge.hookMethod(airDropClass.getDeclaredMethod("onCreate"), new XC_MethodHook() {
                @Override
                protected void afterHookedMethod(MethodHookParam param) {
                    window.airDrop = (Service) param.thisObject;
                }
            });
            XposedBridge.hookMethod(airDropClass.getDeclaredMethod("onDestroy"), new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    if (window.airDrop == param.thisObject) {
                        window.airDrop = null;
                    }
                }
            });
            Log.i(TAG, "RECEIVE_SWITCH_HOOK_ACTIVE");
        } catch (Throwable error) {
            Log.w(TAG, "RECEIVE_SWITCH_HOOK_FAILED", error);
        }
    }

    private void attach(Service service) {
        detach();
        miShare = service;
        receiving = false;
        observer = new ContentObserver(handler) {
            @Override
            public void onChange(boolean selfChange) {
                handler.post(ReceiveWindow.this::apply);
            }
        };
        try {
            service.getContentResolver().registerContentObserver(
                    Settings.System.getUriFor(SWITCH), false, observer);
        } catch (Throwable error) {
            Log.w(TAG, "RECEIVE_SWITCH_OBSERVER_FAILED", error);
        }
        apply();
    }

    private void detach() {
        if (observer != null && miShare != null) {
            try {
                miShare.getContentResolver().unregisterContentObserver(observer);
            } catch (Throwable ignored) {
            }
        }
        observer = null;
        miShare = null;
        receiving = false;
    }

    private void apply() {
        if (miShare == null) {
            return;
        }
        ContentResolver resolver = miShare.getContentResolver();
        boolean everyone = false;
        try {
            everyone = Settings.System.getInt(resolver, SWITCH, 0) == SWITCH_EVERYONE;
        } catch (Throwable error) {
            Log.w(TAG, "RECEIVE_SWITCH_READ_FAILED", error);
        }
        if (everyone == receiving) {
            return;
        }
        receiving = everyone;
        if (!everyone && airDrop != null) {
            try {
                stopSession.invoke(airDrop, sendingDiscovery.invoke(airDrop));
            } catch (Throwable error) {
                Log.w(TAG, "AIRDROP_STOP_SESSION_FAILED", error);
            }
        }
        try {
            miShare.onStartCommand(new Intent(everyone ? FORCE_START : FORCE_STOP), 0, 0);
            Log.i(TAG, "AIRDROP_RECEIVE_SWITCH " + (everyone ? "on" : "off"));
        } catch (Throwable error) {
            Log.w(TAG, "AIRDROP_RECEIVE_SWITCH_FAILED", error);
        }
    }
}
