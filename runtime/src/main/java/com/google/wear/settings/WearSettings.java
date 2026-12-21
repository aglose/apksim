package com.google.wear.settings;

import android.content.ContentResolver;
import android.provider.Settings;

/** Stand-in for {@code com.google.wear.settings.WearSettings} constants and helpers. */
public final class WearSettings {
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

  public static int getInt(ContentResolver resolver, String name, int def) {
    int g = Settings.Global.getInt(resolver, name, Integer.MIN_VALUE);
    if (g != Integer.MIN_VALUE) return g;
    return Settings.Secure.getInt(resolver, name, def);
  }

  public static String getString(ContentResolver resolver, String name) {
    String g = Settings.Global.getString(resolver, name);
    return g != null ? g : Settings.Secure.getString(resolver, name);
  }
}
