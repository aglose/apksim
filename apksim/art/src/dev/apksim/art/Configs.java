package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/** Configuration, DisplayMetrics, Display and its modes, WindowMetrics, DisplayManager, UiModeManager and LocaleManager. */
final class Configs {
  static final String CONFIG = "Landroid/content/res/Configuration;", METRICS = "Landroid/util/DisplayMetrics;", DISPLAY = "Landroid/view/Display;",
      MODE = "Landroid/view/Display$Mode;", MANAGER = "Landroid/hardware/display/DisplayManager;", WINDOW = "Landroid/view/WindowManager;",
      BOUNDS = "Landroid/view/WindowMetrics;", UI = "Landroid/app/UiModeManager;", LOCALES = "Landroid/app/LocaleManager;",
      HDR = "Landroid/view/Display$HdrCapabilities;", PRODUCT = "Landroid/hardware/display/DeviceProductInfo;",
      EDID = "Landroid/hardware/display/DeviceProductInfo$EdidStructureMetadata;";
  private static final String SCREEN_NAME = "Built-in Screen";
  private static final String S = "Ljava/lang/String;", LOCALE = "Ljava/util/Locale;", RES = "Landroid/content/res/Resources;",
      POINT = "Landroid/graphics/Point;", RECT = "Landroid/graphics/Rect;", LISTENER = "Landroid/hardware/display/DisplayManager$DisplayListener;";
  static final int DPI = 320, UNSET_WEIGHT = Integer.MAX_VALUE;

  /** Fields in the order compareTo looks at them, with the ActivityInfo.CONFIG_* bits diff reports. */
  private static final Object[][] FIELDS = {{"fontScale", 0x40000000}, {"mcc", 1}, {"mnc", 2}, {"grammaticalGender", 0x8000},
      {"touchscreen", 8}, {"keyboard", 0x10},
      {"keyboardHidden", 0x20}, {"hardKeyboardHidden", 0x20}, {"navigation", 0x40}, {"navigationHidden", 0x20}, {"orientation", 0x80},
      {"colorMode", 0x4000}, {"screenLayout", 0x100}, {"uiMode", 0x200}, {"screenWidthDp", 0x400}, {"screenHeightDp", 0x400},
      {"smallestScreenWidthDp", 0x800}, {"densityDpi", 0x1000}, {"fontWeightAdjustment", 0x10000000}};

  private final Vm vm;
  private final Obj shared, metrics;
  private record Listener(Object handler, Object executor, long events) {}
  private final Map<Object, Listener> listeners = java.util.Collections.synchronizedMap(new java.util.IdentityHashMap<>());
  private int displayWidth, displayHeight, displayDpi, rotation;
  private Object languages; // LocaleManager.setOverrideLocaleConfig
  private List<Locale> override = List.of(); // LocaleManager.setApplicationLocales
  private volatile ResConfig wanted;

  private Configs(Vm vm) {
    this.vm = vm;
    shared = vm.allocate(CONFIG);
    metrics = vm.allocate(METRICS);
    refresh();
  }

  static Configs of(Vm vm) { return vm.state(Configs.class, Configs::new); }

  /** The app's configuration, after the device or the app changed something in it. Returns the CONFIG_* bits of the change. */
  synchronized int refresh() {
    Map<String, Object> before = shared.fields, now = new HashMap<>();
    int width = vm.framework.width, height = vm.framework.height, dp = Math.round(width * 160f / vm.framework.dpi), high = Math.round(height * 160f / vm.framework.dpi);
    boolean tv = vm.framework.tv;
    now.put("fontScale", Float.floatToIntBits(vm.framework.fontScale));
    now.put("fontWeightAdjustment", 0);
    now.put("grammaticalGender", 0);
    now.put("touchscreen", tv ? 1 : 3);
    now.put("keyboard", 1);
    now.put("keyboardHidden", tv ? 1 : 1);
    now.put("hardKeyboardHidden", 2);
    now.put("navigation", tv ? 2 : 1);
    now.put("navigationHidden", tv ? 1 : 2);
    now.put("orientation", width > height ? 2 : 1);
    now.put("colorMode", 5); // no wide gamut, no high dynamic range
    now.put("uiMode", (vm.framework.context.nightMode == 2 ? 32 : 16) | vm.framework.modeType());
    now.put("screenWidthDp", dp);
    now.put("screenHeightDp", high);
    now.put("smallestScreenWidthDp", Math.min(dp, high));
    now.put("densityDpi", vm.framework.dpi);
    List<Locale> locales = override.isEmpty() ? List.of(vm.resources.locale()) : override;
    now.put("locales", locales);
    int shorter = Math.min(dp, high), longer = Math.max(dp, high);
    int size = shorter >= 720 && longer >= 960 ? 4 : shorter >= 480 && longer >= 640 ? 3 : longer >= 470 ? 2 : 1;
    now.put("screenLayout", size | (longer * 3 / 5 >= shorter - 1 ? 0x20 : 0x10) | direction(vm, locales) | (vm.framework.profile.watch() ? 0x200 : 0x100));
    shared.fields = now;
    setMetrics(metrics);
    Resources.units(units(shared));
    wanted = settings(now, null);
    if (displayWidth != width || displayHeight != height || displayDpi != vm.framework.dpi || rotation != vm.framework.rotation) {
      displayWidth = width;
      displayHeight = height;
      displayDpi = vm.framework.dpi;
      rotation = vm.framework.rotation;
      displayChanged();
    }
    return before == null ? 0 : diff(before, now);
  }

