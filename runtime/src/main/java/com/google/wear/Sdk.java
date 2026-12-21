package com.google.wear;

import android.content.Context;
import com.google.wear.services.ambient.AmbientManager;
import com.google.wear.services.complications.ComplicationsManager;
import com.google.wear.services.remoteinteractions.RemoteInteractionsManager;
import com.google.wear.services.watchfaces.watchfacepush.WatchFacePushManager;

/**
 * Stand-in for the Wear OS platform shared library {@code com.google.wear.Sdk} (API 34+).
 * Loaded strictly on demand when a Wear app references it.
 */
public final class Sdk {
  private Sdk() {}

  public static final class VERSION {
    private VERSION() {}

    /** Current Wear SDK API version reported by apksim (Wear OS 5 / API 35). */
    public static final int WEAR_SDK_INT = VERSION_CODES.WEAR_VANILLA_ICE_CREAM;
  }

  public static final class VERSION_CODES {
    private VERSION_CODES() {}

    public static final int WEAR_TIRAMISU = 33;
    public static final int WEAR_UPSIDE_DOWN_CAKE = 34;
    public static final int WEAR_VANILLA_ICE_CREAM = 35;
    public static final int WEAR_BAKLAVA = 36;
  }

  public static boolean isApiVersionAtLeast(int apiVersion) {
    return VERSION.WEAR_SDK_INT >= apiVersion;
  }

  @SuppressWarnings("unchecked")
  public static <T> T getWearManager(Context context, Class<T> managerClass) {
    if (managerClass == null) throw new NullPointerException("managerClass == null");
    if (managerClass == AmbientManager.class) {
      return (T) AmbientManager.getInstance();
    }
    if (managerClass == RemoteInteractionsManager.class) {
      return (T) RemoteInteractionsManager.getInstance();
    }
    if (managerClass == ComplicationsManager.class) {
      return (T) ComplicationsManager.getInstance();
    }
    if (managerClass == WatchFacePushManager.class) {
      return (T) WatchFacePushManager.getInstance();
    }
    return null;
  }
}
