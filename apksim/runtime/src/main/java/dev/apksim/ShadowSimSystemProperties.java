package dev.apksim;

import android.os.SystemProperties;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowSystemProperties;

/**
 * Matches device behavior for numeric system properties: non-numeric values return the default instead of throwing
 * {@link NumberFormatException} (Robolectric's {@code ShadowSystemProperties} parses them unguarded).
 */
@Implements(value = SystemProperties.class, isInAndroidSdk = false)
public class ShadowSimSystemProperties extends ShadowSystemProperties {
  @Implementation
  protected static int native_get_int(String key, int def) {
    try {
      return ShadowSystemProperties.native_get_int(key, def);
    } catch (NumberFormatException e) {
      return def;
    }
  }

  @Implementation
  protected static long native_get_long(String key, long def) {
    try {
      return ShadowSystemProperties.native_get_long(key, def);
    } catch (NumberFormatException e) {
      return def;
    }
  }
}