  private static int direction(Vm vm, List<Locale> locales) { return !locales.isEmpty() && rtl(vm, locales.get(0)) ? 0x80 : 0x40; }
  private static boolean rtl(Vm vm, Locale locale) { return vm.framework.forcedRtl() || !java.awt.ComponentOrientation.getOrientation(locale).isLeftToRight(); }

  String description() { return text(shared.fields); }
  void language(String tag) {
    Locale system;
    try { system = new Locale.Builder().setLanguageTag(tag.replace('_', '-')).build(); }
    catch (java.util.IllformedLocaleException e) { throw new IllegalArgumentException("invalid locale " + tag); }
    if (system.getLanguage().isEmpty()) throw new IllegalArgumentException("invalid locale " + tag);
    vm.resources.system(system);
    if (override.isEmpty()) {
      vm.resources.locale(system);
      Locale.setDefault(system);
    }
  }

  Obj shared() { return shared; }
  Obj metrics() { return metrics; }
  ResConfig wanted() { return wanted; }
  Locale locale() { return locales(shared.fields).get(0); }

  @SuppressWarnings("unchecked")
  private static List<Locale> locales(Map<String, Object> fields) { return (List<Locale>) fields.getOrDefault("locales", List.of()); }

  private static int value(Map<String, Object> fields, String name) { return (int) fields.getOrDefault(name, 0); }

  Locale resourceLocale(Map<String, Object> f, Resources.Assets set) {
    List<Locale> locales = locales(f);
    if (locales.size() > 1) return supported(locales, vm.resources.languages(set));
    return locales.isEmpty() ? vm.resources.locale() : locales.get(0);
  }

  /** What resource selection asks for with these values. */
  private ResConfig settings(Map<String, Object> f, Resources.Assets set) {
    int keys = value(f, "keyboardHidden") == 2 ? 2 : value(f, "hardKeyboardHidden") == 2 ? 3 : 1;
    return ResConfig.of(resourceLocale(f, set), value(f, "orientation"), value(f, "touchscreen"), value(f, "densityDpi"),
        value(f, "keyboard"), value(f, "navigation"), keys | value(f, "navigationHidden") << 2, vm.framework.width, vm.framework.height,
        value(f, "screenLayout") & 255, value(f, "uiMode"), value(f, "smallestScreenWidthDp"), value(f, "screenWidthDp"), value(f, "screenHeightDp"),
        value(f, "colorMode"), value(f, "mcc"), value(f, "mnc"));
  }

  /** Of the languages the user prefers, the first that the resources have. English counts as one they do. */
  private static Locale supported(List<Locale> wanted, Set<String> have) {
    for (Locale l : wanted) {
      String language = l.getLanguage();
      if (language.equals("en") || have.stream().anyMatch(h -> h.equals(language) || h.startsWith(language + "-"))) return l;
    }
    return wanted.get(0);
  }

  /** The configuration of a context made for another one, as resource selection sees it with these APKs, or the app's own. */
  ResConfig settings(Obj config, Resources.Assets set) { return settings(config.fields, set); }

  /** The shared configuration with another laid over it. */
  Obj overlay(Obj base, Obj delta) {
    Obj made = vm.allocate(CONFIG);
    made.fields = new HashMap<>((base == null ? shared : base).fields);
    update(vm, made, (Obj) Objects.requireNonNull(delta));
    return made;
  }

  /** Resources.updateConfiguration: the app changes its own configuration in place. */
  synchronized void change(Obj config) {
    if (config == null) return;
    if (config != shared) update(vm, shared, config);
    List<Locale> locales = locales(shared.fields);
    if (!locales.isEmpty()) vm.resources.locale(locales.get(0));
    int mode = value(shared.fields, "uiMode") & 48;
    if (mode != 0) vm.framework.context.nightMode = mode == 32 ? 2 : 1;
    wanted = settings(shared.fields, null);
    Resources.units(units(shared));
    metrics.fields = metrics(units(shared)).fields;
  }

