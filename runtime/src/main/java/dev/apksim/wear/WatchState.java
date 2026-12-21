package dev.apksim.wear;

import com.google.android.wearable.compat.WearableActivityController;
import com.google.wear.services.ambient.AmbientManager;
import dev.apksim.SimClock;
import java.util.Locale;

/**
 * Unified watch-specific dynamic state (burn-in protection, low-bit ambient, off-body/wrist state,
 * unread notifications, step goal, and weather) coordinated over existing {@code Sensors},
 * {@code SimClock}, and {@code BatteryManager} without duplicating state or adding polling threads.
 */
public final class WatchState {
  public record WeatherData(
      String condition,
      float tempC,
      float feelsLikeC,
      float highC,
      float lowC,
      int humidity,
      int uvIndex,
      String location,
      long updatedMs) {}

  private static volatile boolean ambient;
  private static volatile boolean burnInProtection;
  private static volatile boolean lowBitAmbient;
  private static volatile boolean offBody;
  private static volatile int unreadNotifications;
  private static volatile int stepGoal = 10_000;
  private static volatile WeatherData weather =
      new WeatherData("SUNNY", 21.0f, 21.0f, 24.0f, 15.0f, 45, 3, "Mountain View", 0L);

  private WatchState() {}

  public static boolean ambient() {
    return ambient;
  }

  public static boolean burnInProtection() {
    return burnInProtection;
  }

  public static boolean lowBitAmbient() {
    return lowBitAmbient;
  }

  public static boolean offBody() {
    return offBody;
  }

  public static int unreadNotifications() {
    return unreadNotifications;
  }

  public static int stepGoal() {
    return stepGoal;
  }

  public static WeatherData weather() {
    return weather;
  }

  /** Unified ambient transition driving both legacy WearableActivityController and modern AmbientManager. */
  public static boolean setAmbient(boolean on, boolean burnIn, boolean lowBit) {
    ambient = on;
    burnInProtection = burnIn;
    lowBitAmbient = lowBit;
    boolean legacyTold = WearableActivityController.setAmbient(on, burnIn, lowBit);
    boolean modernTold = AmbientManager.dispatchAmbient(on, burnIn, lowBit);
    return legacyTold || modernTold;
  }

  public static void reset() {
    ambient = false;
    burnInProtection = false;
    lowBitAmbient = false;
    offBody = false;
    unreadNotifications = 0;
    stepGoal = 10_000;
    weather = new WeatherData("SUNNY", 21.0f, 21.0f, 24.0f, 15.0f, 45, 3, "Mountain View", 0L);
    AmbientManager.reset();
  }

  /** Control command: {@code watch state ... | watch weather ...}. */
  public static String command(String[] a) {
    if (a.length < 2) {
      return formatState();
    }
    switch (a[1]) {
      case "state" -> {
        for (int i = 2; i < a.length; i++) {
          switch (a[i]) {
            case "offbody" -> {
              if (i + 1 >= a.length) return "error: usage: watch state offbody on|off";
              offBody = parseBool(a[++i]);
            }
            case "burnin" -> {
              if (i + 1 >= a.length) return "error: usage: watch state burnin on|off";
              burnInProtection = parseBool(a[++i]);
            }
            case "lowbit" -> {
              if (i + 1 >= a.length) return "error: usage: watch state lowbit on|off";
              lowBitAmbient = parseBool(a[++i]);
            }
            case "unread" -> {
              if (i + 1 >= a.length) return "error: usage: watch state unread N";
              unreadNotifications = Math.max(0, Integer.parseInt(a[++i]));
            }
            case "stepgoal" -> {
              if (i + 1 >= a.length) return "error: usage: watch state stepgoal N";
              stepGoal = Math.max(0, Integer.parseInt(a[++i]));
            }
            default -> {
              return "error: unknown watch state field: " + a[i];
            }
          }
        }
        return formatState();
      }
      case "weather" -> {
        WeatherData cur = weather;
        String condition = cur.condition();
        float temp = cur.tempC();
        float feels = cur.feelsLikeC();
        float high = cur.highC();
        float low = cur.lowC();
        int humidity = cur.humidity();
        int uv = cur.uvIndex();
        String location = cur.location();
        for (int i = 2; i < a.length; i++) {
          switch (a[i]) {
            case "condition" -> {
              if (i + 1 >= a.length) return "error: usage: watch weather condition NAME";
              condition = a[++i].toUpperCase(Locale.ROOT);
            }
            case "temp" -> {
              if (i + 1 >= a.length) return "error: usage: watch weather temp C";
              temp = Float.parseFloat(a[++i]);
              feels = temp;
            }
            case "feels" -> {
              if (i + 1 >= a.length) return "error: usage: watch weather feels C";
              feels = Float.parseFloat(a[++i]);
            }
            case "high" -> {
              if (i + 1 >= a.length) return "error: usage: watch weather high C";
              high = Float.parseFloat(a[++i]);
            }
            case "low" -> {
              if (i + 1 >= a.length) return "error: usage: watch weather low C";
              low = Float.parseFloat(a[++i]);
            }
            case "humidity" -> {
              if (i + 1 >= a.length) return "error: usage: watch weather humidity PCT";
              humidity = Integer.parseInt(a[++i]);
            }
            case "uv" -> {
              if (i + 1 >= a.length) return "error: usage: watch weather uv N";
              uv = Integer.parseInt(a[++i]);
            }
            case "location" -> {
              if (i + 1 >= a.length) return "error: usage: watch weather location NAME";
              location = a[++i].replace('_', ' ');
            }
            default -> {
              return "error: unknown watch weather field: " + a[i];
            }
          }
        }
        weather = new WeatherData(condition, temp, feels, high, low, humidity, uv, location, SimClock.currentTimeMillis());
        return formatWeather();
      }
      default -> {
        return "error: usage: watch state [offbody|burnin|lowbit|unread|stepgoal ...] | watch weather [condition|temp|high|low|humidity|uv|location ...]";
      }
    }
  }

  private static boolean parseBool(String s) {
    return "on".equalsIgnoreCase(s) || "true".equalsIgnoreCase(s) || "1".equals(s);
  }

  public static String formatState() {
    return String.format(
        Locale.ROOT,
        "ambient=%s burnin=%s lowbit=%s offbody=%s unread=%d stepgoal=%d",
        ambient, burnInProtection, lowBitAmbient, offBody, unreadNotifications, stepGoal);
  }

  public static String formatWeather() {
    WeatherData w = weather;
    return String.format(
        Locale.ROOT,
        "condition=%s temp=%.1fC feels=%.1fC high=%.1fC low=%.1fC humidity=%d%% uv=%d location=%s",
        w.condition(), w.tempC(), w.feelsLikeC(), w.highC(), w.lowC(), w.humidity(), w.uvIndex(), w.location());
  }
}
