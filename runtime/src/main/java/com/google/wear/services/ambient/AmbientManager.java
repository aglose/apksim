package com.google.wear.services.ambient;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;

/**
 * Stand-in for {@code com.google.wear.services.ambient.AmbientManager} (Wear SDK API 34+).
 * Unified with legacy {@code WearableActivityController} so {@code ambient on|off [burnin] [lowbit]}
 * drives both APIs consistently.
 */
public class AmbientManager {
  public static final String EXTRA_BURN_IN_PROTECTION = "com.google.android.wearable.compat.extra.BURN_IN_PROTECTION";
  public static final String EXTRA_LOWBIT_AMBIENT = "com.google.android.wearable.compat.extra.LOWBIT_AMBIENT";

  public interface AmbientCallback {
    default void onEnterAmbient(Bundle ambientDetails) {}
    default void onUpdateAmbient() {}
    default void onExitAmbient() {}
    default void onAmbientOffloadInvalidated() {}
  }

  private record Registration(Executor executor, AmbientCallback callback) {}

  private static final AmbientManager INSTANCE = new AmbientManager();
  private static final List<Registration> LISTENERS = new ArrayList<>();
  private static volatile boolean ambient;
  private static volatile boolean burnInProtection;
  private static volatile boolean lowBitAmbient;

  private AmbientManager() {}

  public static AmbientManager getInstance() {
    return INSTANCE;
  }

  public boolean isAmbient() {
    return ambient;
  }

  public boolean isBurnInProtectionEnabled() {
    return burnInProtection;
  }

  public boolean isLowBitAmbientEnabled() {
    return lowBitAmbient;
  }

  public void setAmbientEnabled(Activity activity, boolean enabled) {
    // Tracked by ambient registration; no-op when no activity callback is bound.
  }

  public void registerAmbientCallback(Executor executor, AmbientCallback callback) {
    if (callback == null) return;
    Executor exec = executor != null ? executor : r -> new Handler(Looper.getMainLooper()).post(r);
    synchronized (LISTENERS) {
      LISTENERS.removeIf(reg -> reg.callback == callback);
      LISTENERS.add(new Registration(exec, callback));
    }
    if (ambient) {
      Bundle details = ambientDetails();
      exec.execute(() -> callback.onEnterAmbient(details));
    }
  }

  public void unregisterAmbientCallback(AmbientCallback callback) {
    if (callback == null) return;
    synchronized (LISTENERS) {
      LISTENERS.removeIf(reg -> reg.callback == callback);
    }
  }

  /** Dispatches ambient state transitions to all modern AmbientManager listeners. */
  public static boolean dispatchAmbient(boolean on, boolean burnIn, boolean lowBit) {
    ambient = on;
    burnInProtection = burnIn;
    lowBitAmbient = lowBit;
    List<Registration> snapshot;
    synchronized (LISTENERS) {
      snapshot = new ArrayList<>(LISTENERS);
    }
    if (snapshot.isEmpty()) return false;
    Bundle details = ambientDetails();
    for (Registration reg : snapshot) {
      reg.executor.execute(() -> {
        if (on) reg.callback.onEnterAmbient(new Bundle(details));
        else reg.callback.onExitAmbient();
      });
    }
    return true;
  }

  /** Triggers an ambient minute-tick update on all registered listeners while in ambient mode. */
  public static void dispatchUpdateAmbient() {
    if (!ambient) return;
    List<Registration> snapshot;
    synchronized (LISTENERS) {
      snapshot = new ArrayList<>(LISTENERS);
    }
    for (Registration reg : snapshot) {
      reg.executor.execute(reg.callback::onUpdateAmbient);
    }
  }

  public static void reset() {
    ambient = false;
    burnInProtection = false;
    lowBitAmbient = false;
    synchronized (LISTENERS) {
      LISTENERS.clear();
    }
  }

  private static Bundle ambientDetails() {
    Bundle b = new Bundle();
    b.putBoolean(EXTRA_BURN_IN_PROTECTION, burnInProtection);
    b.putBoolean(EXTRA_LOWBIT_AMBIENT, lowBitAmbient);
    return b;
  }
}
