package dev.apksim;

/**
 * SimpleDateFormat's patterns in app code (MethodTranslator): Android's takes {@code c}, the day of the week standing alone,
 * which the JDK's refuses ("Illegal pattern character 'c'"). D8's desugared java.time names the days of a DayOfWeek with
 * {@code cccc} and {@code ccc}, so an app with a minSdk below 26 that shows one ended there. {@code E}, the day within a
 * date, names it the same way in most languages. (toPattern() then says {@code E}.) {@code L}, the month standing alone,
 * the JDK has. {@code b} and {@code B}, the part of the day, which the JDK's refuses as well, write nothing on Android.
 */
public final class DatePatterns {
  private DatePatterns() {}

  public static String pattern(String pattern) {
    if (pattern == null || pattern.indexOf('c') < 0 && pattern.indexOf('b') < 0 && pattern.indexOf('B') < 0) return pattern;
    StringBuilder out = new StringBuilder(pattern.length());
    boolean quoted = false;
    for (int i = 0; i < pattern.length(); i++) {
      char c = pattern.charAt(i);
      if (c == '\'') quoted = !quoted;  // a doubled quote, which stands for one, changes nothing
      if (!quoted && (c == 'b' || c == 'B')) continue;
      out.append(c == 'c' && !quoted ? 'E' : c);
    }
    return out.toString();
  }
}
