package android.icu.text;

import android.icu.util.Calendar;
import android.icu.util.TimeZone;
import android.icu.util.ULocale;
import java.text.AttributedCharacterIterator;
import java.text.FieldPosition;
import java.text.ParseException;
import java.text.ParsePosition;
import java.util.Date;
import java.util.Locale;

/** ICU's date format. Dates are written by the library's format with the same pattern. */
public abstract class DateFormat extends UFormat {
  public enum HourCycle { HOUR_CYCLE_11, HOUR_CYCLE_12, HOUR_CYCLE_23, HOUR_CYCLE_24 }
  public static final String ABBR_GENERIC_TZ = "v";
  public static final String ABBR_MONTH = "MMM";
  public static final String ABBR_MONTH_DAY = "MMMd";
  public static final String ABBR_MONTH_WEEKDAY_DAY = "MMMEd";
  public static final String ABBR_QUARTER = "QQQ";
  public static final String ABBR_SPECIFIC_TZ = "z";
  public static final String ABBR_UTC_TZ = "ZZZZ";
  public static final String ABBR_WEEKDAY = "E";
  public static final int AM_PM_FIELD = 14;
  public static final int AM_PM_MIDNIGHT_NOON_FIELD = 35;
  public static final int DATE_FIELD = 3;
  public static final String DAY = "d";
  public static final int DAY_OF_WEEK_FIELD = 9;
  public static final int DAY_OF_WEEK_IN_MONTH_FIELD = 11;
  public static final int DAY_OF_YEAR_FIELD = 10;
  public static final int DEFAULT = 2;
  public static final int DOW_LOCAL_FIELD = 19;
  public static final int ERA_FIELD = 0;
  public static final int EXTENDED_YEAR_FIELD = 20;
  public static final int FLEXIBLE_DAY_PERIOD_FIELD = 36;
  public static final int FRACTIONAL_SECOND_FIELD = 8;
  public static final int FULL = 0;
  public static final String GENERIC_TZ = "vvvv";
  public static final String HOUR = "j";
  public static final int HOUR0_FIELD = 16;
  public static final int HOUR1_FIELD = 15;
  public static final String HOUR24 = "H";
  public static final String HOUR24_MINUTE = "Hm";
  public static final String HOUR24_MINUTE_SECOND = "Hms";
  public static final String HOUR_MINUTE = "jm";
  public static final String HOUR_MINUTE_SECOND = "jms";
  public static final int HOUR_OF_DAY0_FIELD = 5;
  public static final int HOUR_OF_DAY1_FIELD = 4;
  public static final int JULIAN_DAY_FIELD = 21;
  public static final String LOCATION_TZ = "VVVV";
  public static final int LONG = 1;
  public static final int MEDIUM = 2;
  public static final int MILLISECONDS_IN_DAY_FIELD = 22;
  public static final int MILLISECOND_FIELD = 8;
  public static final String MINUTE = "m";
  public static final int MINUTE_FIELD = 6;
  public static final String MINUTE_SECOND = "ms";
  public static final String MONTH = "MMMM";
  public static final String MONTH_DAY = "MMMMd";
  public static final int MONTH_FIELD = 2;
  public static final String MONTH_WEEKDAY_DAY = "MMMMEEEEd";
  public static final int NONE = -1;
  public static final String NUM_MONTH = "M";
  public static final String NUM_MONTH_DAY = "Md";
  public static final String NUM_MONTH_WEEKDAY_DAY = "MEd";
  public static final String QUARTER = "QQQQ";
  public static final int QUARTER_FIELD = 27;
  public static final int RELATIVE = 128;
  public static final int RELATIVE_DEFAULT = 130;
  public static final int RELATIVE_FULL = 128;
  public static final int RELATIVE_LONG = 129;
  public static final int RELATIVE_MEDIUM = 130;
  public static final int RELATIVE_SHORT = 131;
  public static final String SECOND = "s";
  public static final int SECOND_FIELD = 7;
  public static final int SHORT = 3;
  public static final String SPECIFIC_TZ = "zzzz";
  public static final int STANDALONE_DAY_FIELD = 25;
  public static final int STANDALONE_MONTH_FIELD = 26;
  public static final int STANDALONE_QUARTER_FIELD = 28;
  public static final int TIMEZONE_FIELD = 17;
  public static final int TIMEZONE_GENERIC_FIELD = 24;
  public static final int TIMEZONE_ISO_FIELD = 32;
  public static final int TIMEZONE_ISO_LOCAL_FIELD = 33;
  public static final int TIMEZONE_LOCALIZED_GMT_OFFSET_FIELD = 31;
  public static final int TIMEZONE_RFC_FIELD = 23;
  public static final int TIMEZONE_SPECIAL_FIELD = 29;
  public static final String WEEKDAY = "EEEE";
  public static final int WEEK_OF_MONTH_FIELD = 13;
  public static final int WEEK_OF_YEAR_FIELD = 12;
  public static final String YEAR = "y";
  public static final String YEAR_ABBR_MONTH = "yMMM";
  public static final String YEAR_ABBR_MONTH_DAY = "yMMMd";
  public static final String YEAR_ABBR_MONTH_WEEKDAY_DAY = "yMMMEd";
  public static final String YEAR_ABBR_QUARTER = "yQQQ";
  public static final int YEAR_FIELD = 1;
  public static final String YEAR_MONTH = "yMMMM";
  public static final String YEAR_MONTH_DAY = "yMMMMd";
  public static final String YEAR_MONTH_WEEKDAY_DAY = "yMMMMEEEEd";
  public static final int YEAR_NAME_FIELD = 30;
  public static final String YEAR_NUM_MONTH = "yM";
  public static final String YEAR_NUM_MONTH_DAY = "yMd";
  public static final String YEAR_NUM_MONTH_WEEKDAY_DAY = "yMEd";
  public static final String YEAR_QUARTER = "yQQQQ";
  public static final int YEAR_WOY_FIELD = 18;

