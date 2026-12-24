package dev.apksim.wear;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.os.IBinder;
import dev.apksim.Answers;
import dev.apksim.ExternalBinders;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TreeMap;
import org.robolectric.RuntimeEnvironment;

/**
 * The weather a watch has for its watch faces, set by hand (`watch weather`): now, by the hour and by the day. Nothing is
 * fetched. A launch starts with a fair day, the same on every run, as a watch in use has some weather.
 *
 * <p>{@link WeatherService} hands it out as Wear OS's weather provider does. Registered for a watch only.
 */
public final class Weather {
  static final int HOURS = 24, DAYS = 7;

  /** The conditions of the Watch Face Format, each at its number. */
  private static final List<String> CONDITIONS = List.of("unknown", "clear", "cloudy", "fog", "heavy-rain", "heavy-snow", "rain",
      "snow", "sunny", "thunderstorm", "sleet", "light-snow", "light-rain", "mist", "partly-cloudy", "windy");

  /** One forecast, in degrees Celsius: what is null follows from {@link #now}. {@code night} is a day's condition after dark. */
  record Forecast(Integer condition, Integer night, Float temp, Float high, Float low, Integer precip, Integer uv) {
    static final Forecast NONE = new Forecast(null, null, null, null, null, null, null);

    /** This one, with {@code f}'s values for those it lacks. */
    Forecast or(Forecast f) {
      return new Forecast(or(condition, f.condition), or(night, f.night), or(temp, f.temp), or(high, f.high), or(low, f.low),
          or(precip, f.precip), or(uv, f.uv));
    }

    private static <T> T or(T a, T b) {
      return a != null ? a : b;
    }
  }

  private static final Forecast FAIR = new Forecast(1, null, 21f, null, null, 10, 3);

  /** All of it, replaced as a whole: the service reads it on the client's thread. */
  record State(boolean available, boolean fahrenheit, Forecast now, Map<Integer, Forecast> hours, Map<Integer, Forecast> days) {
    static final State LAUNCH = new State(true, false, FAIR, Map.of(), Map.of());

    /** The weather in {@code n} hours. */
    Forecast hour(int n) {
      return hours.getOrDefault(n, Forecast.NONE).or(now);
    }

    /** The weather in {@code n} days; without a high and a low of its own, a few degrees around the temperature now. */
    Forecast day(int n) {
      Forecast d = days.getOrDefault(n, Forecast.NONE).or(now);
      float high = d.high != null ? d.high : d.low != null ? Math.max(d.temp + 3, d.low) : d.temp + 3;
      return d.or(new Forecast(null, d.condition, null, high, Math.min(d.temp - 5, high), null, null));
    }

    /** Whole degrees in the watch's unit, which is how a watch gives them. */
    int degrees(float celsius) {
      return Math.round(fahrenheit ? celsius * 9 / 5 + 32 : celsius);
    }
  }

  private static volatile State state = State.LAUNCH;
  private static boolean registered;
  private static volatile boolean present;
  private static WeatherService service;

  private Weather() {}

  static State state() {
    return state;
  }

  static String name(int condition) {
    return CONDITIONS.get(condition);
  }

  /** The device is a watch, or (the `device` command) no longer one. */
  public static synchronized void install(boolean watch) {
    present = watch;
    if (!watch || registered) return;
    registered = true;
    ExternalBinders.registerLasting(WeatherService.COMPONENT, i -> present && isForService(i), i -> service());
  }

  private static boolean isForService(Intent i) {
    ComponentName c = i.getComponent();
    return c != null ? c.equals(WeatherService.COMPONENT) : WeatherService.COMPONENT.getPackageName().equals(i.getPackage());
  }

  private static synchronized IBinder service() {
    if (service == null) service = new WeatherService();
    return service;
  }

  /** Between tests, with ExternalBinders.clear(): the weather of a launch, and nobody told of a change. */
  public static synchronized void reset() {
    registered = false;
    state = State.LAUNCH;
    if (service != null) service.close();
  }

  private static final String USAGE = "usage: watch weather [[hour 1-23|day 0-6] [CONDITION] [night CONDITION] [temp C] [high C] [low C]"
      + " [precip PCT] [uv N] | unit c|f | on | off | reset]";

  /** `watch weather ...`: sets the weather, or with nothing more answers what it is. */
  public static String command(String[] a) {
    if (a.length < 2 || !a[1].equals("weather")) return Answers.failed("error: " + USAGE);
    if (!present) return Answers.failed("error: only a watch has this weather (--device watch)");
    if (a.length == 2) return describe(state);
    State before = state, after;
    try {
      after = change(before, a);
    } catch (IllegalArgumentException e) {
      return Answers.failed("error: " + (e instanceof NumberFormatException || e.getMessage() == null ? USAGE : e.getMessage()));
    }
    state = after;
    WeatherService s;
    synchronized (Weather.class) {
      s = service;
    }
    if (s != null && !after.equals(before)) s.changed();
    return describe(after);
  }

