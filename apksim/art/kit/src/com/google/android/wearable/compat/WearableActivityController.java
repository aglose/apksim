package com.google.android.wearable.compat;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import java.util.ArrayList;
import java.util.List;

/**
 * apksim's stand-in for the Wear OS shared library {@code com.google.android.wearable}: enough of
 * {@code WearableActivityController} that androidx.wear.ambient and wear-sdk find it, report a current version, and get
 * ambient callbacks. Ambient mode is entered and left via {@link #setAmbient} (the {@code ambient} command).
 */
public class WearableActivityController {
  public static final String EXTRA_BURN_IN_PROTECTION = "com.google.android.wearable.compat.extra.BURN_IN_PROTECTION";
  public static final String EXTRA_LOWBIT_AMBIENT = "com.google.android.wearable.compat.extra.LOWBIT_AMBIENT";

  private static final int SHARED_LIBRARY_VERSION = com.google.android.wearable.WearableSharedLib.version();

  private static final List<WearableActivityController> LIVE = new ArrayList<>();
  private static boolean ambientNow;
  private static boolean burnInProtection, lowBit;

  private final Activity activity;
  private final AmbientCallback callback;
  private boolean enabled;
  private boolean ambient;
  private boolean toldBurnIn, toldLowBit;
  private boolean resumed;

  public WearableActivityController(String tag, Activity activity, AmbientCallback callback) {
    this.activity = activity;
    this.callback = callback;
  }

  public static int getSharedLibraryVersion() {
    return SHARED_LIBRARY_VERSION;
  }

  public final void setAmbientEnabled() {
    enabled = true;
  }

  public final void setAutoResumeEnabled(boolean enabled) {}

  public final void setAmbientGestureEnabled(boolean enabled) {}

  public final void setAmbientOffloadEnabled(boolean enabled) {}

  public final boolean isAmbient() {
    return ambient;
  }

  public final boolean isAutoResumeEnabled() {
    return false;
  }

  public void onCreate() {
    synchronized (LIVE) {
      if (!LIVE.contains(this)) LIVE.add(this);
    }
  }

  public void onResume() {
    resumed = true;
    boolean now = ambient();
    if (now && ambient && !toldCurrentFlags()) change(false);
    if (enabled && ambient != now) {
      synchronized (LIVE) {
        if (!LIVE.contains(this)) LIVE.add(this);
      }
      change(now);
    } else if (ambient) {
      handler.removeCallbacks(update);
      handler.postDelayed(update, UPDATE_MS);
    }
  }

  public void onPause() {
    resumed = false;
    handler.removeCallbacks(update);
  }

  public void onStop() {
    resumed = false;
    handler.removeCallbacks(update);
  }

  public void onDestroy() {
    enabled = false;
    resumed = false;
    ambient = false;
    handler.removeCallbacks(update);
    synchronized (LIVE) {
      LIVE.remove(this);
    }
  }

  public static void reset() {
    List<WearableActivityController> all;
    synchronized (LIVE) {
      ambientNow = burnInProtection = lowBit = false;
      all = new ArrayList<>(LIVE);
      LIVE.clear();
    }
    for (WearableActivityController c : all) {
      c.enabled = false;
      c.resumed = false;
      c.ambient = false;
      c.handler.removeCallbacks(c.update);
    }
  }

  public static boolean setAmbient(boolean on) {
    return setAmbient(on, false, false);
  }

  public static boolean setAmbient(boolean on, boolean burnInProtection, boolean lowBit) {
    List<WearableActivityController> now;
    synchronized (LIVE) {
      ambientNow = on;
      WearableActivityController.burnInProtection = on && burnInProtection;
      WearableActivityController.lowBit = on && lowBit;
      now = new ArrayList<>(LIVE);
    }
    boolean told = false;
    for (WearableActivityController c : now) {
      if (!c.enabled || !c.resumed || c.ambient == on) continue;
      told = true;
      final WearableActivityController target = c;
      Runnable r = new Runnable() {
        @Override public void run() {
          if (target.enabled && target.resumed && target.ambient != on) target.change(on);
        }
      };
      if (Looper.myLooper() == Looper.getMainLooper()) r.run();
      else new Handler(Looper.getMainLooper()).post(r);
    }
    return told;
  }

  public static boolean ambient() {
    synchronized (LIVE) {
      return ambientNow;
    }
  }

  public static String displayFlags() {
    synchronized (LIVE) {
      return (burnInProtection ? " burnin" : "") + (lowBit ? " lowbit" : "");
    }
  }

  private boolean toldCurrentFlags() {
    synchronized (LIVE) {
      return toldBurnIn == burnInProtection && toldLowBit == lowBit;
    }
  }

  private static final long UPDATE_MS = 60_000;
  private final Handler handler = new Handler(Looper.getMainLooper());
  private final Runnable update = new Runnable() {
    @Override public void run() {
      if (!ambient || !resumed || !enabled) return;
      if (callback != null) callback.onUpdateAmbient();
      if (ambient && resumed && enabled) handler.postDelayed(this, UPDATE_MS);
    }
  };

  public final void dump(String prefix, java.io.FileDescriptor fd, java.io.PrintWriter writer, String[] args) {
    writer.println(prefix + "WearableActivityController: enabled=" + enabled + " ambient=" + ambient + " resumed=" + resumed);
  }

  private void change(boolean on) {
    if (!enabled || !resumed) return;
    ambient = on;
    if (on) {
      synchronized (LIVE) {
        toldBurnIn = burnInProtection;
        toldLowBit = lowBit;
      }
    }
    handler.removeCallbacks(update);
    if (callback != null) {
      if (on) {
        Bundle b = new Bundle();
        b.putBoolean(EXTRA_BURN_IN_PROTECTION, toldBurnIn);
        b.putBoolean(EXTRA_LOWBIT_AMBIENT, toldLowBit);
        callback.onEnterAmbient(b);
      } else {
        callback.onExitAmbient();
      }
    }
    if (on && ambient && resumed && enabled) handler.postDelayed(update, UPDATE_MS);
  }

  public static class AmbientCallback {
    public void onEnterAmbient(Bundle ambientDetails) {}

    public void onUpdateAmbient() {}

    public void onExitAmbient() {}

    public void onInvalidateAmbientOffload() {}
  }
}
