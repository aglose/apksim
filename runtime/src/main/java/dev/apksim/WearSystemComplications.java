package dev.apksim;

import android.app.Application;
import android.app.NotificationManager;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.drawable.Icon;
import android.icu.util.TimeZone;
import android.os.BatteryManager;
import android.os.Handler;
import android.os.Looper;
import android.text.format.DateFormat;
import android.util.PathParser;
import com.google.wear.services.complications.ComplicationData;
import com.google.wear.services.complications.ComplicationText;
import com.google.wear.services.complications.PlainComplicationText;
import com.google.wear.services.complications.TimeFormatComplicationText;
import dev.apksim.wear.WatchState;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.GregorianCalendar;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.TimeUnit;

/**
 * The complications a watch has itself, which a watch face can ask for by number (androidx's SystemDataSources) and the user
 * choose: the battery, the time and the date in some forms, unread notifications, the steps and the heart rate ({@link WatchState}). Each tells what the simulated watch says
 * elsewhere, in the types and the words of a Wear OS 6.1 emulator's own sources. Loaded when a slot of a watch face
 * ({@link WearWatchFaces}) is filled. docs/internals/wear-complications.md.
 */
final class WearSystemComplications {
  private static final List<String> SHORT = List.of("SHORT_TEXT");

  /** A source: its number for a watch face, and the types it has. */
  private enum Source {
    BATTERY(1, List.of("RANGED_VALUE", "SHORT_TEXT", "LONG_TEXT", "ICON")),
    DATE(2, SHORT),
    TIME(3, SHORT),
    STEPS(4, SHORT),
    WORLD_CLOCK(5, SHORT),
    NOTIFICATIONS(7, List.of("SHORT_TEXT", "ICON")),
    DAY_OF_WEEK(13, SHORT),
    DAY_AND_DATE(16, SHORT),
    HEART_RATE(17, List.of("SHORT_TEXT", "ICON"));

    final int number;
    final List<String> types;

    Source(int number, List<String> types) {
      this.number = number;
      this.types = types;
    }

    /** As the command has it. */
    String word() {
      return name().toLowerCase(Locale.ROOT).replace('_', '-');
    }
  }

  // Material's icons (Apache 2.0) on their 24x24 grid, but the globe.
  private static final String BATTERY = "M15.67,4H14V2h-4v2H8.33C7.6,4 7,4.6 7,5.33v15.33C7,21.4 7.6,22 8.33,22h7.33c0.74,0 1.34,-0.6 1.34,-1.33V5.33C17,4.6 16.4,4 15.67,4z";
  private static final String CALENDAR = "M20,3h-1V1h-2v2H7V1H5v2H4C2.9,3 2,3.9 2,5v16c0,1.1 0.9,2 2,2h16c1.1,0 2,-0.9 2,-2V5C22,3.9 21.1,3 20,3zM20,21H4V8h16V21z";
  private static final String CLOCK = "M11.99,2C6.47,2 2,6.48 2,12s4.47,10 9.99,10C17.52,22 22,17.52 22,12S17.52,2 11.99,2zM12,20c-4.42,0 -8,-3.58 -8,-8s3.58,-8 8,-8 8,3.58 8,8 -3.58,8 -8,8zM12.5,7H11v6l5.25,3.15 0.75,-1.23 -4.5,-2.67z";
  private static final String GLOBE = "M12,2a10,10 0 1,0 0,20a10,10 0 1,0 0,-20zM12,4a8,8 0 1,1 0,16a8,8 0 1,1 0,-16zM3,11h18v2h-18zM11,3h2v18h-2z";
  private static final String BELL = "M12,22c1.1,0 2,-0.9 2,-2h-4c0,1.1 0.89,2 2,2zM18,16v-5c0,-3.07 -1.64,-5.64 -4.5,-6.32V4c0,-0.83 -0.67,-1.5 -1.5,-1.5s-1.5,0.67 -1.5,1.5v0.68C7.63,5.36 6,7.92 6,11v5l-2,2v1h16v-1l-2,-2z";

  private static final String HEART = "M12,21.35l-1.45,-1.32C5.4,15.36 2,12.28 2,8.5 2,5.42 4.42,3 7.5,3c1.74,0 3.41,0.81 4.5,2.09C13.09,3.81 14.76,3 16.5,3 19.58,3 22,5.42 22,8.5c0,3.78 -3.4,6.86 -8.55,11.54L12,21.35z";

  private WearSystemComplications() {}

  /** Whether WORD is one of these sources. */
  static boolean has(String word) {
    return source(word) != null;
  }

  private static Source source(String word) {
    for (Source s : Source.values()) if (s.word().equals(word)) return s;
    return null;
  }

  /** The word for the source a watch face asks for by NUMBER, or null for one that is not here. */
  static String name(int number) {
    for (Source s : Source.values()) if (s.number == number) return s.word();
    return null;
  }

