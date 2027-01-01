package android.text.format;

import java.time.DateTimeException;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.temporal.IsoFields;
import java.time.zone.ZoneOffsetTransition;
import java.time.zone.ZoneRules;
import java.util.List;
import java.util.Objects;
import java.util.TimeZone;

/** Android's mutable, second-resolution wall clock. The public fields can change between any two calls. */
@Deprecated
public class Time {
  public static final String TIMEZONE_UTC = "UTC";
  public static final int SUNDAY = 0, MONDAY = 1, TUESDAY = 2, WEDNESDAY = 3, THURSDAY = 4, FRIDAY = 5, SATURDAY = 6;
  public static final int SECOND = 1, MINUTE = 2, HOUR = 3, MONTH_DAY = 4, MONTH = 5, YEAR = 6, WEEK_DAY = 7, YEAR_DAY = 8, WEEK_NUM = 9;
  public static final int EPOCH_JULIAN_DAY = 2440588, MONDAY_BEFORE_JULIAN_EPOCH = EPOCH_JULIAN_DAY - 3;
  public boolean allDay;
  public int second, minute, hour, monthDay, month, year, weekDay, yearDay, isDst;
  public long gmtoff;
  public String timezone;

  public Time() { this(getCurrentTimezone()); }
  public Time(String timezone) {
    this.timezone = Objects.requireNonNull(timezone);
    year = 1970;
    monthDay = 1;
    isDst = -1;
  }
  public Time(Time other) { set(other); }
  public static String getCurrentTimezone() { return TimeZone.getDefault().getID(); }
  public void clear(String timezone) {
    this.timezone = Objects.requireNonNull(timezone);
    set(0, 0, 0, 0, 0, 0);
  }
  public void set(Time other) {
    if (other == this) return;
    timezone = other.timezone;
    set(other.second, other.minute, other.hour, other.monthDay, other.month, other.year);
    allDay = other.allDay;
    weekDay = other.weekDay;
    yearDay = other.yearDay;
    isDst = other.isDst;
    gmtoff = other.gmtoff;
  }
  public void set(int day, int month, int year) {
    set(0, 0, 0, day, month, year);
    allDay = true;
  }
  public void set(int second, int minute, int hour, int day, int month, int year) {
    this.second = second;
    this.minute = minute;
    this.hour = hour;
    this.monthDay = day;
    this.month = month;
    this.year = year;
    allDay = false;
    weekDay = yearDay = 0;
    isDst = -1;
    gmtoff = 0;
  }

  // TimeZone accepts aliases and falls back to GMT for an unknown id. Keep the supplied id in the field.
  private ZoneId zone() { return TimeZone.getTimeZone(timezone).toZoneId(); }
  public void setToNow() { set(System.currentTimeMillis()); }
  public void set(long millis) {
    allDay = false;
    read(Instant.ofEpochSecond((int) (millis / 1000)).atZone(zone()));
  }
  private void read(ZonedDateTime at) {
    year = at.getYear();
    month = at.getMonthValue() - 1;
    monthDay = at.getDayOfMonth();
    hour = at.getHour();
    minute = at.getMinute();
    second = at.getSecond();
    weekDay = at.getDayOfWeek().getValue() % 7;
    yearDay = at.getDayOfYear() - 1;
    gmtoff = at.getOffset().getTotalSeconds();
    isDst = at.getZone().getRules().isDaylightSavings(at.toInstant()) ? 1 : 0;
  }

  private LocalDateTime wall() {
    return LocalDateTime.of(year, 1, 1, 0, 0).plusMonths(month).plusDays(monthDay - 1L)
        .plusHours(hour).plusMinutes(minute).plusSeconds(second);
  }

  public long toMillis(boolean ignoreDst) { return convert(ignoreDst, false); }
  public long normalize(boolean ignoreDst) { return convert(ignoreDst, true); }

  private void checkAllDay() {
    if (allDay && (second != 0 || minute != 0 || hour != 0)) throw new IllegalArgumentException("allDay is true but time is not midnight");
  }

