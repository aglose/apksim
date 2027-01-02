package com.google.wear;

import android.content.Context;
import android.content.pm.PackageManager;
import com.google.wear.services.ambient.AmbientManager;
import com.google.wear.services.complications.ComplicationsManager;
import com.google.wear.services.tiles.TilesManager;
import dev.apksim.WearManagers;
import org.robolectric.RuntimeEnvironment;

/** The parts of the optional wear-sdk library for ambient mode, complication updates and installed tiles and widgets. */
public final class Sdk {
  private Sdk() {}

  public static final class VERSION {
    private VERSION() {}
    // Do not advertise unrelated version-gated platform services.
    public static final int WEAR_SDK_INT = 0;
    public static final int RELEASE = 0;

    public static boolean isIncrementalRelease() {
      return false;
    }
  }

  public static final class VERSION_CODES {
    private VERSION_CODES() {}
    // Read as arguments of isApiVersionAtLeast, which is false for each.
    public static final WearApiVersion WEAR_TIRAMISU_1 = new WearApiVersion();
    public static final WearApiVersion WEAR_TIRAMISU_2 = new WearApiVersion();
    public static final WearApiVersion WEAR_TIRAMISU_3 = new WearApiVersion();
    public static final WearApiVersion WEAR_TIRAMISU_4 = new WearApiVersion();
    public static final WearApiVersion WEAR_UDC_1 = new WearApiVersion();
    public static final WearApiVersion WEAR_VIC_1 = new WearApiVersion();
    public static final WearApiVersion WEAR_BAKLAVA_0 = new WearApiVersion();
    public static final WearApiVersion WEAR_BAKLAVA_1 = new WearApiVersion();
    public static final WearApiVersion WEAR_CINNAMON_BUN_0 = new WearApiVersion();
    public static final WearApiVersion WEAR_CINNAMON_BUN_1 = new WearApiVersion();
    public static final WearApiVersion WEAR_CINNAMON_BUN_2 = new WearApiVersion();

    public static WearApiVersion lookup(String requiredVersion) {
      return null;
    }
  }

  public static boolean isApiVersionAtLeast(WearApiVersion requiredVersion) {
    return false;
  }

  public static boolean hasApiFeature(String apiFeature) {
    return false;
  }

  public static <T> T getWearManager(Context context, Class<T> type) {
    if (!context.getPackageManager().hasSystemFeature(PackageManager.FEATURE_WATCH)) return null;
    if (type == AmbientManager.class) return type.cast(AmbientManager.INSTANCE);
    if (type == ComplicationsManager.class) return type.cast(new ComplicationsManager());
    if (type == TilesManager.class) return type.cast(TilesManager.INSTANCE);
    return WearManagers.get(context, type);
  }

  public static <T> T getWearManager(Class<T> type) {
    return getWearManager(RuntimeEnvironment.getApplication(), type);
  }
}