  /** The pixel sizes a configuration asks for. */
  static Resources.Units units(Obj config) {
    int dpi = value(config.fields, "densityDpi");
    float font = Float.intBitsToFloat(value(config.fields, "fontScale"));
    return Resources.Units.of(dpi == 0 ? DPI : dpi, font == 0 ? 1 : font);
  }

  Obj metrics(Resources.Units units) {
    Obj made = vm.allocate(METRICS);
    setMetrics(made);
    made.fields.put("density", Float.floatToIntBits(units.dp()));
    made.fields.put("scaledDensity", Float.floatToIntBits(units.sp()));
    made.fields.put("densityDpi", units.dpi());
    made.fields.put("xdpi", Float.floatToIntBits(units.dpi()));
    made.fields.put("ydpi", Float.floatToIntBits(units.dpi()));
    return made;
  }

  private void setMetrics(Obj into) {
    Map<String, Object> f = new HashMap<>();
    int density = Float.floatToIntBits(vm.framework.dpi / 160f), dpi = Float.floatToIntBits(vm.framework.dpi);
    f.put("widthPixels", vm.framework.width);
    f.put("heightPixels", vm.framework.height);
    f.put("density", density);
    f.put("scaledDensity", Float.floatToIntBits(vm.framework.fontScale * vm.framework.dpi / 160f));
    f.put("densityDpi", vm.framework.dpi);
    f.put("xdpi", dpi);
    f.put("ydpi", dpi);
    into.fields = f;
  }

  // Configuration

  private static Map<String, Object> blank(boolean defaults) {
    Map<String, Object> f = new HashMap<>();
    if (defaults) f.put("fontScale", Float.floatToIntBits(1));
    f.put("fontWeightAdjustment", UNSET_WEIGHT);
    f.put("grammaticalGender", -1);
    return f;
  }

  private static boolean defined(String name, int value) {
    return switch (name) {
      case "fontWeightAdjustment" -> value != UNSET_WEIGHT;
      case "grammaticalGender" -> value != -1; // zero explicitly clears an inherited gender
      default -> value != 0;
    };
  }

  static int grammaticalGender(Obj config) {
    int gender = value(config.fields, "grammaticalGender");
    return gender == -1 ? 0 : gender;
  }

  private static int diff(Map<String, Object> own, Map<String, Object> other) {
    int mask = 0;
    for (Object[] field : FIELDS) {
      String name = (String) field[0];
      int a = value(own, name), b = value(other, name);
      if (name.equals("screenLayout")) {
        if ((b & 0xc0) != 0 && ((a ^ b) & 0xc0) != 0) mask |= 0x2000;
        if ((b & ~0xc0) != 0 && ((a ^ b) & ~0xc0) != 0) mask |= 0x100;
      } else if (defined(name, b) && a != b) mask |= (int) field[1];
    }
    List<Locale> locales = locales(other);
    if (!locales.isEmpty() && !locales.equals(locales(own))) mask |= 4 | 0x2000;
    return mask;
  }

  private static int update(Vm vm, Obj into, Obj delta) {
    Map<String, Object> f = into.fields, d = delta.fields;
    int changed = diff(f, d);
    for (Object[] field : FIELDS) {
      String name = (String) field[0];
      int value = value(d, name), old = value(f, name);
      if (!defined(name, value)) continue;
      if (name.equals("uiMode")) value = ((value & 15) != 0 ? value & 15 : old & 15) | ((value & 48) != 0 ? value & 48 : old & 48);
      if (name.equals("screenLayout")) for (int mask : new int[]{15, 0x30, 0xc0, 0x300}) if ((value & mask) == 0) value |= old & mask;
      f.put(name, value);
    }
    if (!locales(d).isEmpty()) {
      f.put("locales", locales(d));
      // setLayoutDirection can explicitly override the direction inferred by setLocale.
      if ((value(d, "screenLayout") & 0xc0) == 0)
        f.put("screenLayout", value(f, "screenLayout") & ~0xc0 | direction(vm, locales(d)));
    }
    return changed;
  }

  private static int compare(Map<String, Object> a, Map<String, Object> b) {
    for (Object[] field : FIELDS) {
      String name = (String) field[0];
      int by = name.equals("fontScale") ? Float.compare(Float.intBitsToFloat(value(a, name)), Float.intBitsToFloat(value(b, name)))
          : Integer.compare(value(a, name), value(b, name));
      if (by != 0) return by;
      if (name.equals("mnc") && !locales(a).equals(locales(b))) {
        List<Locale> x = locales(a), y = locales(b);
        if (x.isEmpty() || y.isEmpty()) return x.isEmpty() ? 1 : -1;
        by = x.toString().compareTo(y.toString());
        if (by != 0) return by;
      }
    }
    return 0;
  }

