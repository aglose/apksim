package dev.apksim;

import android.icu.text.TimeZoneNames;
import android.icu.text.TimeZoneNames.NameType;
import android.icu.util.ULocale;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/**
 * libcore.icu.TimeZoneNames.getZoneStrings (hidden API, a table older code reads by reflection): the rows its cache makes
 * for a locale. The framework asks a native method of a class Robolectric does not instrument, so there is nothing to
 * answer it with, and then java.util.TimeZone.createGmtOffsetString, which the JDK's TimeZone lacks. Here ICU's Java names,
 * asked as that native asks ICU's C ones (com_android_icu_text_TimeZoneNamesNative.cpp).
 */
@Implements(className = "libcore.icu.TimeZoneNames$ZoneStringsCache", isInAndroidSdk = false)
public class ShadowSimZoneStrings {
  private static final NameType[] COLUMNS =
      {NameType.LONG_STANDARD, NameType.SHORT_STANDARD, NameType.LONG_DAYLIGHT, NameType.SHORT_DAYLIGHT};

  /** A row per zone: its id, then a name per column. */
  @Implementation
  protected String[][] create(Locale locale) {
    // Sorted, as a device's TimeZone lists them and the JDK's does not: TimeZoneNames.getDisplayName searches the rows.
    String[] ids = TimeZone.getAvailableIDs();
    Arrays.sort(ids);
    TimeZoneNames names = TimeZoneNames.getInstance(ULocale.forLanguageTag(locale.toLanguageTag()));
    long now = SimClock.currentTimeMillis();
    Map<String, String> shared = new HashMap<>();  // most zones share their names with others
    String[][] rows = new String[ids.length][];
    for (int i = 0; i < ids.length; i++) {
      String[] row = rows[i] = new String[] {ids[i], null, null, null, null};
      String known = android.icu.util.TimeZone.getCanonicalID(ids[i]);
      for (int c = 0; c < COLUMNS.length; c++) {
        String name = names.getDisplayName(known == null ? ids[i] : known, COLUMNS[c], now);
        // ICU's own "GMT" names are not used, "for backwards compatibility".
        if (name == null || name.startsWith("GMT")) name = offset(TimeZone.getTimeZone(ids[i]), c >= 2);
        row[c + 1] = shared.computeIfAbsent(name, n -> n);
      }
    }
    return rows;
  }

  /** libcore's TimeZone.createGmtOffsetString: GMT+05:30, for a zone without a name. */
  private static String offset(TimeZone zone, boolean daylight) {
    int minutes = (zone.getRawOffset() + (daylight ? zone.getDSTSavings() : 0)) / 60000;
    int size = Math.abs(minutes);
    return new StringBuilder("GMT").append(minutes < 0 ? '-' : '+')
        .append(size / 600).append(size / 60 % 10).append(':').append(size % 60 / 10).append(size % 10).toString();
  }
}
