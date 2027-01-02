package dev.apksim;

/** Display presets and custom sizes shared by the two local engines. */
public record DeviceProfile(String name, String kind, int widthDp, int heightDp, float density, int exactWidthPx, int exactHeightPx) {
  /** A device whose pixels are the dp times the density (0 = derive them). */
  DeviceProfile(String name, String kind, int widthDp, int heightDp, float density) {
    this(name, kind, widthDp, heightDp, density, 0, 0);
  }

  public static final java.util.List<DeviceProfile> PRESETS = java.util.List.of(
    new DeviceProfile("phone", "phone", 411, 891, 2f),
    new DeviceProfile("foldable", "foldable", 841, 701, 2f),
    new DeviceProfile("tablet", "tablet", 1280, 800, 2f),
    new DeviceProfile("desktop", "desktop", 1440, 900, 2f),
    new DeviceProfile("tv", "tv", 960, 540, 2f),  // 1080p at xhdpi, as Android TV reports it
    new DeviceProfile("watch", "watch", 227, 227, 2f),  // 454 px round, a Wear OS watch
    new DeviceProfile("wear", "watch", 227, 227, 2f),  // another name for the watch: Wear OS
    new DeviceProfile("watch-small", "watch", 192, 192, 2f),
    new DeviceProfile("watch-large", "watch", 240, 240, 2f),
    // Android Automotive's 1080p landscape head unit (1920x1080 px at 160 dpi): UI_MODE_TYPE_CAR, the automotive feature.
    new DeviceProfile("auto", "auto", 1920, 1080, 1f),
    // A headset's Home Space panel for an app that asks for no size, as the Android XR emulator's gives it (2048x1280 px).
    new DeviceProfile("xr", "xr", 1024, 640, 2f),
    // The screen of AI glasses, for an app of Jetpack Compose Glimmer alone (450x394 px, Glasses.java's); --glasses connects them to a phone.
    new DeviceProfile("glasses", "glasses", 450, 394, 1f),
    // Samsung's phones at the resolution they ship with (FHD+: the S25+ and Ultra panels are 1440x3120, scaled to
    // 1080x2340 unless the user picks WQHD+, which keeps the same dp), as Samsung sets them; not read from devices.
    new DeviceProfile("galaxy-s25", "phone", 384, 832, 450 / 160f, 1080, 2340),
    new DeviceProfile("galaxy-s25-plus", "phone", 384, 832, 450 / 160f, 1080, 2340),
    new DeviceProfile("galaxy-s25-ultra", "phone", 384, 832, 450 / 160f, 1080, 2340),
    new DeviceProfile("galaxy-a56", "phone", 411, 891, 420 / 160f, 1080, 2340)
  );

  public static DeviceProfile find(String name) {
    for (DeviceProfile d : PRESETS) if (d.name.equals(name)) return d;
    // WxHpx@Ndpi: pixels and dpi as `wm size` and `wm density` report them (1920x1080px@240dpi).
    java.util.regex.Matcher px = java.util.regex.Pattern.compile("(\\d+)x(\\d+)px@([\\d.]+)dpi").matcher(name);
    if (px.matches()) {
      float density = Float.parseFloat(px.group(3)) / 160f;
      int w = Math.round(Integer.parseInt(px.group(1)) / density);
      int h = Math.round(Integer.parseInt(px.group(2)) / density);
      if (w < 160 || h < 160 || density < 0.75f || density > 4f) throw new IllegalArgumentException("bad size: " + name);
      return new DeviceProfile(name, Math.min(w, h) < 600 ? "phone" : "tablet", w, h, density,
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
      return new DeviceProfile(name, Math.min(w, h) < 600 ? "phone" : "tablet", w, h, density);
    }
    return null;
  }

  // A WxHpx@Ndpi device keeps the pixels it was given: its dp rounds, and the window must be the display's size.
  public int widthPx() {
    return exactWidthPx > 0 ? exactWidthPx : Math.round(widthDp * density);
  }

  public int heightPx() {
    return exactHeightPx > 0 ? exactHeightPx : Math.round(heightDp * density);
  }

  /** Phones, foldables and tablets have a status bar and gesture navigation; desktop and TV have neither. */
  public boolean systemBars() {
    return !kind.equals("desktop") && !kind.equals("tv") && !kind.equals("watch") && !kind.equals("auto") && !kind.equals("xr")
        && !kind.equals("glasses");
  }

  /** A Wear OS watch: round screen, UI_MODE_TYPE_WATCH, no system bars of its own. */
  public boolean watch() {
    return kind.equals("watch");
  }

  /** Android Automotive: a landscape head unit, UI_MODE_TYPE_CAR, no phone system bars. */
  public boolean auto() {
    return kind.equals("auto");
  }

  public boolean tv() {
    return kind.equals("tv");
  }

  /** What `adb shell getprop ro.build.characteristics` says, which some apps read to pick a layout. */
  public String characteristics() {
    return switch (kind) {
      case "tablet", "desktop" -> "tablet";
      case "tv" -> "tv";
      case "watch" -> "watch";
      case "auto" -> "automotive";
      default -> "default";
    };
  }

}
