package android.text.format;

import android.content.Context;
import android.icu.text.DateTimePatternGenerator;
import java.text.DateFormatSymbols;
import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.Date;
import java.util.Formatter;
import java.util.Locale;
import java.util.TimeZone;

/** Dates, times and spans of time as text. */
public class DateUtils {
  public static final String ABBREV_MONTH_FORMAT = "%b";
  public static final String ABBREV_WEEKDAY_FORMAT = "%a";
  public static final long DAY_IN_MILLIS = 86400000l;
  public static final int FORMAT_12HOUR = 64;
  public static final int FORMAT_24HOUR = 128;
  public static final int FORMAT_ABBREV_ALL = 524288;
  public static final int FORMAT_ABBREV_MONTH = 65536;
  public static final int FORMAT_ABBREV_RELATIVE = 262144;
  public static final int FORMAT_ABBREV_TIME = 16384;
  public static final int FORMAT_ABBREV_WEEKDAY = 32768;
  public static final int FORMAT_CAP_AMPM = 256;
  public static final int FORMAT_CAP_MIDNIGHT = 4096;
  public static final int FORMAT_CAP_NOON = 1024;
  public static final int FORMAT_CAP_NOON_MIDNIGHT = 5120;
  public static final int FORMAT_NO_MIDNIGHT = 2048;
  public static final int FORMAT_NO_MONTH_DAY = 32;
  public static final int FORMAT_NO_NOON = 512;
  public static final int FORMAT_NO_NOON_MIDNIGHT = 2560;
  public static final int FORMAT_NO_YEAR = 8;
  public static final int FORMAT_NUMERIC_DATE = 131072;
  public static final int FORMAT_SHOW_DATE = 16;
  public static final int FORMAT_SHOW_TIME = 1;
  public static final int FORMAT_SHOW_WEEKDAY = 2;
  public static final int FORMAT_SHOW_YEAR = 4;
  public static final int FORMAT_UTC = 8192;
  public static final long HOUR_IN_MILLIS = 3600000l;
  public static final String HOUR_MINUTE_24 = "%H:%M";
  public static final int LENGTH_LONG = 10;
  public static final int LENGTH_MEDIUM = 20;
  public static final int LENGTH_SHORT = 30;
  public static final int LENGTH_SHORTER = 40;
  public static final int LENGTH_SHORTEST = 50;
  public static final long MINUTE_IN_MILLIS = 60000l;
  public static final String MONTH_DAY_FORMAT = "%-d";
  public static final String MONTH_FORMAT = "%B";
  public static final String NUMERIC_MONTH_FORMAT = "%m";
  public static final long SECOND_IN_MILLIS = 1000l;
  public static final String WEEKDAY_FORMAT = "%A";
  public static final long WEEK_IN_MILLIS = 604800000l;
  public static final String YEAR_FORMAT = "%Y";
  public static final String YEAR_FORMAT_TWO_DIGITS = "%g";
  public static final long YEAR_IN_MILLIS = 31449600000l;

  public DateUtils() {}

  @Deprecated public static String getDayOfWeekString(int day, int length) {
    DateFormatSymbols s = DateFormatSymbols.getInstance();
    return length == LENGTH_LONG ? s.getWeekdays()[day] : length == LENGTH_SHORTEST ? s.getShortWeekdays()[day].substring(0, 1) : s.getShortWeekdays()[day];
  }
  @Deprecated public static String getMonthString(int month, int length) {
    DateFormatSymbols s = DateFormatSymbols.getInstance();
    return length == LENGTH_LONG ? s.getMonths()[month] : length == LENGTH_SHORTEST ? s.getShortMonths()[month].substring(0, 1) : s.getShortMonths()[month];
  }
  @Deprecated public static String getAMPMString(int ampm) { return DateFormatSymbols.getInstance().getAmPmStrings()[ampm - Calendar.AM]; }

  private static Calendar calendar(long millis, String zone) {
    Calendar c = Calendar.getInstance(zone == null ? TimeZone.getDefault() : TimeZone.getTimeZone(zone), Locale.getDefault());
    c.setTimeInMillis(millis);
    return c;
  }
  private static boolean sameDay(Calendar a, Calendar b) { return a.get(Calendar.YEAR) == b.get(Calendar.YEAR) && a.get(Calendar.DAY_OF_YEAR) == b.get(Calendar.DAY_OF_YEAR); }
  public static boolean isToday(long when) { return sameDay(calendar(when, null), calendar(System.currentTimeMillis(), null)); }

  // ---- dates and ranges ----

