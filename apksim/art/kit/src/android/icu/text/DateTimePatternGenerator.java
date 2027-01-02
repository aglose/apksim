package android.icu.text;

import android.icu.util.ULocale;
import java.util.Locale;

/** The pattern a locale uses for a set of date fields. */
public class DateTimePatternGenerator implements Cloneable {
  public static final int DAY = 7;
  public static final int DAYPERIOD = 10;
  public static final int DAY_OF_WEEK_IN_MONTH = 9;
  public static final int DAY_OF_YEAR = 8;
  public static final int ERA = 0;
  public static final int FRACTIONAL_SECOND = 14;
  public static final int HOUR = 11;
  public static final int MATCH_ALL_FIELDS_LENGTH = 65535;
  public static final int MATCH_HOUR_FIELD_LENGTH = 2048;
  public static final int MATCH_NO_OPTIONS = 0;
  public static final int MINUTE = 12;
  public static final int MONTH = 3;
  public static final int QUARTER = 2;
  public static final int SECOND = 13;
  public static final int WEEKDAY = 6;
  public static final int WEEK_OF_MONTH = 5;
  public static final int WEEK_OF_YEAR = 4;
  public static final int YEAR = 1;
  public static final int ZONE = 15;

  private final Locale locale;
  protected DateTimePatternGenerator() { this(Locale.getDefault()); }
  private DateTimePatternGenerator(Locale locale) { this.locale = locale; }
  public static DateTimePatternGenerator getInstance() { return new DateTimePatternGenerator(); }
  public static DateTimePatternGenerator getInstance(Locale locale) { return new DateTimePatternGenerator(locale); }
  public static DateTimePatternGenerator getInstance(ULocale locale) { return new DateTimePatternGenerator(locale.toLocale()); }
  public static DateTimePatternGenerator getEmptyInstance() { return new DateTimePatternGenerator(Locale.ROOT); }

  /** Answered by the engine from the locale data of its Java library. */
  private static native String pattern(String languageTag, String skeleton);

  public String getBestPattern(String skeleton) { return best(locale, skeleton); }
  public String getBestPattern(String skeleton, int options) { return best(locale, skeleton); }
  public String getSkeleton(String pattern) {
    StringBuilder s = new StringBuilder();
    boolean quoted = false;
    for (char c : pattern.toCharArray()) if (c == '\'') quoted = !quoted; else if (!quoted && (c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z') && c != 'a') s.append(c);
    return s.toString();
  }
  /** For the library's own formats too. */
  static String best(Locale locale, String skeleton) {
    String hours = locale.getUnicodeLocaleType("hc"), tag = locale.stripExtensions().toLanguageTag();
    if (hours != null) skeleton = skeleton.replace('j', hours.equals("h12") ? 'h' : hours.equals("h11") ? 'K' : hours.equals("h24") ? 'k' : 'H');
    return pattern(tag, skeleton);
  }
  public DateFormat.HourCycle getDefaultHourCycle() {
    String pattern = getSkeleton(pattern(locale.stripExtensions().toLanguageTag(), "j")); // French writes a quoted h
    return pattern.indexOf('h') >= 0 ? DateFormat.HourCycle.HOUR_CYCLE_12 : pattern.indexOf('K') >= 0 ? DateFormat.HourCycle.HOUR_CYCLE_11
        : pattern.indexOf('k') >= 0 ? DateFormat.HourCycle.HOUR_CYCLE_24 : DateFormat.HourCycle.HOUR_CYCLE_23;
  }
}
