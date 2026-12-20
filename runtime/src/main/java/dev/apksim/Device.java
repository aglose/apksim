package dev.apksim;

import android.content.res.Configuration;
import android.content.res.Resources;
import android.util.DisplayMetrics;
import java.util.ArrayList;
import java.util.List;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.Bootstrap;

/**
 * Screen shapes selectable with --device and the `device` command: a preset name, or a custom size "WxH" in dp with
 * an optional "@density" (e.g. 1024x768@1.5). The kind decides what the app is told besides the size: a watch is round (UI_MODE_TYPE_WATCH); a TV has no
 * touchscreen, a D-pad and UI_MODE_TYPE_TELEVISION; desktop and TV have no status or navigation bar.
 */
record Device(String name, String kind, int widthDp, int heightDp, float density, int exactWidthPx, int exactHeightPx) {
  /** A device whose pixels are the dp times the density (0 = derive them). */
  Device(String name, String kind, int widthDp, int heightDp, float density) {
    this(name, kind, widthDp, heightDp, density, 0, 0);
  }

  private static final Device[] PRESETS = {
    new Device("phone", "phone", 411, 891, 2f),
    new Device("foldable", "foldable", 841, 701, 2f),
    new Device("tablet", "tablet", 1280, 800, 2f),
    new Device("desktop", "desktop", 1440, 900, 2f),
    new Device("tv", "tv", 960, 540, 2f),  // 1080p at xhdpi, as Android TV reports it
    new Device("watch", "watch", 227, 227, 2f),  // 454 px round, a Wear OS watch
    new Device("wear", "watch", 227, 227, 2f),  // another name for the watch: Wear OS
    new Device("watch-small", "watch", 192, 192, 2f),
    new Device("watch-large", "watch", 240, 240, 2f),
    // Android Automotive's 1080p landscape head unit (1920x1080 px at 160 dpi): UI_MODE_TYPE_CAR, the automotive feature.
    new Device("auto", "auto", 1920, 1080, 1f),
    // Samsung's phones at the resolution they ship with (FHD+: the S25+ and Ultra panels are 1440x3120, scaled to
    // 1080x2340 unless the user picks WQHD+, which keeps the same dp), as Samsung sets them; not read from devices.
    new Device("galaxy-s25", "phone", 384, 832, 450 / 160f, 1080, 2340),
    new Device("galaxy-s25-plus", "phone", 384, 832, 450 / 160f, 1080, 2340),
    new Device("galaxy-s25-ultra", "phone", 384, 832, 450 / 160f, 1080, 2340),
    new Device("galaxy-a56", "phone", 411, 891, 420 / 160f, 1080, 2340),
  };

  private static final Device[] ALL = all();

  private static Device[] all() {
    List<Device> l = new ArrayList<>(List.of(PRESETS));
    l.addAll(Fold.devices());  // pixel-10-pro-fold and the Galaxy Z devices, open: `fold` and --fold switch to the cover display
    return l.toArray(new Device[0]);
  }

  /** The device the app runs on now: --device at launch, then the `device` command or the Device Type menu. */
  private static volatile Device current;

  static Device current() {
    if (current == null) current = Fold.initial(named(System.getProperty("apksim.device", "phone")));
    return current;
  }

  /**
   * current() without fixing it: a standby's warm-up sets the device up before the launch's --device is known, and
   * must not leave its phone behind for the launch.
   */
  static Device peek() {
    Device d = current;
    return d != null ? d : Fold.initial(named(System.getProperty("apksim.device", "phone")));
  }

  /**
   * Whether the system's Configuration is this device's yet: Robolectric starts every Application with its own default (a
   * light phone), and the launch's qualifiers and --appearance are applied after Application.onCreate (Host.run; a
   * test's setup, SimRunner).
   */
  static volatile boolean configured;

  /** The system's Configuration; until it is the device's, the one it is about to have (but for --locale and --font-scale). */
  static Configuration configuration() {
    Configuration now = Resources.getSystem().getConfiguration();
    String q = System.getProperty("apksim.qualifiers");
    if (configured || q == null) return now;
    Configuration c = new Configuration();
    Bootstrap.applyQualifiers(q, RuntimeEnvironment.getApiLevel(), c, new DisplayMetrics());
    c.uiMode = c.uiMode & ~Configuration.UI_MODE_NIGHT_MASK
        | (DeviceSettings.launchesDark() ? Configuration.UI_MODE_NIGHT_YES : Configuration.UI_MODE_NIGHT_NO);
    return c;
  }

  static void setCurrent(Device d) {
    current = d;
  }

