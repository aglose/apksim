package com.google.wear;

import android.content.Context;
import android.os.Build;
import com.google.wear.services.ambient.AmbientManager;
import com.google.wear.services.complications.ComplicationsManager;
import com.google.wear.services.remoteinteractions.RemoteInteractionsManager;
import com.google.wear.services.watchfaces.watchfacepush.WatchFacePushManager;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Stand-in for the Wear OS platform shared library {@code com.google.wear.Sdk} ({@code wear-sdk})
 * matching API 34–37 ({@code WEAR_CINNAMON_BUN_1} / {@code WEAR_CINNAMON_BUN_2}).
 * Loaded strictly on demand when a Wear app references it.
 */
public final class Sdk {
  public static final String GLOBAL_STATUS_BAR_PROPERTY = "apksim.wear.globalStatusBar";
  public static final String WEAR_API_VERSION_PROPERTY = "apksim.wear.apiVersion";

  private Sdk() {}

  public static final class VERSION {
    private VERSION() {}

    /** Not a compile-time constant so apps read it at run time (API 37 on apksim's SDK 37 runtime). */
    public static final int WEAR_SDK_INT =
        Integer.getInteger("apksim.wear.sdkInt", currentApiVersion().getPlatformApiLevel());

    /** Incremental Wear OS release within the current Android platform API level. */
    public static final int RELEASE = currentApiVersion().getIncrementalApiLevel();
  }

  public static final class VERSION_CODES {
    private VERSION_CODES() {}

    public static final WearApiVersion WEAR_TIRAMISU_1 = new WearApiVersion("WEAR_TIRAMISU_1", 33, 1);
    public static final WearApiVersion WEAR_TIRAMISU_2 = new WearApiVersion("WEAR_TIRAMISU_2", 33, 2);
    public static final WearApiVersion WEAR_TIRAMISU_3 = new WearApiVersion("WEAR_TIRAMISU_3", 33, 3);
    public static final WearApiVersion WEAR_TIRAMISU_4 = new WearApiVersion("WEAR_TIRAMISU_4", 33, 4);
    public static final WearApiVersion WEAR_UDC_1 = new WearApiVersion("WEAR_UDC_1", 34, 1);
    public static final WearApiVersion WEAR_VIC_1 = new WearApiVersion("WEAR_VIC_1", 35, 1);
    public static final WearApiVersion WEAR_BAKLAVA_0 = new WearApiVersion("WEAR_BAKLAVA_0", 36, 0);
    public static final WearApiVersion WEAR_BAKLAVA_1 = new WearApiVersion("WEAR_BAKLAVA_1", 36, 1);
    public static final WearApiVersion WEAR_CINNAMON_BUN_0 = new WearApiVersion("WEAR_CINNAMON_BUN_0", 37, 0);
    public static final WearApiVersion WEAR_CINNAMON_BUN_1 = new WearApiVersion("WEAR_CINNAMON_BUN_1", 37, 1);
    public static final WearApiVersion WEAR_CINNAMON_BUN_2 = new WearApiVersion("WEAR_CINNAMON_BUN_2", 37, 2);

    // Integer convenience aliases
    public static final int WEAR_TIRAMISU = 33;
    public static final int WEAR_UPSIDE_DOWN_CAKE = 34;
    public static final int WEAR_VANILLA_ICE_CREAM = 35;
    public static final int WEAR_BAKLAVA = 36;
    public static final int WEAR_CINNAMON_BUN = 37;

    private static final Map<String, WearApiVersion> BY_NAME;

    static {
      Map<String, WearApiVersion> map = new LinkedHashMap<>();
      WearApiVersion[] all = {
        WEAR_TIRAMISU_1, WEAR_TIRAMISU_2, WEAR_TIRAMISU_3, WEAR_TIRAMISU_4,
        WEAR_UDC_1, WEAR_VIC_1, WEAR_BAKLAVA_0, WEAR_BAKLAVA_1,
        WEAR_CINNAMON_BUN_0, WEAR_CINNAMON_BUN_1, WEAR_CINNAMON_BUN_2,
      };
      for (WearApiVersion v : all) map.put(v.getName(), v);
      BY_NAME = Collections.unmodifiableMap(map);
    }

    public static WearApiVersion lookup(String name) {
      return name == null ? null : BY_NAME.get(name);
    }
  }

  public static boolean isApiVersionAtLeast(WearApiVersion requiredVersion) {
    if (requiredVersion == null) return false;
    return currentApiVersion().compareTo(requiredVersion) >= 0;
  }

  public static boolean isApiVersionAtLeast(int apiVersion) {
    return VERSION.WEAR_SDK_INT >= apiVersion;
  }

  public static WearApiVersion currentApiVersion() {
    String explicit = System.getProperty(WEAR_API_VERSION_PROPERTY);
    if (explicit != null && !explicit.isBlank()) {
      WearApiVersion known = VERSION_CODES.lookup(explicit.trim());
      if (known != null) return known;
    }
    int sdkInt = Build.VERSION.SDK_INT;
    if (sdkInt >= 37) {
      return Boolean.getBoolean(GLOBAL_STATUS_BAR_PROPERTY)
          ? VERSION_CODES.WEAR_CINNAMON_BUN_2
          : VERSION_CODES.WEAR_CINNAMON_BUN_1;
    }
    if (sdkInt == 36) return VERSION_CODES.WEAR_BAKLAVA_1;
    if (sdkInt == 35) return VERSION_CODES.WEAR_VIC_1;
    if (sdkInt == 34) return VERSION_CODES.WEAR_UDC_1;
    return VERSION_CODES.WEAR_TIRAMISU_4;
  }

  @SuppressWarnings("unchecked")
  public static <T> T getWearManager(Context context, Class<T> managerClass) {
    if (managerClass == null) throw new NullPointerException("managerClass == null");
    if (managerClass == AmbientManager.class) {
      return (T) AmbientManager.getInstance();
    }
    if (managerClass == RemoteInteractionsManager.class) {
      return (T) RemoteInteractionsManager.forContext(context);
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