  private static String time(Context context, int flags, boolean minutes) {
    boolean day = (flags & FORMAT_24HOUR) != 0 || (flags & FORMAT_12HOUR) == 0 && context != null && DateFormat.is24HourFormat(context);
    return (day ? "H" : (flags & FORMAT_12HOUR) != 0 || context != null ? "h" : "j") + ((flags & (FORMAT_ABBREV_TIME | FORMAT_ABBREV_ALL)) == 0 || day || minutes ? "m" : "");
  }
  private static String date(int flags, boolean year) {
    StringBuilder s = new StringBuilder();
    if ((flags & (FORMAT_SHOW_DATE | FORMAT_NO_MONTH_DAY)) != 0) {
      if ((flags & FORMAT_SHOW_YEAR) != 0 || (flags & FORMAT_NO_YEAR) == 0 && year) s.append('y');
      s.append((flags & FORMAT_NUMERIC_DATE) != 0 ? "M" : (flags & (FORMAT_ABBREV_MONTH | FORMAT_ABBREV_ALL)) != 0 ? "MMM" : "MMMM");
      if ((flags & FORMAT_NO_MONTH_DAY) == 0) s.append('d');
    }
    if ((flags & FORMAT_SHOW_WEEKDAY) != 0) s.append((flags & (FORMAT_ABBREV_WEEKDAY | FORMAT_ABBREV_ALL)) != 0 ? "EEE" : "EEEE");
    return s.toString();
  }
  private static String text(Calendar at, String skeleton) {
    if (skeleton.isEmpty()) return "";
    SimpleDateFormat f = new SimpleDateFormat(DateTimePatternGenerator.getInstance(Locale.getDefault()).getBestPattern(skeleton), Locale.getDefault());
    f.setTimeZone(at.getTimeZone());
    return f.format(at.getTime());
  }

  public static String formatDateTime(Context context, long millis, int flags) { return formatDateRange(context, millis, millis, flags); }
  public static String formatDateRange(Context context, long start, long end, int flags) {
    return formatDateRange(context, new Formatter(new StringBuilder(50), Locale.getDefault()), start, end, flags).toString();
  }
  public static Formatter formatDateRange(Context context, Formatter to, long start, long end, int flags) { return formatDateRange(context, to, start, end, flags, null); }
  public static Formatter formatDateRange(Context context, Formatter to, long start, long end, int flags, String zone) {
    if ((flags & (FORMAT_SHOW_DATE | FORMAT_SHOW_TIME | FORMAT_SHOW_WEEKDAY)) == 0) flags |= FORMAT_SHOW_DATE;
    if ((flags & FORMAT_UTC) != 0) zone = "UTC";
    Calendar from = calendar(start, zone), until = calendar(end, zone), now = calendar(System.currentTimeMillis(), zone);
    boolean timed = (flags & FORMAT_SHOW_TIME) != 0;
    // A range that ends at midnight ends on the day before.
    if (!timed && end > start && until.get(Calendar.HOUR_OF_DAY) == 0 && until.get(Calendar.MINUTE) == 0 && until.get(Calendar.SECOND) == 0) until.add(Calendar.DAY_OF_MONTH, -1);
    boolean year = from.get(Calendar.YEAR) != now.get(Calendar.YEAR) || until.get(Calendar.YEAR) != from.get(Calendar.YEAR);
    String day = date(flags, year), first = timed ? time(context, flags, from.get(Calendar.MINUTE) != 0) : "", last = timed ? time(context, flags, until.get(Calendar.MINUTE) != 0) : "";
    String text;
    if (start == end || !timed && sameDay(from, until)) text = text(from, day + first);
    else if (sameDay(from, until)) {
      String a = text(from, first), b = text(until, last);
      // 1:00 - 2:00 PM says the half of the day once.
      if (from.get(Calendar.AM_PM) == until.get(Calendar.AM_PM)) {
        String half = DateFormatSymbols.getInstance().getAmPmStrings()[from.get(Calendar.AM_PM)];
        if (a.endsWith(half) && b.endsWith(half)) a = a.substring(0, a.length() - half.length()).replaceAll("[ \\u202f\\u00a0]+$", "");
      }
      text = (day.isEmpty() ? "" : text(from, day) + ", ") + a + " \u2013 " + b;
    } else text = text(from, day + first) + " \u2013 " + text(until, day + last);
    to.format("%s", text);
    return to;
  }

  // ---- how long ago ----

  private static void english(String what) {
    String language = Locale.getDefault().getLanguage();
    if (!language.equals("en")) throw new UnsupportedOperationException("android.text.format.DateUtils." + what + " in " + language);
  }
  private static String count(long n, String unit, String brief, boolean past, boolean abbreviated) {
    String amount = n + " " + (abbreviated ? brief : n == 1 ? unit : unit + "s");
    return past ? amount + " ago" : "In " + amount;
  }