  private static String text(Map<String, Object> f) {
    int size = value(f, "screenLayout"), mode = value(f, "uiMode");
    StringBuilder out = new StringBuilder("{").append(Float.intBitsToFloat(value(f, "fontScale"))).append(' ');
    out.append(value(f, "mcc") == 0 ? "?mcc" : value(f, "mcc") + "mcc").append(value(f, "mnc") == 0 ? "?mnc" : value(f, "mnc") + "mnc");
    out.append(locales(f).isEmpty() ? " ?localeList" : " " + locales(f).toString().replace(" ", ""));
    out.append(switch (size & 0xc0) { case 0x40 -> " ldltr"; case 0x80 -> " ldrtl"; default -> " ?layoutDir"; });
    for (String[] name : new String[][]{{"smallestScreenWidthDp", "sw", "swdp"}, {"screenWidthDp", "w", "wdp"}, {"screenHeightDp", "h", "hdp"}})
      out.append(value(f, name[0]) == 0 ? " ?" + name[2] : " " + name[1] + value(f, name[0]) + "dp");
    out.append(value(f, "densityDpi") == 0 ? " ?density" : " " + value(f, "densityDpi") + "dpi");
    out.append(switch (size & 15) { case 0 -> " ?lsize"; case 1 -> " smll"; case 2 -> " nrml"; case 3 -> " lrg"; case 4 -> " xlrg"; default -> " layoutSize=" + (size & 15); });
    out.append(switch (size & 0x30) { case 0 -> " ?long"; case 0x20 -> " long"; default -> ""; });
    out.append(switch (value(f, "orientation")) { case 0 -> " ?orien"; case 1 -> " port"; case 2 -> " land"; default -> " orien=" + value(f, "orientation"); });
    out.append(switch (mode & 15) { case 0 -> " ?uimode"; case 1 -> ""; case 4 -> " television"; default -> " uimode=" + (mode & 15); });
    out.append(switch (mode & 48) { case 0 -> " ?night"; case 32 -> " night"; default -> ""; });
    out.append(switch (value(f, "touchscreen")) { case 0 -> " ?touch"; case 1 -> " -touch"; case 3 -> " finger"; default -> " touch=" + value(f, "touchscreen"); });
    return out.append("}").toString();
  }

