package android.icu.text;

import android.icu.util.ULocale;
import java.io.Serializable;
import java.time.format.TextStyle;
import java.util.Locale;
import java.util.Objects;
import java.util.TimeZone;

/** Localized zone names from the JDK's CLDR data. The JDK supplies current names only. */
public abstract class TimeZoneNames implements Serializable {
  public enum NameType {
    LONG_GENERIC, LONG_STANDARD, LONG_DAYLIGHT, SHORT_GENERIC, SHORT_STANDARD, SHORT_DAYLIGHT, EXEMPLAR_LOCATION
  }

  private final Locale locale;
  private TimeZoneNames(Locale locale) { this.locale = Objects.requireNonNull(locale); }
  private static final class Names extends TimeZoneNames {
    Names(Locale locale) { super(locale); }
  }
  public static TimeZoneNames getInstance(Locale locale) { return new Names(locale); }
  public static TimeZoneNames getInstance(ULocale locale) { return getInstance(locale.toLocale()); }

  public final String getDisplayName(String id, NameType type, long date) {
    if (id == null || id.isEmpty()) return null;
    if (type == NameType.EXEMPLAR_LOCATION) return getExemplarLocationName(id);
    TimeZone zone = TimeZone.getTimeZone(id);
    if (zone.getID().equals("GMT") && !id.equals("GMT")) return null;
    if (type == NameType.LONG_GENERIC || type == NameType.SHORT_GENERIC)
      return zone.toZoneId().getDisplayName(type == NameType.LONG_GENERIC ? TextStyle.FULL : TextStyle.SHORT, locale);

    boolean daylight = type == NameType.LONG_DAYLIGHT || type == NameType.SHORT_DAYLIGHT;
    boolean brief = type == NameType.SHORT_STANDARD || type == NameType.SHORT_DAYLIGHT;
    // For a zone without seasonal changes the JDK can invent a daylight name from the city and reuse the
    // same abbreviation for both seasons. Leave those slots empty so libcore can supply its numeric offset.
    if (!zone.useDaylightTime() && (daylight || brief && zone.getRawOffset() != 0)
        && zone.getDisplayName(false, TimeZone.SHORT, locale).equals(zone.getDisplayName(true, TimeZone.SHORT, locale)))
      return null;
    String name = zone.getDisplayName(daylight, brief ? TimeZone.SHORT : TimeZone.LONG, locale);
    return name.startsWith("GMT+") || name.startsWith("GMT-") ? null : name;
  }

  public String getExemplarLocationName(String id) {
    if (id == null || id.startsWith("Etc/") || id.startsWith("SystemV/")) return null;
    int slash = id.lastIndexOf('/');
    return slash < 0 || slash == id.length() - 1 ? null : id.substring(slash + 1).replace('_', ' ');
  }
}
