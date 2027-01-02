package android.icu.util;

import java.io.Serializable;
import java.util.Date;
import java.util.GregorianCalendar;
import java.util.Locale;

/** ICU's calendar. This one is Gregorian, whatever the locale asks for by keyword, and says so in getType. */
public class Calendar implements Serializable, Cloneable, Comparable<Calendar> {
  public static final int AM = 0;
  public static final int AM_PM = 9;
  public static final int APRIL = 3;
  public static final int AUGUST = 7;
  public static final int DATE = 5;
  public static final int DAY_OF_MONTH = 5;
  public static final int DAY_OF_WEEK = 7;
  public static final int DAY_OF_WEEK_IN_MONTH = 8;
  public static final int DAY_OF_YEAR = 6;
  public static final int DECEMBER = 11;
  public static final int DOW_LOCAL = 18;
  public static final int DST_OFFSET = 16;
  public static final int ERA = 0;
  public static final int EXTENDED_YEAR = 19;
  public static final int FEBRUARY = 1;
  public static final int FRIDAY = 6;
  public static final int HOUR = 10;
  public static final int HOUR_OF_DAY = 11;
  public static final int IS_LEAP_MONTH = 22;
  public static final int JANUARY = 0;
  public static final int JULIAN_DAY = 20;
  public static final int JULY = 6;
  public static final int JUNE = 5;
  public static final int MARCH = 2;
  public static final int MAY = 4;
  public static final int MILLISECOND = 14;
  public static final int MILLISECONDS_IN_DAY = 21;
  public static final int MINUTE = 12;
  public static final int MONDAY = 2;
  public static final int MONTH = 2;
  public static final int NOVEMBER = 10;
  public static final int OCTOBER = 9;
  public static final int ORDINAL_MONTH = 23;
  public static final int PM = 1;
  public static final int SATURDAY = 7;
  public static final int SECOND = 13;
  public static final int SEPTEMBER = 8;
  public static final int SUNDAY = 1;
  public static final int THURSDAY = 5;
  public static final int TUESDAY = 3;
  public static final int UNDECIMBER = 12;
  public static final int WALLTIME_FIRST = 1;
  public static final int WALLTIME_LAST = 0;
  public static final int WALLTIME_NEXT_VALID = 2;
  public static final int WEDNESDAY = 4;
  public static final int WEEK_OF_MONTH = 4;
  public static final int WEEK_OF_YEAR = 3;
  public static final int YEAR = 1;
  public static final int YEAR_WOY = 17;
  public static final int ZONE_OFFSET = 15;

  private java.util.Calendar at;
  private TimeZone zone;
  private final ULocale locale;
  protected Calendar() { this(TimeZone.getDefault(), ULocale.getDefault()); }
  protected Calendar(TimeZone zone, Locale locale) { this(zone, ULocale.forLocale(locale)); }
  protected Calendar(TimeZone zone, ULocale locale) {
    String kind = locale.getUnicodeLocaleType("ca");
    if (kind != null && !kind.equals("gregory") && !kind.equals("iso8601")) throw new UnsupportedOperationException("android.icu.util.Calendar " + kind);
    this.zone = zone;
    this.locale = locale;
    at = new GregorianCalendar(TimeZone.plain(zone), locale.toLocale());
  }
  public static Calendar getInstance() { return new Calendar(); }
  public static Calendar getInstance(TimeZone zone) { return new Calendar(zone, ULocale.getDefault()); }
  public static Calendar getInstance(Locale locale) { return new Calendar(TimeZone.getDefault(), locale); }
  public static Calendar getInstance(ULocale locale) { return new Calendar(TimeZone.getDefault(), locale); }
  public static Calendar getInstance(TimeZone zone, Locale locale) { return new Calendar(zone, locale); }
  public static Calendar getInstance(TimeZone zone, ULocale locale) { return new Calendar(zone, locale); }
  public static final String[] getKeywordValuesForLocale(String key, ULocale locale, boolean commonlyUsed) { return new String[]{"gregorian"}; }

  // Fields after DST_OFFSET are ICU's own.
  private int own(int field) { if (field > DST_OFFSET) throw new UnsupportedOperationException("android.icu.util.Calendar field " + field); return field; }
  public String getType() { return "gregorian"; }
  public final Date getTime() { return at.getTime(); }
  public final void setTime(Date date) { at.setTime(date); }
  public long getTimeInMillis() { return at.getTimeInMillis(); }
  public void setTimeInMillis(long millis) { at.setTimeInMillis(millis); }
  public final int get(int field) { return at.get(own(field)); }
  public final void set(int field, int value) { at.set(own(field), value); }
  public final void set(int year, int month, int date) { at.set(year, month, date); }
  public final void set(int year, int month, int date, int hour, int minute) { at.set(year, month, date, hour, minute); }
  public final void set(int year, int month, int date, int hour, int minute, int second) { at.set(year, month, date, hour, minute, second); }
  public void add(int field, int amount) { at.add(own(field), amount); }
  public void roll(int field, int amount) { at.roll(own(field), amount); }
  public final void roll(int field, boolean up) { at.roll(own(field), up); }
  public final void clear() { at.clear(); }
  public final void clear(int field) { at.clear(own(field)); }
  public final boolean isSet(int field) { return at.isSet(own(field)); }
  public TimeZone getTimeZone() { return zone; }
  public void setTimeZone(TimeZone zone) { this.zone = zone; at.setTimeZone(TimeZone.plain(zone)); }
  public int getFirstDayOfWeek() { return at.getFirstDayOfWeek(); }
  public void setFirstDayOfWeek(int day) { at.setFirstDayOfWeek(day); }
  public int getMinimalDaysInFirstWeek() { return at.getMinimalDaysInFirstWeek(); }
  public void setMinimalDaysInFirstWeek(int days) { at.setMinimalDaysInFirstWeek(days); }
  public boolean isLenient() { return at.isLenient(); }
  public void setLenient(boolean lenient) { at.setLenient(lenient); }
  public int getActualMaximum(int field) { return at.getActualMaximum(own(field)); }
  public int getActualMinimum(int field) { return at.getActualMinimum(own(field)); }
  public final int getMaximum(int field) { return at.getMaximum(own(field)); }
  public final int getMinimum(int field) { return at.getMinimum(own(field)); }
  public boolean before(Object other) { return other instanceof Calendar && compareTo((Calendar) other) < 0; }
  public boolean after(Object other) { return other instanceof Calendar && compareTo((Calendar) other) > 0; }
  public boolean isWeekend() { int day = get(DAY_OF_WEEK); return day == SATURDAY || day == SUNDAY; }
  public int fieldDifference(Date until, int field) {
    int step = until.getTime() < getTimeInMillis() ? -1 : 1, n = 0;
    while (true) {
      java.util.Calendar next = (java.util.Calendar) at.clone();
      next.add(own(field), step);
      if (step > 0 ? next.getTimeInMillis() > until.getTime() : next.getTimeInMillis() < until.getTime()) return n;
      at = next;
      n += step;
    }
  }
  @Override public int compareTo(Calendar other) { return Long.compare(getTimeInMillis(), other.getTimeInMillis()); }
  @Override public boolean equals(Object o) { return o instanceof Calendar && at.equals(((Calendar) o).at); }
  @Override public int hashCode() { return at.hashCode(); }
  @Override public Object clone() {
    Calendar c = new Calendar(zone, locale);
    c.at = (java.util.Calendar) at.clone();
    return c;
  }
}