  private Object config(String method, Obj self, Object[] a) {
    if (method.startsWith("<init>")) {
      if (a.length == 0) self.fields = blank(false); else self.fields = new HashMap<>(((Obj) Objects.requireNonNull(a[0])).fields);
      return null;
    }
    if (method.startsWith("needNewResources(")) return ((int) a[0] & ((int) a[1] | 0x40000000)) != 0 ? 1 : 0;
    if (method.startsWith("generateDelta(")) {
      Obj delta = vm.construct(CONFIG);
      Map<String, Object> from = ((Obj) a[0]).fields, to = ((Obj) a[1]).fields;
      for (Object[] field : FIELDS) if (value(from, (String) field[0]) != value(to, (String) field[0])) delta.fields.put((String) field[0], value(to, (String) field[0]));
      if (!locales(from).equals(locales(to))) delta.fields.put("locales", locales(to));
      return delta;
    }
    if (self == null) return Platform.MISSING;
    Map<String, Object> f = self.fields;
    Obj other = a.length == 1 && a[0] instanceof Obj o && o.type.equals(CONFIG) ? o : null;
    int layout = value(f, "screenLayout");
    switch (method) {
      case "setToDefaults()V" -> self.fields = blank(true);
      case "setTo(" + CONFIG + ")V" -> self.fields = new HashMap<>(Objects.requireNonNull(other).fields);
      case "updateFrom(" + CONFIG + ")I" -> { return update(vm, self, Objects.requireNonNull(other)); }
      case "diff(" + CONFIG + ")I" -> { return diff(f, Objects.requireNonNull(other).fields); }
      case "compareTo(" + CONFIG + ")I", "compareTo(Ljava/lang/Object;)I" -> { return compare(f, Objects.requireNonNull(other).fields); }
      case "equals(" + CONFIG + ")Z", "equals(Ljava/lang/Object;)Z" -> { return other != null && compare(f, other.fields) == 0 ? 1 : 0; }
      case "hashCode()I" -> { Map<String, Object> set = new HashMap<>(f); set.values().removeIf(v -> v.equals(0)); return set.hashCode(); }
      case "toString()" + S -> { return text(f); }
      case "describeContents()I" -> { return 0; }
      case "getLocales()" + Locales.TYPE -> { return Locales.of(vm, locales(f)); }
      case "setLocale(" + LOCALE + ")V" -> setLocales(vm, f, a[0] == null ? List.of() : List.of((Locale) Interpreter.identity(a[0])));
      case "setLocales(" + Locales.TYPE + ")V" -> setLocales(vm, f, a[0] == null ? List.of() : Locales.list((Obj) a[0]));
      case "setLayoutDirection(" + LOCALE + ")V" -> f.put("screenLayout", layout & ~0xc0 | (rtl(vm, (Locale) Interpreter.identity(a[0])) ? 0x80 : 0x40));
      case "getLayoutDirection()I" -> { return (layout & 0xc0) == 0x80 ? 1 : 0; }
      case "isLayoutSizeAtLeast(I)Z" -> { return (layout & 15) != 0 && (layout & 15) >= (int) a[0] ? 1 : 0; }
      case "isNightModeActive()Z" -> { return (value(f, "uiMode") & 48) == 32 ? 1 : 0; }
      case "isScreenRound()Z" -> { return (layout & 0x300) == 0x200 ? 1 : 0; }
      case "isScreenHdr()Z" -> { return (value(f, "colorMode") & 12) == 8 ? 1 : 0; }
      case "isScreenWideColorGamut()Z" -> { return (value(f, "colorMode") & 3) == 2 ? 1 : 0; }
      case "getGrammaticalGender()I" -> { return grammaticalGender(self); }
      case "setGrammaticalGender(I)V" -> f.put("grammaticalGender", a[0]);
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static void setLocales(Vm vm, Map<String, Object> f, List<Locale> locales) {
    f.put("locales", locales);
    f.put("screenLayout", value(f, "screenLayout") & ~0xc0 | direction(vm, locales));
  }

  // Fields

  static Object field(Vm vm, FieldRef f, Object receiver) {
    if (!f.owner().equals(CONFIG) && !f.owner().equals(METRICS)) return Platform.MISSING;
    if (receiver == null) return switch (f.name()) {
      case "DENSITY_DEVICE_STABLE" -> vm.framework.dpi;
      case "EMPTY" -> vm.construct(CONFIG);
      default -> Platform.MISSING;
    };
    Map<String, Object> fields = ((Obj) receiver).fields;
    if (f.name().equals("locale")) return fields == null || locales(fields).isEmpty() ? null : locales(fields).get(0);
    return fields == null ? 0 : fields.getOrDefault(f.name(), 0);
  }

  static boolean put(FieldRef f, Obj self, Object value) {
    if (!f.owner().equals(CONFIG) && !f.owner().equals(METRICS)) return false;
    if (f.name().equals("locale")) self.fields.put("locales", Vm.ref(value) == null ? List.of() : List.of((Locale) Interpreter.identity(value)));
    else self.fields.put(f.name(), value);
    return true;
  }

  // Displays

  private Object metrics(String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>()V" -> self.fields = new HashMap<>();
      case "setTo(" + METRICS + ")V" -> self.fields = new HashMap<>(((Obj) a[0]).fields);
      case "setToDefaults()V" -> {
        setMetrics(self);
        self.fields.put("widthPixels", 0);
        self.fields.put("heightPixels", 0);
      }
      case "equals(" + METRICS + ")Z", "equals(Ljava/lang/Object;)Z" -> { return a[0] instanceof Obj o && o.type.equals(METRICS) && o.fields.equals(self.fields) ? 1 : 0; }
      case "hashCode()I" -> { return value(self.fields, "widthPixels") * value(self.fields, "heightPixels") * value(self.fields, "densityDpi"); }
      case "toString()" + S -> {
        Map<String, Object> f = self.fields;
        return "DisplayMetrics{density=" + real(f, "density") + ", width=" + value(f, "widthPixels") + ", height=" + value(f, "heightPixels")
            + ", scaledDensity=" + real(f, "scaledDensity") + ", xdpi=" + real(f, "xdpi") + ", ydpi=" + real(f, "ydpi") + "}";
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static float real(Map<String, Object> f, String name) { return Float.intBitsToFloat(value(f, name)); }

  private Object size(Object point, int width, int height) { return vm.call(Objects.requireNonNull(point), "set", "(II)V", width, height); }

  private Object display(String method, Object[] a) {
    int width = vm.framework.width, height = vm.framework.height;
    float hz = vm.framework.displayHz;
    int rate = Float.floatToIntBits(hz);
    return switch (method) {
      case "getDisplayId()I" -> 0;
      case "getRotation()I", "getOrientation()I" -> vm.framework.rotation;
      case "getName()" + S -> SCREEN_NAME;
      case "getDeviceProductInfo()" + PRODUCT -> vm.framework.context.instance(PRODUCT);
      case "getFlags()I" -> 2 | 1 | 128; // secure, supports protected buffers, trusted
      case "getState()I" -> 2; // on
      case "isValid()Z", "isInternal()Z" -> 1;
      case "isHdr()Z", "isWideColorGamut()Z", "isHdrSdrRatioAvailable()Z", "isMinimalPostProcessingSupported()Z", "hasArrSupport()Z" -> 0;
      case "getHdrSdrRatio()F", "getHighestHdrSdrRatio()F" -> Float.floatToIntBits(1);
      case "getHdrCapabilities()" + HDR -> vm.framework.context.instance(HDR);
      case "getPixelFormat()I" -> 1; // RGBA_8888
      case "getWidth()I" -> width;
      case "getHeight()I" -> height;
      case "getSize(" + POINT + ")V", "getRealSize(" + POINT + ")V" -> size(a[0], width, height);
      case "getCurrentSizeRange(" + POINT + POINT + ")V" -> {
        size(a[0], Math.min(width, height), Math.min(width, height));
        yield size(a[1], Math.max(width, height), Math.max(width, height));
      }
      case "getRectSize(" + RECT + ")V" -> vm.call(Objects.requireNonNull(a[0]), "set", "(IIII)V", 0, 0, width, height);
      case "getMetrics(" + METRICS + ")V", "getRealMetrics(" + METRICS + ")V" -> { setMetrics((Obj) Objects.requireNonNull(a[0])); yield null; }
      case "getRefreshRate()F", "getSuggestedFrameRate(I)F" -> rate;
      case "getSupportedRefreshRates()[F" -> new float[]{hz};
      case "getMode()" + MODE -> vm.framework.context.instance(MODE);
      case "getSupportedModes()[" + MODE -> {
        Object all = Interpreter.newArray(vm, "[" + MODE, 1);
        Interpreter.arrayPut(vm, all, 0, vm.framework.context.instance(MODE));
        yield all;
      }
      case "getAppVsyncOffsetNanos()J" -> 1_000_000L;
      case "getPresentationDeadlineNanos()J" -> vm.framework.displayFrameNanos() + 1_000_000L;
      case "getCutout()Landroid/view/DisplayCutout;" -> ArtSkin.of(vm).cutoutObj(vm.framework);
      case "getRoundedCorner(I)Landroid/view/RoundedCorner;" -> ArtSkin.of(vm).roundedCornerObj(vm.framework, (int) a[0]);
      case "getPreferredWideGamutColorSpace()Landroid/graphics/ColorSpace;" -> null;
      case "getOverlaySupport()Landroid/hardware/OverlayProperties;" -> vm.framework.context.instance("Landroid/hardware/OverlayProperties;");
      case "toString()" + S -> "Display id 0: DisplayInfo{\"" + SCREEN_NAME + "\", displayId 0, real " + width + " x " + height + ", rotation " + vm.framework.rotation + ", density " + vm.framework.dpi + "}";
      default -> Platform.MISSING;
    };
  }

  /** The simulated panel's EDID, independent of the host monitor and of changes to the guest's resolution. */
  private Object product(String method) {
    return switch (method) {
      case "getName()" + S -> SCREEN_NAME;
      case "getManufacturerPnpId()" + S -> "APK";
      case "getProductId()" + S -> "1";
      case "getConnectionToSinkType()I" -> 1; // CONNECTION_TO_SINK_BUILT_IN
      case "getManufactureYear()I" -> 2023;
      case "getManufactureWeek()I" -> 1;
      case "getModelYear()I" -> -1; // EDID specifies either the manufacture date or the model year
      case "getVideoInputType()I" -> 0; // VIDEO_INPUT_TYPE_ANALOG
      case "getEdidStructureMetadata()" + EDID -> vm.framework.context.instance(EDID);
      case "describeContents()I" -> 0;
      default -> Platform.MISSING;
    };
  }

  private static Object edid(String method) {
    return switch (method) {
      case "getVersion()I" -> 1;
      case "getRevision()I" -> 4;
      case "describeContents()I" -> 0;
      default -> Platform.MISSING;
    };
  }

  private Object mode(String method, Obj self, Object[] a) {
    float hz = vm.framework.displayHz;
    return switch (method) {
      case "getModeId()I" -> 1;
      case "getPhysicalWidth()I" -> vm.framework.width;
      case "getPhysicalHeight()I" -> vm.framework.height;
      case "getRefreshRate()F", "getVsyncRate()F" -> Float.floatToIntBits(hz);
      case "matches(IIF)Z" -> (int) a[0] == vm.framework.width && (int) a[1] == vm.framework.height && Math.abs(Float.intBitsToFloat((int) a[2]) - hz) < 0.01f ? 1 : 0;
      case "getAlternativeRefreshRates()[F" -> new float[0];
      case "getSupportedHdrTypes()[I" -> new int[0];
      case "describeContents()I" -> 0;
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && o.type.equals(MODE) ? 1 : 0;
      case "hashCode()I" -> 1;
      case "toString()" + S -> "{id=1, width=" + vm.framework.width + ", height=" + vm.framework.height + ", fps=" + hz + ", alternativeRefreshRates=[]}";
      default -> Platform.MISSING;
    };
  }

  private Object capabilities(String method) {
    return switch (method) {
      case "getSupportedHdrTypes()[I" -> new int[0];
      case "getDesiredMaxLuminance()F", "getDesiredMaxAverageLuminance()F" -> Float.floatToIntBits(500);
      case "getDesiredMinLuminance()F" -> 0;
      case "describeContents()I" -> 0;
      default -> Platform.MISSING;
    };
  }

  private void displayChanged() {
    listeners.forEach((listener, registration) -> {
      if ((registration.events & 4) == 0) return; // EVENT_TYPE_DISPLAY_CHANGED
      Runnable changed = () -> {
        if (listeners.get(listener) == registration) vm.call(listener, "onDisplayChanged", "(I)V", 0);
      };
      // A guest executor can run inline. Submit to it after leaving the configuration lock.
      if (registration.executor != null)
        vm.framework.loopers.postMain(() -> Tasks.execute(vm, registration.executor, changed));
      else Tasks.post(vm, registration.handler, changed);
    });
  }

  private Object displays(String method, Object[] a) {
    Obj display = vm.framework.context.instance(DISPLAY);
    switch (method) {
      case "getDisplay(I)" + DISPLAY -> { return (int) a[0] == 0 ? display : null; }
      case "getDisplays()[" + DISPLAY, "getDisplays(" + S + ")[" + DISPLAY -> {
        Object all = Interpreter.newArray(vm, "[" + DISPLAY, a.length == 0 || a[0] == null ? 1 : 0); // none for presentations
        if (Interpreter.length(all) == 1) Interpreter.arrayPut(vm, all, 0, display);
        return all;
      }
      case "registerDisplayListener(" + LISTENER + "Landroid/os/Handler;)V", "registerDisplayListener(Ljava/util/concurrent/Executor;J" + LISTENER + ")V" -> {
        Object listener = a.length == 2 ? a[0] : a[2];
        if (listener == null) throw new Vm.Thrown(new IllegalArgumentException("listener must not be null"));
        if (a.length == 2) {
          Object handler = a[1] == null ? vm.framework.loopers.looper() : a[1];
          listeners.put(listener, new Listener(handler, null, 4));
        } else {
          if (a[0] == null) throw new Vm.Thrown(new NullPointerException("executor"));
          listeners.put(listener, new Listener(null, a[0], (long) a[1]));
        }
        return null;
      }
      case "unregisterDisplayListener(" + LISTENER + ")V" -> {
        if (a[0] == null) throw new Vm.Thrown(new IllegalArgumentException("listener must not be null"));
        listeners.remove(a[0]);
        return null;
      }
      case "getMatchContentFrameRateUserPreference()I" -> { return 1; } // only without a flicker
      case "getHdrConversionMode()Landroid/hardware/display/HdrConversionMode;" -> { return Platform.MISSING; }
      default -> { return Platform.MISSING; }
    }
  }

  private Obj bounds(Obj manager) {
    Obj rect = vm.allocate(RECT), made = vm.allocate(BOUNDS);
    ArtSystemBars sys = ArtSystemBars.of(vm);
    ArtSkin skin = ArtSkin.of(vm);
    int top = sys.statusPx(vm.framework), bottom = sys.navPx(vm.framework);
    // An activity's manager sees its window's visibility. Keep the physical sizes for getInsetsIgnoringVisibility.
    Win window = manager.data instanceof AddedWindows.LocalManager local ? local.parent().win : null;
    int hidden = (top == 0 || window != null && window.statusHidden() ? 1 : 0)
        | (bottom == 0 || window != null && window.navHidden() ? 2 : 0);
    Obj[] corners = {skin.roundedCornerObj(vm.framework, 0), skin.roundedCornerObj(vm.framework, 1),
        skin.roundedCornerObj(vm.framework, 2), skin.roundedCornerObj(vm.framework, 3)};
    vm.call(rect, "<init>", "(IIII)V", 0, 0, vm.framework.width, vm.framework.height);
    vm.call(made, "<init>", "(" + RECT + "Landroid/view/WindowInsets;F)V", rect,
        Insets.window(top, bottom, 0, hidden,
            top == 0 && bottom == 0 ? 0 : vm.framework.width, new int[]{vm.framework.width, vm.framework.height},
            skin.cutoutObj(vm.framework), corners),
        Float.floatToIntBits(vm.framework.dpi / 160f));
    return made;
  }

  private Object windows(String method, Obj self, Object[] a) {
    return switch (method) {
      case "getDefaultDisplay()" + DISPLAY -> vm.framework.context.instance(DISPLAY);
      case "getCurrentWindowMetrics()" + BOUNDS, "getMaximumWindowMetrics()" + BOUNDS -> bounds(self);
      case "isCrossWindowBlurEnabled()Z" -> 1;
      default -> AddedWindows.invoke(vm, self, method, a);
    };
  }

  private Object windowMetrics(String method, Obj self, Object[] a) {
    if (method.startsWith("<init>(" + RECT + "Landroid/view/WindowInsets;")) {
      Beans.set(self, "bounds", a[0]);
      Beans.set(self, "insets", a[1]);
      Beans.set(self, "density", a.length == 3 ? a[2] : Float.floatToIntBits(vm.framework.dpi / 160f));
      return null;
    }
    return switch (method) {
      case "getBounds()" + RECT -> vm.cloneObject((Obj) self.fields.get("bounds"));
      case "getWindowInsets()Landroid/view/WindowInsets;" -> self.fields.get("insets");
      case "getDensity()F" -> self.fields.get("density");
      case "toString()" + S -> "WindowMetrics:{bounds=" + vm.text(self.fields.get("bounds")) + ", windowInsets=" + vm.text(self.fields.get("insets"))
          + ", density=" + Float.intBitsToFloat((int) self.fields.get("density")) + "}";
      default -> Platform.MISSING;
    };
  }

  // Night mode and languages

  private Object uiMode(String method, Object[] a) {
    AndroidContext context = vm.framework.context;
    switch (method) {
      case "getCurrentModeType()I" -> { return vm.framework.modeType(); }
      case "getNightMode()I" -> { return context.nightMode; }
      case "setNightMode(I)V", "setApplicationNightMode(I)V" -> {
        int mode = (int) a[0];
        if (mode < 0 || mode > 3) throw new Vm.Thrown(new IllegalArgumentException("Unknown mode: " + mode));
        if (mode == context.nightMode) return null;
        context.nightMode = mode;
        vm.framework.configurationChanged(refresh());
      }
      case "getCustomNightModeStart()Ljava/time/LocalTime;" -> { return java.time.LocalTime.of(22, 0); } // as a phone comes
      case "getCustomNightModeEnd()Ljava/time/LocalTime;" -> { return java.time.LocalTime.of(6, 0); }
      case "getContrast()F" -> { return 0; }
      // Neither can happen here: a phone is not docked in a car, and nobody changes the contrast.
      case "enableCarMode(I)V", "disableCarMode(I)V", "addContrastChangeListener(Ljava/util/concurrent/Executor;Landroid/app/UiModeManager$ContrastChangeListener;)V",
           "removeContrastChangeListener(Landroid/app/UiModeManager$ContrastChangeListener;)V" -> {}
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private Object languages(String method, Object[] a) {
    switch (method) {
      case "getApplicationLocales()" + Locales.TYPE, "getApplicationLocales(" + S + ")" + Locales.TYPE -> { return Locales.of(vm, override); }
      case "getSystemLocales()" + Locales.TYPE -> { return Locales.of(vm, List.of(vm.resources.system())); }
      case "setApplicationLocales(" + Locales.TYPE + ")V" -> {
        List<Locale> locales = a[0] == null ? List.of() : Locales.list((Obj) a[0]);
        if (locales.equals(override)) return null;
        override = locales;
        vm.resources.locale(locales.isEmpty() ? vm.resources.system() : locales.get(0));
        vm.framework.configurationChanged(refresh());
        return null;
      }
      case "getOverrideLocaleConfig()Landroid/app/LocaleConfig;" -> { return languages; }
      case "setOverrideLocaleConfig(Landroid/app/LocaleConfig;)V" -> { languages = a[0]; return null; }
      default -> { return Platform.MISSING; }
    }
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    Configs configs = of(vm);
    return switch (owner) {
      case CONFIG -> configs.config(method, self, a);
      case METRICS -> configs.metrics(method, self, a);
      case DISPLAY -> configs.display(method, a);
      case MODE -> configs.mode(method, self, a);
      case HDR -> configs.capabilities(method);
      case PRODUCT -> self == vm.framework.context.instance(PRODUCT) ? configs.product(method) : Platform.MISSING;
      case EDID -> self == vm.framework.context.instance(EDID) ? edid(method) : Platform.MISSING;
      case MANAGER -> configs.displays(method, a);
      case WINDOW -> configs.windows(method, self, a);
      case BOUNDS -> configs.windowMetrics(method, self, a);
      case UI -> configs.uiMode(method, a);
      case LOCALES -> configs.languages(method, a);
      default -> Platform.MISSING;
    };
  }
}