  private ZoneOffset offset(ZoneRules rules, LocalDateTime local, boolean ignoreDst) {
    List<ZoneOffset> valid = rules.getValidOffsets(local);
    // WallTime tries the standard offset first. With no hint a skipped time is an error.
    if (ignoreDst || isDst < 0) return valid.isEmpty() ? null : valid.get(valid.size() - 1);
    boolean daylight = isDst > 0;
    for (ZoneOffset offset : valid) {
      if (rules.isDaylightSavings(local.toInstant(offset)) == daylight) return offset;
    }

    // A caller may have stepped into the spring gap, or changed the date but kept the old season's flag.
    // Interpret those fields with the offset on the requested side of the transition, then normalize them.
    ZoneOffsetTransition change = rules.getTransition(local);
    if (change != null) {
      if (rules.isDaylightSavings(change.getInstant().minusSeconds(1)) == daylight) return change.getOffsetBefore();
      if (rules.isDaylightSavings(change.getInstant()) == daylight) return change.getOffsetAfter();
      return null;
    }
    Instant at = local.toInstant(valid.get(0));
    ZoneOffsetTransition previous = rules.previousTransition(at.plusSeconds(1));
    if (previous != null && rules.isDaylightSavings(previous.getInstant().minusSeconds(1)) == daylight)
      return previous.getOffsetBefore();
    ZoneOffsetTransition next = rules.nextTransition(at);
    if (next != null && rules.isDaylightSavings(next.getInstant()) == daylight) return next.getOffsetAfter();
    return null;
  }

  private long convert(boolean ignoreDst, boolean update) {
    checkAllDay();
    if (update && ignoreDst) isDst = -1;
    try {
      LocalDateTime local = wall();
      ZoneId id = zone();
      ZoneOffset offset = offset(id.getRules(), local, ignoreDst);
      if (offset == null) return -1;
      long seconds = local.toEpochSecond(offset);
      if (seconds != (int) seconds) return -1; // legacy WallTime uses signed 32-bit seconds
      if (update) read(Instant.ofEpochSecond(seconds).atZone(id));
      return seconds == -1 ? -1 : seconds * 1000;
    } catch (DateTimeException outsideRange) { return -1; }
  }

  public void switchTimezone(String timezone) {
    long millis = toMillis(false);
    this.timezone = Objects.requireNonNull(timezone);
    read(Instant.ofEpochSecond(millis == -1 ? -1 : millis / 1000).atZone(zone()));
  }
  public static int compare(Time first, Time second) {
    if (!first.timezone.equals(second.timezone)) return Long.compare(first.toMillis(false), second.toMillis(false));
    first.checkAllDay();
    second.checkAllDay();
    if (first.year != second.year) return Integer.compare(first.year, second.year);
    if (first.month != second.month) return Integer.compare(first.month, second.month);
    if (first.monthDay != second.monthDay) return Integer.compare(first.monthDay, second.monthDay);
    if (first.hour != second.hour) return Integer.compare(first.hour, second.hour);
    if (first.minute != second.minute) return Integer.compare(first.minute, second.minute);
    return Integer.compare(first.second, second.second);
  }
  public boolean before(Time other) { return compare(this, other) < 0; }
  public boolean after(Time other) { return compare(this, other) > 0; }
  public int getActualMaximum(int field) {
    return switch (field) {
      case SECOND, MINUTE -> 59;
      case HOUR -> 23;
      case MONTH_DAY -> java.time.YearMonth.of(year, month + 1).lengthOfMonth();
      case MONTH -> 11;
      case YEAR -> 2037;
      case WEEK_DAY -> 6;
      case YEAR_DAY -> java.time.Year.isLeap(year) ? 365 : 364;
      default -> throw new IllegalArgumentException("unsupported field " + field);
    };
  }
  public int getWeekNumber() { return wall().get(IsoFields.WEEK_OF_WEEK_BASED_YEAR); }
  public static int getJulianDay(long millis, long gmtoff) {
    return (int) Math.floorDiv(millis + gmtoff * 1000, 86400000L) + EPOCH_JULIAN_DAY;
  }
  public long setJulianDay(int day) {
    long millis = (day - (long) EPOCH_JULIAN_DAY) * 86400000L;
    set(millis);
    monthDay += day - getJulianDay(millis, gmtoff);
    hour = minute = second = 0;
    return normalize(true);
  }
  public static boolean isEpoch(Time time) { return getJulianDay(time.toMillis(true), 0) == EPOCH_JULIAN_DAY; }
  public static int getWeeksSinceEpochFromJulianDay(int day, int firstDayOfWeek) {
    return (day - EPOCH_JULIAN_DAY + (THURSDAY - firstDayOfWeek + 7) % 7) / 7;
  }
  public static int getJulianMondayFromWeeksSinceEpoch(int week) { return MONDAY_BEFORE_JULIAN_EPOCH + week * 7; }
}
