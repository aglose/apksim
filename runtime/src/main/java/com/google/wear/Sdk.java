package com.google.wear;

import android.content.Context;
import android.content.pm.PackageManager;
import com.google.wear.services.ambient.AmbientManager;
import org.robolectric.RuntimeEnvironment;

/** The activity ambient part of the optional wear-sdk library. */
public final class Sdk {
  private Sdk() {}

  public static final class VERSION {
    private VERSION() {}
    // Do not advertise unrelated version-gated platform services.
    public static final int WEAR_SDK_INT = 0;
  }

  public static <T> T getWearManager(Context context, Class<T> type) {
    if (type != AmbientManager.class || !context.getPackageManager().hasSystemFeature(PackageManager.FEATURE_WATCH)) {
      return null;
    }
    return type.cast(AmbientManager.INSTANCE);
  }

  public static <T> T getWearManager(Class<T> type) {
    return getWearManager(RuntimeEnvironment.getApplication(), type);
  }
}
