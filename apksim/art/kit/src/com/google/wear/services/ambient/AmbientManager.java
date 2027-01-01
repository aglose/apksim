package com.google.wear.services.ambient;

import android.content.Context;
import android.os.Bundle;
import com.google.android.wearable.compat.WearableActivityController;

/** The callbacks of activities and watch faces for wear-sdk. */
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

  public interface AmbientTransitionListener {}

  public interface ConfigurationDetails {
    boolean isBurnInProtectionEnabled();
    boolean isLowBitDepthEnabled();
  }

  private static final class Details implements ConfigurationDetails {
    private final boolean burnIn;
    private final boolean lowBit;

    Details(boolean burnIn, boolean lowBit) {
      this.burnIn = burnIn;
      this.lowBit = lowBit;
    }

    @Override public boolean isBurnInProtectionEnabled() { return burnIn; }
    @Override public boolean isLowBitDepthEnabled() { return lowBit; }
  }

  public static final class Controller {
    private final AmbientComponentState.Registry registry;
    private final WearableActivityController delegate;

    private Controller(AmbientOptions options) {
      registry = options.registry;
      final AmbientComponentListener listener = options.listener;
      delegate = new WearableActivityController("wear-sdk", options.activity, new WearableActivityController.AmbientCallback() {
        @Override public void onEnterAmbient(Bundle extras) {
          if (listener != null) listener.onEnterAmbient(new Details(
              extras.getBoolean(WearableActivityController.EXTRA_BURN_IN_PROTECTION),
              extras.getBoolean(WearableActivityController.EXTRA_LOWBIT_AMBIENT)), true);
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