  static Device named(String name) {
    for (Device d : ALL) {
      if (d.name.equals(name)) return d;
    }
    // WxHpx@Ndpi: pixels and dpi as `wm size` and `wm density` report them (1920x1080px@240dpi).
    java.util.regex.Matcher px = java.util.regex.Pattern.compile("(\\d+)x(\\d+)px@([\\d.]+)dpi").matcher(name);
    if (px.matches()) {
      float density = Float.parseFloat(px.group(3)) / 160f;
      int w = Math.round(Integer.parseInt(px.group(1)) / density);
      int h = Math.round(Integer.parseInt(px.group(2)) / density);
      if (w < 160 || h < 160 || density < 0.75f || density > 4f) throw new IllegalArgumentException("bad size: " + name);
      return new Device(name, Math.min(w, h) < 600 ? "phone" : "tablet", w, h, density,
          Integer.parseInt(px.group(1)), Integer.parseInt(px.group(2)));
    }
    java.util.regex.Matcher m = java.util.regex.Pattern.compile("(\\d+)x(\\d+)(?:@([\\d.]+))?").matcher(name);
    if (m.matches()) {
      int w = Integer.parseInt(m.group(1));
      int h = Integer.parseInt(m.group(2));
      float density = m.group(3) == null ? 2f : Float.parseFloat(m.group(3));
      if (w < 160 || h < 160) throw new IllegalArgumentException("bad size " + name + ": " + w + "x" + h + " is below 160 dp");
      if (density < 0.75f || density > 4f) {
        // A density is a scale factor (1 = 160 dpi): a value such as 240 is probably dpi, so say what it would be.
        String hint = "";
        float scale = density / 160f;
        if (density > 4f && scale >= 0.75f && scale <= 4f) hint = " (a scale factor, not dpi: " + m.group(3) + " dpi is " + scale + ")";
        throw new IllegalArgumentException("bad size " + name + ": density " + m.group(3) + " is out of range 0.75-4" + hint);
      }
      // A custom size is a phone below 600 dp (the compact width class), otherwise a tablet: both have system bars.
      return new Device(name, Math.min(w, h) < 600 ? "phone" : "tablet", w, h, density);
    }
    throw new IllegalArgumentException("unknown device: " + name + " (" + names() + ", or WxH[@density] in dp, or WxHpx@Ndpi)");
  }

  static String names() {
    List<String> n = new ArrayList<>();
    for (Device d : ALL) n.add(d.name);
    return String.join(", ", n);
  }

  /** The same kind of device with another display size (the window resized, or `size`). */
  Device withSize(int wDp, int hDp) {
    return new Device(name, kind, wDp, hDp, density);
  }

  // A WxHpx@Ndpi device keeps the pixels it was given: its dp rounds, and the window must be the display's size.
  int widthPx() {
    return exactWidthPx > 0 ? exactWidthPx : Math.round(widthDp * density);
  }

  int heightPx() {
    return exactHeightPx > 0 ? exactHeightPx : Math.round(heightDp * density);
  }

  /** Phones, foldables and tablets have a status bar and gesture navigation; desktop and TV have neither. */
  boolean systemBars() {
    return !kind.equals("desktop") && !kind.equals("tv") && !kind.equals("watch") && !kind.equals("auto");
  }

  /** A Wear OS watch: round screen, UI_MODE_TYPE_WATCH, no system bars of its own. */
  boolean watch() {
    return kind.equals("watch");
  }

  /** Android Automotive: a landscape head unit, UI_MODE_TYPE_CAR, no phone system bars. */
  boolean auto() {
    return kind.equals("auto");
  }

  boolean tv() {
    return kind.equals("tv");
  }

  /** What `adb shell getprop ro.build.characteristics` says, which some apps read to pick a layout. */
  String characteristics() {
    return switch (kind) {
      case "tablet", "desktop" -> "tablet";
      case "tv" -> "tv";
      case "watch" -> "watch";
      case "auto" -> "automotive";
      default -> "default";
    };
  }

  /** The qualifiers the app starts with. */
  String qualifiers() {
    return withQualifiers("");
  }

  /**
   * The full qualifier string for this device, keeping from Robolectric's current one (RuntimeEnvironment.getQualifiers)
   * what is not the device's: the locale and layout direction before the size, and night mode. Everything else
   * (size, smallest width, size bucket, orientation, UI mode type, density, touchscreen, navigation) is this device's.
   * A full string, not "+...": there is no qualifier for the normal UI mode type, so leaving a TV only works by
   * leaving "television" out.
   */
  String withQualifiers(String previous) {
    int shortDp = Math.min(widthDp, heightDp);
    int longDp = Math.max(widthDp, heightDp);
    // Android's screen size buckets (Configuration.SCREENLAYOUT_SIZE_*), from the display in dp.
    String size = longDp >= 960 && shortDp >= 720 ? "xlarge" : longDp >= 640 && shortDp >= 480 ? "large"
        : longDp >= 470 && shortDp >= 320 ? "normal" : "small";
    String isLong = longDp * 3 / 5 >= shortDp - 1 ? "long" : "notlong";
    if (watch()) isLong = isLong + "-round";
    String orientation = widthDp > heightDp ? "land" : widthDp < heightDp ? "port" : "square";
    List<String> out = new ArrayList<>();
    String night = null;
    boolean beforeSize = true;
    for (String t : previous.isEmpty() ? new String[0] : previous.split("-")) {
      if (t.matches("(sw|w|h)\\d+dp")) beforeSize = false;
      if (beforeSize) out.add(t);
      if (t.matches("night|notnight")) night = t;
    }
    out.add(screen(shortDp, size, isLong, orientation));
    if (tv()) out.add("television");
    if (watch()) out.add("watch");
    if (auto()) out.add("car");
    if (night != null) out.add(night);
    out.add(density == 2f ? "xhdpi" : Math.round(density * 160) + "dpi");
    out.add(tv() ? "notouch" : "finger");
    out.add(tv() ? "dpad" : "nonav");
    return String.join("-", out);
  }

  private String screen(int shortDp, String size, String isLong, String orientation) {
    return "sw" + shortDp + "dp-w" + widthDp + "dp-h" + heightDp + "dp-" + size + "-" + isLong + "-" + orientation;
  }

  /** "phone 411x891 dp" */
  String describe() {
    return name + " " + widthDp + "x" + heightDp + " dp" + (density == 2f ? "" : " @" + density);
  }
}
