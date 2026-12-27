package com.google.wear;

import android.content.Context;
import android.content.pm.PackageManager;
import com.google.wear.services.ambient.AmbientManager;
import com.google.wear.services.complications.ComplicationsManager;
import com.google.wear.services.tiles.TilesManager;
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
    if (type == ComplicationsManager.class) return type.cast(ComplicationsManager.INSTANCE);
    if (type == TilesManager.class) return type.cast(TilesManager.INSTANCE);
    return null;
  }

  public static <T> T getWearManager(Class<T> type) {
    return getWearManager(RuntimeEnvironment.getApplication(), type);
  }
}
