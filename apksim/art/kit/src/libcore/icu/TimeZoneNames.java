package libcore.icu;

import android.icu.text.TimeZoneNames.NameType;
import android.util.LruCache;
import java.util.Arrays;
import java.util.Locale;
import java.util.TimeZone;

/** The table older date formatters read by reflection, ordered for getDisplayName's binary search. */
public final class TimeZoneNames {
  private TimeZoneNames() {}

  private static final NameType[] COLUMNS = {
      NameType.LONG_STANDARD, NameType.SHORT_STANDARD, NameType.LONG_DAYLIGHT, NameType.SHORT_DAYLIGHT
  };
  private static final LruCache<Locale, String[][]> CACHE = new LruCache<>(5) {
    @Override protected String[][] create(Locale locale) {
      String[] ids = TimeZone.getAvailableIDs();
      Arrays.sort(ids);
      String[][] rows = new String[ids.length][];
      android.icu.text.TimeZoneNames names = android.icu.text.TimeZoneNames.getInstance(locale);
      long now = System.currentTimeMillis();
      for (int i = 0; i < ids.length; i++) {
        String id = ids[i];
        String canonical = android.icu.util.TimeZone.getCanonicalID(id);
        String[] row = rows[i] = new String[5];
        row[0] = id;
        for (int c = 0; c < COLUMNS.length; c++) {
          String name = names.getDisplayName(canonical == null ? id : canonical, COLUMNS[c], now);
          row[c + 1] = name == null || name.startsWith("GMT") ? offset(TimeZone.getTimeZone(id), c >= 2) : name;
        }
      }
      return rows;
    }
  };

  private static String offset(TimeZone zone, boolean daylight) {
    int minutes = (zone.getRawOffset() + (daylight ? zone.getDSTSavings() : 0)) / 60000;
    int size = Math.abs(minutes);
    return new StringBuilder("GMT").append(minutes < 0 ? '-' : '+')
        .append(size / 600).append(size / 60 % 10).append(':').append(size % 60 / 10).append(size % 10).toString();
  }

  public static String[][] getZoneStrings(Locale locale) {
    return CACHE.get(locale == null ? Locale.getDefault() : locale);
  }

  public static String getDisplayName(String[][] rows, String id, boolean daylight, int style) {
    int low = 0, high = rows.length - 1;
    while (low <= high) {
      int mid = (low + high) >>> 1;
      int cmp = rows[mid][0].compareTo(id);
      if (cmp == 0) return rows[mid][(daylight ? 3 : 1) + (style == TimeZone.SHORT ? 1 : 0)];
      if (cmp < 0) low = mid + 1;
      else high = mid - 1;
    }
    return null;
  }
}
