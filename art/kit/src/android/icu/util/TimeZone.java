package android.icu.util;

import java.io.Serializable;
import java.util.*;

/** ICU's time zone, over the library's. */
public abstract class TimeZone implements Serializable, Cloneable {
  public static final int GENERIC_LOCATION = 7;
  public static final int LONG = 1;
  public static final int LONG_GENERIC = 3;
  public static final int LONG_GMT = 5;
  public static final int SHORT = 0;
  public static final int SHORT_COMMONLY_USED = 6;
  public static final int SHORT_GENERIC = 2;
  public static final int SHORT_GMT = 4;
  public static final int TIMEZONE_ICU = 0;
  public static final int TIMEZONE_JDK = 1;
  public static final String UNKNOWN_ZONE_ID = "Etc/Unknown";
  public static final TimeZone UNKNOWN_ZONE = new Zone(new SimpleTimeZone(0, "Etc/Unknown")), GMT_ZONE = new Zone(new SimpleTimeZone(0, "Etc/GMT"));

  private String id;
  public TimeZone() {}
  public static TimeZone getTimeZone(String id) {
    java.util.TimeZone z = java.util.TimeZone.getTimeZone(id);
    return z.getID().equals("GMT") && !id.equals("GMT") && !id.equals("Etc/GMT") ? UNKNOWN_ZONE : new Zone(z);
  }
  private static native String canonical(String id);
  public static String getCanonicalID(String id) { return getCanonicalID(id, null); }
  public static String getCanonicalID(String id, boolean[] system) {
    if (system != null) system[0] = false;
    if (id == null || id.isEmpty()) return null;
    if (id.equals(UNKNOWN_ZONE_ID)) return id;
    String known = canonical(id);
    if (known != null) {
      if (system != null) system[0] = true;
      return known;
    }
    String custom = java.util.TimeZone.getTimeZone(id).getID();
    return custom.equals("GMT") ? null : custom;
  }
  public static TimeZone getTimeZone(String id, int type) { return getTimeZone(id); }
  public static TimeZone getFrozenTimeZone(String id) { return getTimeZone(id); }
  public static TimeZone getDefault() { return new Zone(java.util.TimeZone.getDefault()); }
  public static String[] getAvailableIDs() { return java.util.TimeZone.getAvailableIDs(); }
  public static String[] getAvailableIDs(int offset) { return java.util.TimeZone.getAvailableIDs(offset); }

  /** The library's zone with the same rules. */
  public static java.util.TimeZone plain(TimeZone z) {
    if (z instanceof Zone) return (java.util.TimeZone) ((Zone) z).zone.clone();
    return new SimpleTimeZone(z.getRawOffset(), z.getID());
  }

  public String getID() { return id; }
  public void setID(String id) { this.id = id; }
  public abstract int getRawOffset();
  public abstract void setRawOffset(int offset);
  public abstract int getOffset(int era, int year, int month, int day, int dayOfWeek, int millis);
  public abstract boolean useDaylightTime();
  public abstract boolean inDaylightTime(Date date);
  public int getOffset(long date) { return getRawOffset() + (inDaylightTime(new Date(date)) ? getDSTSavings() : 0); }
  public boolean observesDaylightTime() { return useDaylightTime(); }
  public int getDSTSavings() { return useDaylightTime() ? 3600000 : 0; }
  public final String getDisplayName() { return getDisplayName(false, LONG, Locale.getDefault()); }
  public final String getDisplayName(Locale locale) { return getDisplayName(false, LONG, locale); }
  public final String getDisplayName(ULocale locale) { return getDisplayName(false, LONG, locale); }
  public final String getDisplayName(boolean daylight, int style) { return getDisplayName(daylight, style, Locale.getDefault()); }
  public String getDisplayName(boolean daylight, int style, ULocale locale) { return getDisplayName(daylight, style, locale.toLocale()); }
  public String getDisplayName(boolean daylight, int style, Locale locale) {
    if (style < SHORT || style > GENERIC_LOCATION) throw new IllegalArgumentException("Illegal style: " + style);
    return plain(this).getDisplayName(daylight, style == SHORT || style == SHORT_GENERIC || style == SHORT_COMMONLY_USED ? java.util.TimeZone.SHORT : java.util.TimeZone.LONG, locale);
  }
  public boolean hasSameRules(TimeZone other) { return other != null && plain(this).hasSameRules(plain(other)); }
  public boolean isFrozen() { return false; }
  public TimeZone cloneAsThawed() { return (TimeZone) clone(); }
  @Override public Object clone() { try { return super.clone(); } catch (CloneNotSupportedException impossible) { throw new IllegalStateException(impossible); } }
  @Override public boolean equals(Object o) { return o instanceof TimeZone && getID().equals(((TimeZone) o).getID()) && hasSameRules((TimeZone) o); }
  @Override public int hashCode() { return getID().hashCode(); }

  private static final class Zone extends TimeZone {
    final java.util.TimeZone zone;
    Zone(java.util.TimeZone zone) { this.zone = zone; setID(zone.getID()); }
    @Override public int getRawOffset() { return zone.getRawOffset(); }
    @Override public void setRawOffset(int offset) { zone.setRawOffset(offset); }
    @Override public int getOffset(int era, int year, int month, int day, int dayOfWeek, int millis) { return zone.getOffset(era, year, month, day, dayOfWeek, millis); }
    @Override public int getOffset(long date) { return zone.getOffset(date); }
    @Override public boolean useDaylightTime() { return zone.useDaylightTime(); }
    @Override public boolean inDaylightTime(Date date) { return zone.inDaylightTime(date); }
    @Override public int getDSTSavings() { return zone.getDSTSavings(); }
    @Override public String toString() { return zone.toString(); }
  }
}
