package com.google.wear.services.ambient;

import android.content.Context;
import android.os.Bundle;
import com.google.android.wearable.compat.WearableActivityController;
import com.google.wear.services.ambient.AmbientComponentState.ActivityStateRegistry;

/** Activity callbacks for wear-sdk. The shared library owns ambient state, lifecycle filtering and minute ticks. */
public final class AmbientManager {
  public static final AmbientManager INSTANCE = new AmbientManager();

  private AmbientManager() {}

  public Controller createController(Context context, AmbientOptions options) {
    return new Controller(options);
  }

  public interface AmbientComponentListener {
    default void onEnterAmbient(ConfigurationDetails details, boolean transitionComplete) {}
    default void onExitAmbient() {}
    default void onUpdateAmbient() {}
  }

  /** Transitions are immediate. Only the listener type is needed by makeActivityOptions. */
  public interface AmbientTransitionListener {}

  public interface ConfigurationDetails {
    boolean isBurnInProtectionEnabled();
    boolean isLowBitDepthEnabled();
  }

  private record Details(boolean isBurnInProtectionEnabled, boolean isLowBitDepthEnabled)
      implements ConfigurationDetails {}

  public static final class Controller {
    private final ActivityStateRegistry registry;
    private final WearableActivityController delegate;

    private Controller(AmbientOptions options) {
      registry = options.registry;
      AmbientComponentListener listener = options.listener;
      delegate = new WearableActivityController("wear-sdk", options.activity, new WearableActivityController.AmbientCallback() {
        @Override public void onEnterAmbient(Bundle extras) {
          if (listener != null) listener.onEnterAmbient(new Details(
              extras.getBoolean(WearableActivityController.EXTRA_BURN_IN_PROTECTION),
              extras.getBoolean(WearableActivityController.EXTRA_LOWBIT_AMBIENT)), false);
        }

        @Override public void onExitAmbient() {
          if (listener != null) listener.onExitAmbient();
        }

        @Override public void onUpdateAmbient() {
          if (listener != null) listener.onUpdateAmbient();
        }
      });
      delegate.onCreate();
      delegate.setAmbientEnabled();
      if (registry != null) registry.controllers.add(delegate);
      if (registry == null || registry.resumed) delegate.onResume();
    }

    public boolean isComponentInAmbient() { return delegate.isAmbient(); }
    public boolean isSystemInAmbient() { return WearableActivityController.ambient(); }

    public void destroy() {
      if (registry != null) registry.controllers.remove(delegate);
      delegate.onDestroy();
    }
  }
}
