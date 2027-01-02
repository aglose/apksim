package android.text.format;

import android.content.Context;
import java.util.Locale;

/** Sizes and addresses as text. */
public final class Formatter {
  public Formatter() {}

  public static String formatFileSize(Context context, long bytes) { return size(context, bytes, false); }
  public static String formatShortFileSize(Context context, long bytes) { return size(context, bytes, true); }

  private static String size(Context context, long bytes, boolean brief) {
    if (context == null) return "";
    float value = Math.abs((float) bytes);
    int unit = 0;
    while (value > 900 && unit < 5) { value /= 1000; unit++; }
    int digits = unit == 0 || value >= 100 ? 0 : value < 1 ? 2 : value < 10 ? brief ? 1 : 2 : brief ? 0 : 2;
    Locale locale = context.getResources().getConfiguration().getLocales().get(0);
    return String.format(locale, "%s%." + digits + "f %s", bytes < 0 ? "-" : "", value, new String[]{"B", "kB", "MB", "GB", "TB", "PB"}[unit]);
  }

  @Deprecated public static String formatIpAddress(int ip) { return (ip & 255) + "." + (ip >> 8 & 255) + "." + (ip >> 16 & 255) + "." + (ip >>> 24); }
}