  protected Calendar calendar = Calendar.getInstance();
  private DisplayContext context = DisplayContext.CAPITALIZATION_NONE;
  protected DateFormat() {}

  private static DateFormat styled(int date, int time, Locale locale) {
    int d = date == NONE ? -1 : date & 3, t = time == NONE ? -1 : time & 3;
    if (((date == NONE ? 0 : date) & RELATIVE) != 0) throw new UnsupportedOperationException("android.icu.text.DateFormat relative dates");
    java.text.DateFormat f = t < 0 ? java.text.DateFormat.getDateInstance(d, locale) : d < 0 ? java.text.DateFormat.getTimeInstance(t, locale) : java.text.DateFormat.getDateTimeInstance(d, t, locale);
    return new SimpleDateFormat(((java.text.SimpleDateFormat) f).toPattern(), locale);
  }
  public static final DateFormat getDateInstance(int style) { return styled(style, NONE, Locale.getDefault()); }
  public static final DateFormat getDateInstance(int style, Locale locale) { return styled(style, NONE, locale); }
  public static final DateFormat getDateInstance(int style, ULocale locale) { return styled(style, NONE, locale.toLocale()); }
  public static final DateFormat getTimeInstance(int style) { return styled(NONE, style, Locale.getDefault()); }
  public static final DateFormat getTimeInstance(int style, Locale locale) { return styled(NONE, style, locale); }
  public static final DateFormat getTimeInstance(int style, ULocale locale) { return styled(NONE, style, locale.toLocale()); }
  public static final DateFormat getDateTimeInstance(int date, int time) { return styled(date, time, Locale.getDefault()); }
  public static final DateFormat getDateTimeInstance(int date, int time, Locale locale) { return styled(date, time, locale); }
  public static final DateFormat getDateTimeInstance(int date, int time, ULocale locale) { return styled(date, time, locale.toLocale()); }
  public static final DateFormat getInstanceForSkeleton(String skeleton) { return new SimpleDateFormat(DateTimePatternGenerator.best(Locale.getDefault(), skeleton), Locale.getDefault()); }
  public static final DateFormat getInstanceForSkeleton(String skeleton, Locale locale) { return new SimpleDateFormat(DateTimePatternGenerator.best(locale, skeleton), locale); }
  public static final DateFormat getInstanceForSkeleton(String skeleton, ULocale locale) { return new SimpleDateFormat(DateTimePatternGenerator.best(locale.toLocale(), skeleton), locale.toLocale()); }
  public static final DateFormat getPatternInstance(String skeleton) { return getInstanceForSkeleton(skeleton, Locale.getDefault()); }
  public static final DateFormat getPatternInstance(String skeleton, Locale locale) { return getInstanceForSkeleton(skeleton, locale); }
  public static final DateFormat getPatternInstance(String skeleton, ULocale locale) { return getInstanceForSkeleton(skeleton, locale.toLocale()); }
  public static final DateFormat getPatternInstance(Calendar calendar, String skeleton, Locale locale) { DateFormat f = getInstanceForSkeleton(skeleton, locale); f.setCalendar(calendar); return f; }
  public static final DateFormat getPatternInstance(Calendar calendar, String skeleton, ULocale locale) { return getPatternInstance(calendar, skeleton, locale.toLocale()); }
  public static final DateFormat getInstanceForSkeleton(Calendar calendar, String skeleton, Locale locale) { return getPatternInstance(calendar, skeleton, locale); }
  public static final DateFormat getInstanceForSkeleton(Calendar calendar, String skeleton, ULocale locale) { return getPatternInstance(calendar, skeleton, locale.toLocale()); }
  public static final DateFormat getDateInstance() { return getDateInstance(DEFAULT); }
  public static final DateFormat getTimeInstance() { return getTimeInstance(DEFAULT); }
  public static final DateFormat getDateTimeInstance() { return getDateTimeInstance(DEFAULT, DEFAULT); }
  public static final DateFormat getInstance() { return getDateTimeInstance(SHORT, SHORT); }
  public static Locale[] getAvailableLocales() { return java.text.DateFormat.getAvailableLocales(); }

