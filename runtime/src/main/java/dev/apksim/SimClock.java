package dev.apksim;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneId;
import java.util.Calendar;
import java.util.Locale;
import java.util.TimeZone;

/**
 * The wall clock the app sees. Real time unless set (`clock ISO|epoch-ms|real`, `--clock ISO` at launch): then it
 * starts at that instant and runs on from it at real speed, or with `frozen` stays there, so screenshots of a screen
 * showing the date or the time of day come out the same on every run. The translator routes app and library calls here (System.currentTimeMillis,
 * java.time's now(), Clock.systemUTC/systemDefaultZone/system, new Date(), new GregorianCalendar(), Calendar.getInstance), and the
 * framework reads it through SimRunner.WallClock. JDK code that reads the clock itself (a SimpleDateFormat's default
 * date, a file's time) still sees real time. The uptime clock (SystemClock, loopers) is not touched.
 */
public final class SimClock {
  private SimClock() {}

  /** Added to the real wall clock; 0 when real. */
  private static volatile long offsetMs;

  private static final long RUNS = Long.MIN_VALUE;
  /** The instant a frozen clock stays at. */
  private static volatile long frozenAt = RUNS;

  /** Applies -Dapksim.clock at launch; in another process of the app, what the clock was set to when that one started. */
  static void applyLaunchOption() {
    frozenAt = RUNS;
    offsetMs = Long.getLong("apksim.clockOffset", 0);
    String c = System.getProperty("apksim.clock");
    if (c != null && !c.isEmpty()) set(c);
  }

  /** `clock [ISO|epoch-ms [frozen]|real]`: sets the app's wall clock, or reports it. */
  static String command(String[] a) {
    if (a.length > 1) {
      try {
        set(a.length == 3 && a[2].equals("frozen") ? a[1] + FROZEN : a.length == 2 ? a[1] : "");
      } catch (java.time.DateTimeException | NumberFormatException e) {
        return Answers.failed("error: usage: clock [ISO|epoch-ms [frozen]|real]");
      }
    }
    return Instant.ofEpochMilli(currentTimeMillis()) + (frozenAt != RUNS ? " (frozen)" : offsetMs == 0 ? " (real)" : " (set)");
  }

  static final String FROZEN = ",frozen";

  static void set(String value) {
    if (value.equals("real")) {
      frozenAt = RUNS;
      offsetMs = 0;
      return;
    }
    boolean frozen = value.endsWith(FROZEN);
    if (frozen) value = value.substring(0, value.length() - FROZEN.length());
    long at = value.matches("-?\\d+") ? Long.parseLong(value) : Instant.parse(value).toEpochMilli();
    // Never exactly 0: that means "real" (an offset of 0 ms is real time anyway).
    offsetMs = at - System.currentTimeMillis();
    frozenAt = frozen ? at : RUNS;
  }

  /** `set`'s value for this clock as it runs now, or null when it is real or only shifted (`offset`). */
  static String frozen() {
    long at = frozenAt;
    return at == RUNS ? null : at + FROZEN;
  }

  /** In another process of the app: the default one's {@link #frozen}, or else its {@link #offset}. */
  static void follow(String clock) {
    if (clock.endsWith(FROZEN)) {
      set(clock);
    } else {
      frozenAt = RUNS;
      offsetMs = Long.parseLong(clock);
    }
  }

  static long offset() {
    return offsetMs;
  }

  public static long currentTimeMillis() {
    long at = frozenAt;
    return at != RUNS ? at : System.currentTimeMillis() + offsetMs;
  }

  /**
   * The system clock in [zone], shifted by whatever offset is current at each read: a Clock an app keeps (a static,
   * an injected singleton) follows later `clock` commands, as System.currentTimeMillis does.
   */
  private static final class Shifted extends Clock {
    private final ZoneId zone;

    Shifted(ZoneId zone) {
      this.zone = zone;
    }

    @Override
    public ZoneId getZone() {
      return zone;
    }

    @Override
    public Clock withZone(ZoneId z) {
      return z.equals(zone) ? this : new Shifted(z);
    }

    @Override
    public long millis() {
      return currentTimeMillis();
    }

    @Override
    public Instant instant() {
      long o = offsetMs, at = frozenAt;
      if (at != RUNS) return Instant.ofEpochMilli(at);
      Instant now = Instant.now();
      return o == 0 ? now : now.plusMillis(o);
    }

    @Override
    public boolean equals(Object other) {
      return other instanceof Shifted s && s.zone.equals(zone);
    }

    @Override
    public int hashCode() {
      return zone.hashCode() + 1;
    }

    @Override
    public String toString() {
      return "SimClock[" + zone + "]";
    }
  }

  /** What java.time's X.now() reads (Clock.systemDefaultZone), shifted. */
  public static Clock clock() {
    return new Shifted(ZoneId.systemDefault());
  }

  /** What X.now(zone) reads. */
  public static Clock clock(ZoneId zone) {
    return new Shifted(java.util.Objects.requireNonNull(zone, "zone"));
  }

  public static Clock systemUTC() {
    return new Shifted(java.time.ZoneOffset.UTC);
  }

  public static Clock systemDefaultZone() {
    return new Shifted(ZoneId.systemDefault());
  }

  public static Clock system(ZoneId zone) {
    return clock(zone);
  }

  private static Calendar at(Calendar c) {
    set(c);
    return c;
  }

  /** After `new GregorianCalendar()`, with or without a zone and a locale: the clock that one reads is the JDK's. */
  public static void set(Calendar made) {
    if (offsetMs != 0 || frozenAt != RUNS) made.setTimeInMillis(currentTimeMillis());
  }

  public static Calendar calendar() {
    return at(Calendar.getInstance());
  }

  public static Calendar calendar(TimeZone zone) {
    return at(Calendar.getInstance(zone));
  }

  public static Calendar calendar(Locale locale) {
    return at(Calendar.getInstance(locale));
  }

  public static Calendar calendar(TimeZone zone, Locale locale) {
    return at(Calendar.getInstance(zone, locale));
  }
}