  /** All of them, as {@code battery RANGED_VALUE,SHORT_TEXT; ...}. */
  static String list() {
    StringBuilder b = new StringBuilder();
    for (Source s : Source.values()) {
      b.append(b.length() == 0 ? "" : "; ").append(s.word()).append(' ').append(String.join(",", s.types));
    }
    return b.toString();
  }

  /** As {@link WearComplications#forSlot}, with the type that {@link #typeForSlot} has found. */
  static WearComplications.Filled fill(Application app, String word, String type, Runnable changed) {
    return new Shown(app, source(word), type, changed);
  }

  /** As {@link WearComplications#typeForSlot}, which has the parameters. */
  static String typeForSlot(String word, String type, int[] accepted) {
    Source s = source(word);
    String asked = type == null ? null : type.toUpperCase(Locale.ROOT);
    if (asked != null && !s.types.contains(asked)) {
      throw new IllegalArgumentException(word + " has no " + asked + "; it has " + String.join(", ", s.types));
    }
    return WearComplications.fitting(word, s.types, asked, accepted);
  }

  /** The next look at what does not follow the clock, the user's 12 or 24 hours among it. `settle` does not wait for it, by the name of this class (Host.dueMessage). */
  private record Look(Shown at) implements Runnable {
    @Override
    public void run() {
      at.look();
    }
  }

  private static final class Shown extends WearComplications.Filled {
    /** How often the battery, the notifications, the wearer's values and the 12 or 24 hours are read: nothing in the runtime tells of a notification or a walk. */
    private static final long LOOK_MS = 1000;

    private final Source source;
    private final Handler main = new Handler(Looper.getMainLooper());
    /** The number that was seen last. NaN is one, for a heart rate without a reading. */
    private float seen = -1;

    Shown(Application app, Source source, String type, Runnable changed) {
      super(app, type, changed);
      this.source = source;
      // After the slot has it, which the caller sees to: CHANGED asks for the data at once.
      main.post(this::start);
    }

    private void start() {
      switch (source) {
        case BATTERY, NOTIFICATIONS, STEPS, HEART_RATE, TIME, WORLD_CLOCK -> look();
        // These follow the clock by themselves, in the watch face.
        case DATE -> time(dayOfMonth(), CALENDAR, "Date", best("MMM", "MM", "M"));
        case DAY_OF_WEEK -> time(day(), CALENDAR, "Day of the week", null);
        case DAY_AND_DATE -> time(monthAndDay(), CALENDAR, "Day and date", day());
      }
    }

    /** The user's choice on a watch, and until then New York, or London for who has New York's time. */
    private void worldClock() {
      TimeZone newYork = TimeZone.getTimeZone("America/New_York");
      boolean there = java.util.TimeZone.getDefault().getRawOffset() == newYork.getRawOffset();
      TimeZone zone = there ? TimeZone.getTimeZone("Europe/London") : newYork;
      show(new ComplicationData.Builder(number()).setIcon(icon(GLOBE)).setShortText(text(clock(), null, zone))
          .setShortTitle(plain(there ? "LON" : "NYC")).setContentDescription(text(clock(), "World clock ^1", zone)));
    }

    private int number() {
      return WearComplications.typeNumber(type);
    }

    private void show(ComplicationData.Builder data) {
      try {
        show(WearComplications.data(data.build(), WearTiles.hostClass("dev.apksim.tilehost.FaceClient").getClassLoader()));
      } catch (ClassNotFoundException e) {
        throw new IllegalStateException(e);  // the watch face has that class of the same file
      }
    }

    private void look() {
      main.postDelayed(new Look(this), LOOK_MS);
      float now = switch (source) {
        case BATTERY -> percent();
        case STEPS -> WatchState.steps();
        case HEART_RATE -> WatchState.heartRate();
        // They follow the clock by themselves too, but have the pattern of the user's 12 or 24 hours.
        case TIME, WORLD_CLOCK -> DateFormat.is24HourFormat(app) ? 24 : 12;
        default -> Notifications.allowed(app) ? app.getSystemService(NotificationManager.class).getActiveNotifications().length : 0;
      };
      if (Float.compare(now, seen) == 0 || now < 0) return;
      seen = now;
      switch (source) {
        case BATTERY -> battery(now);
        case STEPS -> steps((int) now);
        case HEART_RATE -> heartRate(now);
        case TIME -> time(clock(), CLOCK, null, monthAndDay());
        case WORLD_CLOCK -> worldClock();
        default -> unread((int) now);
      }
    }

    /** From the broadcast the app has it from too; -1 if there is none. */
    private static float percent() {
      Intent now = SystemBroadcasts.lastSticky(Intent.ACTION_BATTERY_CHANGED);
      return now == null ? -1 : 100f * now.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) / now.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
    }