  public abstract StringBuffer format(Calendar calendar, StringBuffer to, FieldPosition at);
  public abstract void parse(String text, Calendar into, ParsePosition at);
  public StringBuffer format(Date date, StringBuffer to, FieldPosition at) { calendar.setTime(date); return format(calendar, to, at); }
  public final String format(Date date) { return format(date, new StringBuffer(), new FieldPosition(0)).toString(); }
  @Override public final StringBuffer format(Object o, StringBuffer to, FieldPosition at) {
    if (o instanceof Calendar) return format((Calendar) o, to, at);
    if (o instanceof Date) return format((Date) o, to, at);
    if (o instanceof Number) return format(new Date(((Number) o).longValue()), to, at);
    throw new IllegalArgumentException("Cannot format given Object (" + o.getClass().getName() + ") as a Date");
  }
  @Override public AttributedCharacterIterator formatToCharacterIterator(Object o) { throw new UnsupportedOperationException(getClass().getName() + ".formatToCharacterIterator"); }

  /** The part of a date that a run of text is, with the calendar's number for it. */
  public static class Field extends java.text.Format.Field {
    private static final Field[] ALL = new Field[Calendar.JULIAN_DAY + 3];
    public static final Field AM_PM = new Field("am pm", Calendar.AM_PM), DAY_OF_MONTH = new Field("day of month", Calendar.DAY_OF_MONTH),
        DAY_OF_WEEK = new Field("day of week", Calendar.DAY_OF_WEEK), DAY_OF_WEEK_IN_MONTH = new Field("day of week in month", Calendar.DAY_OF_WEEK_IN_MONTH),
        DAY_OF_YEAR = new Field("day of year", Calendar.DAY_OF_YEAR), ERA = new Field("era", Calendar.ERA), HOUR_OF_DAY0 = new Field("hour of day", Calendar.HOUR_OF_DAY),
        HOUR_OF_DAY1 = new Field("hour of day 1", -1), HOUR0 = new Field("hour", Calendar.HOUR), HOUR1 = new Field("hour 1", -1),
        MILLISECOND = new Field("millisecond", Calendar.MILLISECOND), MINUTE = new Field("minute", Calendar.MINUTE), MONTH = new Field("month", Calendar.MONTH),
        SECOND = new Field("second", Calendar.SECOND), TIME_ZONE = new Field("time zone", -1), WEEK_OF_MONTH = new Field("week of month", Calendar.WEEK_OF_MONTH),
        WEEK_OF_YEAR = new Field("week of year", Calendar.WEEK_OF_YEAR), YEAR = new Field("year", Calendar.YEAR), DOW_LOCAL = new Field("local day of week", Calendar.DOW_LOCAL),
        EXTENDED_YEAR = new Field("extended year", Calendar.EXTENDED_YEAR), JULIAN_DAY = new Field("Julian day", Calendar.JULIAN_DAY),
        MILLISECONDS_IN_DAY = new Field("milliseconds in day", Calendar.MILLISECONDS_IN_DAY), YEAR_WOY = new Field("year for week of year", Calendar.YEAR_WOY),
        QUARTER = new Field("quarter", -1), AM_PM_MIDNIGHT_NOON = new Field("am/pm/midnight/noon", -1), FLEXIBLE_DAY_PERIOD = new Field("flexible day period", -1),
        RELATED_YEAR = new Field("related year", -1), TIME_SEPARATOR = new Field("time separator", -1);
    private final int calendar;
    protected Field(String name, int calendar) {
      super(name);
      this.calendar = calendar;
      if (getClass() == Field.class && calendar >= 0) ALL[calendar] = this;
    }
    public int getCalendarField() { return calendar; }
    @Override public String toString() { return getClass().getName() + "(" + getName() + ")"; }
    public static Field ofCalendarField(int field) {
      if (field < 0 || field >= ALL.length) throw new IllegalArgumentException("Calendar field number is out of range");
      return ALL[field];
    }
    static Field of(AttributedCharacterIterator.Attribute a) {
      java.text.DateFormat.Field f = a instanceof java.text.DateFormat.Field ? (java.text.DateFormat.Field) a : null;
      return f == null ? null : f == java.text.DateFormat.Field.TIME_ZONE ? TIME_ZONE : f == java.text.DateFormat.Field.HOUR1 ? HOUR1
          : f == java.text.DateFormat.Field.HOUR_OF_DAY1 ? HOUR_OF_DAY1 : f.getCalendarField() < 0 ? null : ofCalendarField(f.getCalendarField());
    }
  }
  public Date parse(String text) throws ParseException {
    ParsePosition at = new ParsePosition(0);
    Date d = parse(text, at);
    if (at.getIndex() == 0) throw new ParseException("Unparseable date: \"" + text + "\"", at.getErrorIndex());
    return d;
  }
  public Date parse(String text, ParsePosition at) {
    int start = at.getIndex();
    Calendar into = (Calendar) calendar.clone();
    into.clear();
    parse(text, into, at);
    return at.getIndex() == start ? null : into.getTime();
  }
  @Override public Object parseObject(String text, ParsePosition at) { return parse(text, at); }
  public Calendar getCalendar() { return calendar; }
  public void setCalendar(Calendar calendar) { this.calendar = calendar; }
  public TimeZone getTimeZone() { return calendar.getTimeZone(); }
  public void setTimeZone(TimeZone zone) { calendar.setTimeZone(zone); }
  public void setLenient(boolean lenient) { calendar.setLenient(lenient); }
  public boolean isLenient() { return calendar.isLenient(); }
  public void setCalendarLenient(boolean lenient) { calendar.setLenient(lenient); }
  public boolean isCalendarLenient() { return calendar.isLenient(); }
  public void setContext(DisplayContext context) { this.context = context; }
  public DisplayContext getContext(DisplayContext.Type type) { return type == DisplayContext.Type.CAPITALIZATION ? context : null; }
  /** With the first letter as the context asks. */
  StringBuffer placed(StringBuffer to, int start, Locale locale) {
    if (context == DisplayContext.CAPITALIZATION_FOR_BEGINNING_OF_SENTENCE && to.length() > start && Character.isLowerCase(to.codePointAt(start))) {
      int end = to.offsetByCodePoints(start, 1);
      to.replace(start, end, to.substring(start, end).toUpperCase(locale));
    }
    return to;
  }
  @Override public Object clone() { DateFormat f = (DateFormat) super.clone(); f.calendar = (Calendar) calendar.clone(); return f; }
  @Override public boolean equals(Object o) { return o != null && o.getClass() == getClass() && ((DateFormat) o).calendar.getTimeZone().equals(calendar.getTimeZone()) && ((DateFormat) o).context == context; }
  @Override public int hashCode() { return calendar.getTimeZone().hashCode(); }
}
