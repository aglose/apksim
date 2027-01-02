package android.icu.util;

/** A unit of time. */
public class TimeUnit extends MeasureUnit {
  TimeUnit(String name) { super("duration", name); }
  public static TimeUnit[] values() { return new TimeUnit[]{SECOND, MINUTE, HOUR, DAY, WEEK, MONTH, YEAR}; }
}
