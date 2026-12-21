package com.google.wear.services.ambient;

import android.app.Activity;
import android.content.Context;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;

/**
 * Stand-in for {@code com.google.wear.services.ambient.AmbientManager} (Wear SDK API 34–37).
 *
 * <p>Supports both the real {@code createController(Context, AmbientOptions)} API used by Wear
 * Compose ({@code rememberAmbientModeManager()}) and DWF runtimes, as well as the simplified
 * {@link #registerAmbientCallback} API, unified with legacy {@code WearableActivityController}.
 */
public final class AmbientManager {
  public static final String EXTRA_BURN_IN_PROTECTION = "com.google.android.wearable.compat.extra.BURN_IN_PROTECTION";
  public static final String EXTRA_LOWBIT_AMBIENT = "com.google.android.wearable.compat.extra.LOWBIT_AMBIENT";

  public static final AmbientManager INSTANCE = new AmbientManager();

  /** Real wear-sdk component listener used by Wear Compose and DWF runtimes. */
  public interface AmbientComponentListener {
    void onEnterAmbient(ConfigurationDetails details, boolean isAmbientOffloadEnabled);
    void onExitAmbient();
    void onUpdateAmbient();
  }

  /** Real wear-sdk transition listener. */
  public interface AmbientTransitionListener {}

  /** Real wear-sdk display ambient constraints. */
  public interface ConfigurationDetails {
    boolean isBurnInProtectionEnabled();
    boolean isLowBitDepthEnabled();
  }

  /** Simplified callback interface. */
  public interface AmbientCallback {
    default void onEnterAmbient(Bundle ambientDetails) {}
    default void onUpdateAmbient() {}
    default void onExitAmbient() {}
    default void onAmbientOffloadInvalidated() {}
  }

  /** One component's registration from {@link #createController}. */
  public static final class Controller {
    private final Context context;
    private final AmbientOptions options;
    private boolean inAmbient;

    Controller(Context context, AmbientOptions options) {
      this.context = context;
      this.options = options;
    }

    public boolean isAmbient() {
      return inAmbient;
    }

    public void destroy() {
      synchronized (CONTROLLERS) {
        CONTROLLERS.remove(this);
      }
    }

    void dispatch(boolean on, boolean burnIn, boolean lowBit) {
      if (options == null || options.listener == null) return;
      if (options.registry != null && !options.registry.resumed) return;
      inAmbient = on;
      if (on) {
        options.listener.onEnterAmbient(
            new ConfigurationDetails() {
              @Override public boolean isBurnInProtectionEnabled() { return burnIn; }
              @Override public boolean isLowBitDepthEnabled() { return lowBit; }
            },
            false);
      } else {
        options.listener.onExitAmbient();
      }
    }

    void update() {
      if (inAmbient && options != null && options.listener != null) {
        options.listener.onUpdateAmbient();
      }
    }
  }

  private record Registration(Executor executor, AmbientCallback callback) {}

  private static final List<Controller> CONTROLLERS = new ArrayList<>();
  private static final List<Registration> LISTENERS = new ArrayList<>();
  private static volatile boolean ambient;
  private static volatile boolean burnInProtection;
  private static volatile boolean lowBitAmbient;

  private AmbientManager() {}

  public static AmbientManager getInstance() {
    return INSTANCE;
  }

  /** Real wear-sdk controller factory used by Wear Compose {@code rememberAmbientModeManager()}. */
  public Controller createController(Context context, AmbientOptions options) {
    Controller c = new Controller(context, options);
    if (options != null && options.watchFace == null) {
      synchronized (CONTROLLERS) {
        CONTROLLERS.add(c);
      }
      if (ambient) {
        c.dispatch(true, burnInProtection, lowBitAmbient);
      }
    }
    return c;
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

  public void setAmbientEnabled(Activity activity, boolean enabled) {}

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

  /** Dispatches ambient state transitions to all controllers and callback listeners. */
  public static boolean dispatchAmbient(boolean on, boolean burnIn, boolean lowBit) {
    ambient = on;
    burnInProtection = burnIn;
    lowBitAmbient = lowBit;
    List<Controller> ctrlSnap;
    synchronized (CONTROLLERS) {
      ctrlSnap = new ArrayList<>(CONTROLLERS);
    }
    List<Registration> cbSnap;
    synchronized (LISTENERS) {
      cbSnap = new ArrayList<>(LISTENERS);
    }
    boolean told = false;
    Handler main = new Handler(Looper.getMainLooper());
    for (Controller c : ctrlSnap) {
      told = true;
      Runnable r = () -> c.dispatch(on, burnIn, lowBit);
      if (Looper.myLooper() == Looper.getMainLooper()) r.run();
      else main.post(r);
    }
    Bundle details = ambientDetails();
    for (Registration reg : cbSnap) {
      told = true;
      reg.executor.execute(() -> {
        if (on) reg.callback.onEnterAmbient(new Bundle(details));
        else reg.callback.onExitAmbient();
      });
    }
    return told;
  }

  public static void dispatchUpdateAmbient() {
    if (!ambient) return;
    List<Controller> ctrlSnap;
    synchronized (CONTROLLERS) {
      ctrlSnap = new ArrayList<>(CONTROLLERS);
    }
    for (Controller c : ctrlSnap) c.update();
    List<Registration> cbSnap;
    synchronized (LISTENERS) {
      cbSnap = new ArrayList<>(LISTENERS);
    }
    for (Registration reg : cbSnap) {
      reg.executor.execute(reg.callback::onUpdateAmbient);
    }
  }

  public static void reset() {
    ambient = false;
    burnInProtection = false;
    lowBitAmbient = false;
    synchronized (CONTROLLERS) {
      CONTROLLERS.clear();
    }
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