  private static State change(State s, String[] a) {
    if (a.length == 3) {
      switch (a[2]) {
        case "reset":
          return State.LAUNCH;
        case "on", "off":
          return new State(a[2].equals("on"), s.fahrenheit, s.now, s.hours, s.days);
        default:
      }
    }
    if (a[2].equals("unit")) {
      if (a.length != 4 || !a[3].matches("[cf]")) throw new IllegalArgumentException(USAGE);
      return new State(s.available, a[3].equals("f"), s.now, s.hours, s.days);
    }
    boolean hour = a[2].equals("hour"), day = a[2].equals("day");
    if (!hour && !day) return new State(true, s.fahrenheit, forecast(a, 2, false).or(s.now), s.hours, s.days);
    if (a.length < 5) throw new IllegalArgumentException(USAGE);
    int n = Integer.parseInt(a[3]);
    if (n < (hour ? 1 : 0) || n >= (hour ? HOURS : DAYS)) throw new IllegalArgumentException(USAGE);
    Map<Integer, Forecast> all = new TreeMap<>(hour ? s.hours : s.days);
    all.put(n, forecast(a, 4, day).or(all.getOrDefault(n, Forecast.NONE)));
    return hour ? new State(true, s.fahrenheit, s.now, all, s.days) : new State(true, s.fahrenheit, s.now, s.hours, all);
  }

  /** The values from argument {@code i} on. A day alone has a high, a low and a night. */
  private static Forecast forecast(String[] a, int i, boolean day) {
    Forecast f = Forecast.NONE;
    while (i < a.length) {
      String key = a[i++];
      int condition = CONDITIONS.indexOf(key.toLowerCase(Locale.ROOT).replace('_', '-'));
      if (condition >= 0) {
        f = new Forecast(condition, null, null, null, null, null, null).or(f);
        continue;
      }
      if (!List.of("temp", "high", "low", "night", "precip", "uv").contains(key)) throw noCondition(key);
      if (i == a.length) throw new IllegalArgumentException(USAGE);
      String v = a[i++];
      Forecast one = switch (key) {
        case "temp" -> day ? null : new Forecast(null, null, degrees(v), null, null, null, null);
        case "high" -> day ? new Forecast(null, null, null, degrees(v), null, null, null) : null;
        case "low" -> day ? new Forecast(null, null, null, null, degrees(v), null, null) : null;
        case "night" -> day ? new Forecast(null, condition(v), null, null, null, null, null) : null;
        case "precip" -> new Forecast(null, null, null, null, null, whole(v, 100), null);
        default -> new Forecast(null, null, null, null, null, null, whole(v, 20));
      };
      if (one == null) {
        throw new IllegalArgumentException(day ? "a day has a high and a low, not a temp" : key + " is a day's: watch weather day 0 " + key + " " + v);
      }
      f = one.or(f);
    }
    return f;
  }

  private static int condition(String name) {
    int c = CONDITIONS.indexOf(name.toLowerCase(Locale.ROOT).replace('_', '-'));
    if (c < 0) throw noCondition(name);
    return c;
  }

  private static IllegalArgumentException noCondition(String name) {
    return new IllegalArgumentException("no condition " + name + ": one of " + String.join(", ", CONDITIONS));
  }

  private static float degrees(String v) {
    float f = Float.parseFloat(v);
    if (!(f >= -100 && f <= 100)) throw new IllegalArgumentException("degrees Celsius, -100 to 100: " + v);
    return f;
  }

  private static int whole(String v, int max) {
    int n = Integer.parseInt(v);
    if (n < 0 || n > max) throw new IllegalArgumentException("0 to " + max + ": " + v);
    return n;
  }

  private static String describe(State s) {
    String unit = s.fahrenheit ? "F" : "C";
    StringBuilder b = new StringBuilder("weather ").append(s.available ? "on" : "off");
    b.append(" now ").append(common(s.now)).append(" temp ").append(s.degrees(s.now.temp)).append(unit);
    for (int n : s.hours.keySet()) {
      b.append("; hour ").append(n).append(' ').append(common(s.hour(n))).append(" temp ").append(s.degrees(s.hour(n).temp)).append(unit);
    }
    TreeMap<Integer, Forecast> days = new TreeMap<>(s.days);
    days.putIfAbsent(0, Forecast.NONE);
    for (int n : days.keySet()) {
      Forecast d = s.day(n);
      b.append("; day ").append(n).append(' ').append(common(d)).append(" night ").append(name(d.night))
          .append(" high ").append(s.degrees(d.high)).append(unit).append(" low ").append(s.degrees(d.low)).append(unit);
    }
    return b.toString();
  }

  private static String common(Forecast f) {
    return name(f.condition) + " precip " + f.precip + " uv " + f.uv;
  }

  /** Tells a client that asked for updates, by the broadcast the watch's provider sends it. */
  static void tell(ComponentName client) {
    Application app = RuntimeEnvironment.getApplication();
    if (app != null) app.sendBroadcast(new Intent("com.google.wear.weather.WEATHER_DATA_UPDATED").setComponent(client));
  }
}