  public static CharSequence getRelativeTimeSpanString(long start) { return getRelativeTimeSpanString(start, System.currentTimeMillis(), MINUTE_IN_MILLIS); }
  public static CharSequence getRelativeTimeSpanString(long time, long now, long minResolution) {
    return getRelativeTimeSpanString(time, now, minResolution, FORMAT_SHOW_DATE | FORMAT_SHOW_YEAR | FORMAT_ABBREV_MONTH);
  }
  public static CharSequence getRelativeTimeSpanString(long time, long now, long minResolution, int flags) {
    long span = Math.abs(now - time);
    boolean past = now >= time, brief = (flags & (FORMAT_ABBREV_RELATIVE | FORMAT_ABBREV_ALL)) != 0;
    if (span >= WEEK_IN_MILLIS || minResolution >= WEEK_IN_MILLIS) return formatDateRange(null, time, time, flags);
    english("getRelativeTimeSpanString");
    if (span < MINUTE_IN_MILLIS && minResolution < MINUTE_IN_MILLIS) return count(span / SECOND_IN_MILLIS, "second", "sec.", past, brief);
    if (span < HOUR_IN_MILLIS && minResolution < HOUR_IN_MILLIS) return count(span / MINUTE_IN_MILLIS, "minute", "min.", past, brief);
    if (span < DAY_IN_MILLIS && minResolution < DAY_IN_MILLIS) return count(span / HOUR_IN_MILLIS, "hour", "hr.", past, brief);
    Calendar a = calendar(time, null), b = calendar(now, null);
    long days = Math.abs(day(a) - day(b));
    return days == 0 ? "Today" : days == 1 ? past ? "Yesterday" : "Tomorrow" : count(days, "day", "days", past, brief);
  }
  private static long day(Calendar c) { return Math.floorDiv(c.getTimeInMillis() + c.get(Calendar.ZONE_OFFSET) + c.get(Calendar.DST_OFFSET), DAY_IN_MILLIS); }

  public static CharSequence getRelativeDateTimeString(Context context, long time, long minResolution, long transitionResolution, int flags) {
    long now = System.currentTimeMillis(), span = Math.abs(now - time);
    String clock = formatDateRange(context, time, time, FORMAT_SHOW_TIME | flags & (FORMAT_12HOUR | FORMAT_24HOUR));
    CharSequence day = span < Math.min(WEEK_IN_MILLIS, Math.max(transitionResolution, DAY_IN_MILLIS)) ? getRelativeTimeSpanString(time, now, minResolution, flags) : getRelativeTimeSpanString(context, time, false);
    return day + ", " + clock;
  }
  public static CharSequence getRelativeTimeSpanString(Context context, long millis) { return getRelativeTimeSpanString(context, millis, false); }
  public static CharSequence getRelativeTimeSpanString(Context context, long millis, boolean withPreposition) {
    Calendar then = calendar(millis, null), now = calendar(System.currentTimeMillis(), null);
    boolean clock = sameDay(then, now);
    String text = formatDateRange(context, millis, millis, clock ? FORMAT_SHOW_TIME
        : then.get(Calendar.YEAR) != now.get(Calendar.YEAR) ? FORMAT_SHOW_DATE | FORMAT_SHOW_YEAR | FORMAT_NUMERIC_DATE : FORMAT_SHOW_DATE | FORMAT_ABBREV_MONTH);
    if (!withPreposition) return text;
    english("getRelativeTimeSpanString");
    return (clock ? "at " : "on ") + text;
  }
  public static final CharSequence formatSameDayTime(long then, long now, int dateStyle, int timeStyle) {
    boolean clock = sameDay(calendar(then, null), calendar(now, null));
    return (clock ? java.text.DateFormat.getTimeInstance(timeStyle) : java.text.DateFormat.getDateInstance(dateStyle)).format(new Date(then));
  }

  public static String formatElapsedTime(long seconds) { return formatElapsedTime(null, seconds); }
  public static String formatElapsedTime(StringBuilder recycle, long seconds) {
    StringBuilder to = recycle == null ? new StringBuilder(8) : recycle;
    to.setLength(0);
    long hours = seconds / 3600, minutes = seconds / 60 % 60;
    Formatter f = new Formatter(to, Locale.getDefault());
    return hours > 0 ? f.format("%1$d:%2$02d:%3$02d", hours, minutes, seconds % 60).toString() : f.format("%1$02d:%2$02d", minutes, seconds % 60).toString();
  }
}