    private void battery(float percent) {
      ComplicationText text = plain(String.format(Locale.getDefault(), "%d", Math.round(percent)));
      ComplicationText described = plain(String.format(Locale.getDefault(), "Battery: %d", Math.round(percent)));
      ComplicationData.Builder b = new ComplicationData.Builder(number()).setIcon(icon(BATTERY));
      switch (type) {
        case "LONG_TEXT" -> b.setLongText(described);
        case "SHORT_TEXT" -> b.setShortText(text);
        case "RANGED_VALUE" -> b.setShortText(text).setRangedValue(percent).setRangedMinValue(0).setRangedMaxValue(100);
        default -> {}
      }
      show(b.setContentDescription(described));
    }

    private void unread(int unread) {
      ComplicationData.Builder b = new ComplicationData.Builder(number()).setIcon(icon(BELL));
      if (type.equals("SHORT_TEXT")) b.setShortText(plain(String.valueOf(unread)));
      show(b.setContentDescription(plain(unread == 1 ? "1 unread notification" : unread + " unread notifications")));
    }

    private void steps(int steps) {
      show(new ComplicationData.Builder(number()).setShortText(plain(String.valueOf(steps))).setShortTitle(plain("Steps"))
          .setContentDescription(plain("Step count " + steps + " Steps")));
    }

    /** The emulator's own makes one up. Without a reading, as off the wrist, this one says so. */
    private void heartRate(float bpm) {
      ComplicationData.Builder b = new ComplicationData.Builder(number());
      if (type.equals("ICON")) {
        show(b.setIcon(icon(HEART)).setContentDescription(plain("Heart rate")));
        return;
      }
      String text = Float.isNaN(bpm) ? "--" : String.valueOf(Math.round(bpm));
      show(b.setShortText(plain(text)).setShortTitle(plain("BPM")).setContentDescription(plain(text)));
    }

    private void time(String format, String icon, String described, String title) {
      ComplicationData.Builder b = new ComplicationData.Builder(number()).setIcon(icon(icon)).setShortText(text(format, null, null));
      if (title != null) b.setShortTitle(text(title, null, null));
      if (described != null) b.setContentDescription(text(title == null ? format : format + " " + title, described + " ^1", null));
      show(b);
    }

    /** The time in FORMAT, in the place of ^1 in AROUND. */
    private static ComplicationText text(String format, String around, TimeZone zone) {
      return new TimeFormatComplicationText.Builder().setFormat(format).setStyle(1).setSurroundingText(around).setTimeZone(zone).build();
    }

    private static ComplicationText plain(String text) {
      return new PlainComplicationText(text);
    }

    private String clock() {
      if (DateFormat.is24HourFormat(app)) return best("HHmm");
      String half = DateFormat.getBestDateTimePattern(Locale.getDefault(), "hmm").replaceAll("[\\s\\u00a0\\u202f]", "");
      return fits(half) ? half : half.replace("a", "");
    }

    private static String dayOfMonth() {
      return best("dd", "d");
    }

    private static String day() {
      return best("EEE", "EEEEEE", "EEEEE");
    }

    private static String monthAndDay() {
      return best("MMMd", "MMd", "Md");
    }

    /** The user's language's pattern for the first of SKELETONS that is short enough at any time, or for the last. */
    private static String best(String... skeletons) {
      String pattern = null;
      for (String s : skeletons) {
        // The JDK's SimpleDateFormat, which writes the text out in the end, does not know c, a day of the week that stands alone.
        pattern = DateFormat.getBestDateTimePattern(Locale.getDefault(), s).replace('c', 'E');
        if (fits(pattern)) break;
      }
      return pattern;
    }

    /** A short text has seven characters. */
    private static boolean fits(String pattern) {
      SimpleDateFormat format = new SimpleDateFormat(pattern, Locale.getDefault());
      long at = new GregorianCalendar(2021, 0, 1, 1, 1).getTimeInMillis();
      // Every month, day of the week and hour comes by.
      for (int i = 0; i < 24; i++, at += TimeUnit.DAYS.toMillis(15) + TimeUnit.HOURS.toMillis(1)) {
        if (format.format(new Date(at)).length() > 7) return false;
      }
      return true;
    }

    /** White on nothing: a watch face gives it its own colour. */
    private static Icon icon(String path) {
      Bitmap b = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888);
      Canvas c = new Canvas(b);
      c.scale(2, 2);
      Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
      p.setColor(Color.WHITE);
      c.drawPath(PathParser.createPathFromPathData(path), p);
      return Icon.createWithBitmap(b);
    }

    @Override
    void end() {
      main.removeCallbacksAndMessages(null);
    }

    @Override
    String status() {
      return source.word() + " " + type + (data() == null ? " loading" : " shown" + describe());
    }
  }
}
