package com.google.wear.settings;

import android.content.ContentResolver;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.provider.Settings;
import com.google.wear.Sdk;

/**
 * Stand-in for {@code com.google.wear.settings.WearSettings} (API 34–37), including
 * {@link #isStatusBarEnabled}, {@link #isDynamicColorThemingEnabled}, and
 * {@link #isWristDetectionAutoLockingEnabled} queried by Wear Compose Material 3 1.8+.
 */
public final class WearSettings {
  private static final String METADATA_GLOBAL_STATUS_BAR = "com.google.wear.ENABLE_GLOBAL_STATUS_BAR";
  private static final int MIN_TARGET_SDK_STATUS_BAR = 35;

  private WearSettings() {}

  public static final String AMBIENT_ENABLED = "ambient_enabled";
  public static final String AMBIENT_TILT_TO_WAKE = "ambient_tilt_to_wake";
  public static final String AMBIENT_TOUCH_TO_WAKE = "ambient_touch_to_wake";
  public static final String BURN_IN_PROTECTION = "burn_in_protection";
  public static final String OBTAIN_PAIRED_DEVICE_LOCATION = "obtain_paired_device_location";
  public static final String WEAR_OS_VERSION_STRING = "wear_os_version_string";
  public static final String WET_MODE_ON = "wet_mode_on";
  public static final String BEDTIME_MODE = "bedtime_mode";
  public static final String THEATER_MODE_ON = "theater_mode_on";

  public static boolean isStatusBarEnabled(Context context) {
    if (context == null) return false;
    if (!Boolean.getBoolean(Sdk.GLOBAL_STATUS_BAR_PROPERTY)) return false;
    if (!Sdk.isApiVersionAtLeast(Sdk.VERSION_CODES.WEAR_CINNAMON_BUN_2)) return false;
    ApplicationInfo ai = readApplicationInfo(context);
    if (ai == null || ai.targetSdkVersion < MIN_TARGET_SDK_STATUS_BAR) return false;
    Bundle meta = ai.metaData;
    return meta != null && meta.getBoolean(METADATA_GLOBAL_STATUS_BAR, false);
  }

  public static boolean isDynamicColorThemingEnabled(Context context) {
    return !"false".equalsIgnoreCase(System.getProperty("apksim.wear.dynamicColor", "true").trim());
  }

  public static boolean isWristDetectionAutoLockingEnabled(Context context) {
    return false;
  }

  public static int getInt(ContentResolver resolver, String name, int def) {
    int g = Settings.Global.getInt(resolver, name, Integer.MIN_VALUE);
    if (g != Integer.MIN_VALUE) return g;
    return Settings.Secure.getInt(resolver, name, def);
  }

  public static String getString(ContentResolver resolver, String name) {
    String g = Settings.Global.getString(resolver, name);
    return g != null ? g : Settings.Secure.getString(resolver, name);
  }

  private static ApplicationInfo readApplicationInfo(Context context) {
    ApplicationInfo direct = null;
    try {
      direct = context.getApplicationInfo();
    } catch (RuntimeException ignored) {
    }
    if (direct != null && direct.metaData != null) return direct;
    try {
      PackageManager pm = context.getPackageManager();
      if (pm != null && context.getPackageName() != null) {
        ApplicationInfo loaded = pm.getApplicationInfo(context.getPackageName(), PackageManager.GET_META_DATA);
        if (loaded != null) return loaded;
      }
    } catch (PackageManager.NameNotFoundException | RuntimeException ignored) {
    }
    return direct;
  }
}
