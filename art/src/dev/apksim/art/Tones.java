package dev.apksim.art;

import static dev.apksim.art.Gfx.bits;
import static dev.apksim.art.Gfx.f;
import dev.apksim.art.Vm.Obj;

/** android.graphics.Color, packed color longs and the named color spaces. */
final class Tones {
  static final String COLOR = "Landroid/graphics/Color;";
  static final String SPACE = "Landroid/graphics/ColorSpace;";
  private static final String NAMED = "Landroid/graphics/ColorSpace$Named;";

  /** Components in a color space, from Color.valueOf or a color long. */
  record Value(float[] c, int space) {
    long pack() {
      if (space == 0) return (long) argb() << 32;
      return (long) half(c[0]) << 48 | (long) half(c[1]) << 32 | (long) half(c[2]) << 16
          | (long) Math.round(Math.min(1, Math.max(0, c[3])) * 1023) << 6 | space;
    }

    /** Convert through unclipped linear sRGB so a wider target can still represent the source. */
    Value convert(int to) {
      if (to == space) return this;
      float[] rgb = srgb(c, space);
      float[] out = {rgb[0], rgb[1], rgb[2], c[3]};
      if (to != 0 && to != 2) {
        double[] matrix = switch (to) {
          case 1, 3, 4 -> null;
          case 5 -> TO_BT2020;
          case 7 -> TO_P3;
          case 10 -> TO_ADOBE;
          default -> throw new UnsupportedOperationException("color conversion to space " + to);
        };
        double[] linear = {decode(rgb[0]), decode(rgb[1]), decode(rgb[2])};
        for (int i = 0; i < 3; i++) {
          double v = matrix == null ? linear[i] : row(matrix, i, linear);
          out[i] = (float) switch (to) {
            case 4 -> v < .018 ? v * 4.5 : 1.099 * Math.pow(v, .45) - .099;
            case 5 -> v < .0181 ? v * 4.5 : 1.0993 * Math.pow(v, .45) - .0993;
            case 7 -> encode(v);
            case 10 -> Math.pow(Math.max(0, v), 1 / 2.2);
            default -> v;
          };
        }
      }
      for (int i = 0; i < 3; i++) out[i] = clamp(out[i], to);
      return new Value(out, to);
    }

    /** Straight 8-bit channels in this space, for a bitmap with those primaries. */
    int channels() {
      return channel(c[3]) << 24 | channel(c[0]) << 16 | channel(c[1]) << 8 | channel(c[2]);
    }

    int argb() {
      float[] rgb = srgb(c, space);
      return channel(c[3]) << 24 | channel(rgb[0]) << 16 | channel(rgb[1]) << 8 | channel(rgb[2]);
    }
  }

  private static float min(int id) { return id == 2 ? -.799f : id == 3 ? -.5f : 0; }
  private static float max(int id) { return id == 2 ? 2.399f : id == 3 ? 7.499f : 1; }
  static float clamp(float v, int space) { return Math.max(min(space), Math.min(max(space), v)); }

  private static int channel(float v) { return Math.min(255, Math.max(0, Math.round(v * 255))); }

  static int half(float v) {
    int bits = Float.floatToRawIntBits(v), sign = bits >>> 16 & 0x8000, e = (bits >>> 23 & 255) - 112, m = bits & 0x7fffff;
    if ((bits >>> 23 & 255) == 255) return sign | 0x7c00 | (m != 0 ? 0x200 : 0);
    if (e >= 31) return sign | 0x7c00;
    if (e <= 0) {
      if (e < -10) return sign;
      m = (m | 0x800000) >> 1 - e;
      return sign | m + 0x1000 >> 13;
    }
    return sign | (e << 10) + (m + 0x1000 >> 13);
  }

  static float half(short h) {
    int s = h & 0x8000, e = h >> 10 & 31, m = h & 1023;
    float v = e == 0 ? m * 0x1p-24f : e == 31 ? m == 0 ? Float.POSITIVE_INFINITY : Float.NaN : Math.scalb(1 + m / 1024f, e - 15);
    return s == 0 ? v : -v;
  }

  static double encode(double v) {
    double a = Math.abs(v);
    return Math.copySign(a <= .0031308 ? a * 12.92 : 1.055 * Math.pow(a, 1 / 2.4) - .055, v);
  }

  static double decode(double v) {
    double a = Math.abs(v);
    return Math.copySign(a <= .04045 ? a / 12.92 : Math.pow((a + .055) / 1.055, 2.4), v);
  }

  // Linear RGB of each wide space to linear sRGB (D65 primaries).
  private static final double[] P3 = {1.2249401763, -.2249401763, 0, -.0420569547, 1.0420569547, 0, -.0196375546, -.0786360456, 1.0982736001};
  private static final double[] BT2020 = {1.6604910021, -.5876411388, -.0728498633, -.1245504745, 1.1328998971, -.0083494226,
      -.0181507634, -.1005788980, 1.1187296614};
  private static final double[] ADOBE = {1.3983557440, -.3983557440, 0, 0, 1, 0, 0, -.0429289893, 1.0429289893};

  // Inverse matrices, from linear sRGB to the corresponding RGB primaries.
  private static final double[] TO_P3 = {.8224619687, .1775380313, 0, .0331941988, .9668058012, 0, .0170826307, .0723974407, .9105199286};
  private static final double[] TO_BT2020 = {.6274038959, .3292830384, .0433130657, .0690972893, .9195403951, .0113623156,
      .0163914389, .0880133079, .8955952532};
  private static final double[] TO_ADOBE = {.7151256068, .2848743932, 0, 0, 1, 0, 0, .0411619485, .9588380515};

  static boolean rgbSpace(int id) { return id >= 0 && id <= 5 || id == 7 || id == 10; }

  private static double row(double[] m, int i, double[] v) {
    return m[i * 3] * v[0] + m[i * 3 + 1] * v[1] + m[i * 3 + 2] * v[2];
  }

  private static float[] srgb(float[] c, int space) {
    double[] m;
    double[] v = {c[0], c[1], c[2]};
    switch (space) {
      case 0, 2 -> { return c; }
      case 1, 3 -> m = null;
      case 4 -> { m = null; for (int i = 0; i < 3; i++) v[i] = v[i] < .081 ? v[i] / 4.5 : Math.pow((v[i] + .099) / 1.099, 1 / .45); }
      case 5 -> { m = BT2020; for (int i = 0; i < 3; i++) v[i] = v[i] < .08145 ? v[i] / 4.5 : Math.pow((v[i] + .0993) / 1.0993, 1 / .45); }
      case 7 -> { m = P3; for (int i = 0; i < 3; i++) v[i] = decode(v[i]); }
      case 10 -> { m = ADOBE; for (int i = 0; i < 3; i++) v[i] = Math.pow(Math.max(0, v[i]), 2.2); }
      case 18 -> { // OK_LAB
        double l = v[0] + .3963377774 * v[1] + .2158037573 * v[2], q = v[0] - .1055613458 * v[1] - .0638541728 * v[2];
        double s = v[0] - .0894841775 * v[1] - 1.2914855480 * v[2];
        l = l * l * l; q = q * q * q; s = s * s * s;
        v = new double[]{4.0767416621 * l - 3.3077115913 * q + .2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * q - .3413193965 * s, -.0041960863 * l - .7034186147 * q + 1.7076147010 * s};
        m = null;
      }
      default -> throw new UnsupportedOperationException("color space " + space);
    }
    float[] out = new float[3];
    for (int i = 0; i < 3; i++)
      out[i] = (float) encode(m == null ? v[i] : row(m, i, v));
    return out;
  }

  static Value value(long color) {
    int space = (int) (color & 63);
    if (space == 0) return value((int) (color >>> 32));
    return new Value(new float[]{half((short) (color >>> 48)), half((short) (color >>> 32)), half((short) (color >>> 16)),
        (color >>> 6 & 1023) / 1023f}, space);
  }

  static Value value(int argb) { return channels(argb, 0); }

  static Value channels(int argb, int space) {
    return new Value(new float[]{(argb >> 16 & 255) / 255f, (argb >> 8 & 255) / 255f, (argb & 255) / 255f, (argb >>> 24) / 255f}, space);
  }

  static int argb(Obj color) { return ((Value) color.data).argb(); }
  static int argb(long color) { return (color & 63) == 0 ? (int) (color >>> 32) : value(color).argb(); }

  static float luminance(int argb) { return luminance(value(argb)); }
  private static float luminance(Value v) {
    float[] c = srgb(v.c, v.space);
    return (float) Math.min(1, Math.max(0, .2126 * decode(c[0]) + .7152 * decode(c[1]) + .0722 * decode(c[2])));
  }

  static Obj peer(Vm vm, Value value) {
    Obj o = vm.allocate(COLOR);
    o.data = value;
    return o;
  }

  static int parse(String text) {
    if (text.startsWith("#")) {
      try {
        long v = Long.parseLong(text.substring(1), 16);
        if (text.length() == 7) return (int) (v | 0xff000000L);
        if (text.length() == 9) return (int) v;
      } catch (NumberFormatException e) {
        throw new Vm.Thrown(e);
      }
    } else switch (text.toLowerCase(java.util.Locale.ROOT)) {
      case "black" -> { return 0xff000000; }
      case "darkgray", "darkgrey" -> { return 0xff444444; }
      case "gray", "grey" -> { return 0xff888888; }
      case "lightgray", "lightgrey" -> { return 0xffcccccc; }
      case "white" -> { return 0xffffffff; }
      case "red" -> { return 0xffff0000; }
      case "green" -> { return 0xff00ff00; }
      case "blue" -> { return 0xff0000ff; }
      case "yellow" -> { return 0xffffff00; }
      case "cyan", "aqua" -> { return 0xff00ffff; }
      case "magenta", "fuchsia" -> { return 0xffff00ff; }
      case "lime" -> { return 0xff00ff00; }
      case "maroon" -> { return 0xff800000; }
      case "navy" -> { return 0xff000080; }
      case "olive" -> { return 0xff808000; }
      case "purple" -> { return 0xff800080; }
      case "silver" -> { return 0xffc0c0c0; }
      case "teal" -> { return 0xff008080; }
    }
    throw new Vm.Thrown(new IllegalArgumentException("Unknown color"));
  }

  static Object invoke(Vm vm, Obj self, String method, Object[] a) {
    if (self != null && self.data instanceof Value v) {
      switch (method) {
        case "red()F" -> { return bits(v.c[0]); }
        case "green()F" -> { return bits(v.c[1]); }
        case "blue()F" -> { return bits(v.c[2]); }
        case "alpha()F" -> { return bits(v.c[3]); }
        case "convert(" + SPACE + ")" + COLOR -> { return peer(vm, v.convert((int) Gfx.data(a[0]))); }
        case "toArgb()I" -> { return v.argb(); }
        case "pack()J" -> { return v.pack(); }
        case "luminance()F" -> { return bits(luminance(v)); }
        case "getComponents()[F" -> { return v.c.clone(); }
        case "getComponent(I)F" -> { return bits(v.c[(int) a[0]]); }
        case "getComponentCount()I" -> { return 4; }
        case "isSrgb()Z" -> { return v.space == 0 ? 1 : 0; }
        case "isWideGamut()Z" -> { return v.space == 0 || v.space == 4 ? 0 : 1; }
        case "getColorSpace()" + SPACE -> { return space(vm, v.space); }
        case "equals(Ljava/lang/Object;)Z" -> { return a[0] instanceof Obj o && o.data instanceof Value w && w.pack() == v.pack() ? 1 : 0; }
        case "hashCode()I" -> { return Long.hashCode(v.pack()); }
        case "toString()Ljava/lang/String;" -> { return "Color(" + v.c[0] + ", " + v.c[1] + ", " + v.c[2] + ", " + v.c[3] + ")"; }
      }
    }
    switch (method) {
      case "alpha(I)I" -> { return (int) a[0] >>> 24; }
      case "red(I)I" -> { return (int) a[0] >>> 16 & 255; }
      case "green(I)I" -> { return (int) a[0] >>> 8 & 255; }
      case "blue(I)I" -> { return (int) a[0] & 255; }
      case "rgb(III)I" -> { return 0xff000000 | (int) a[0] << 16 | (int) a[1] << 8 | (int) a[2]; }
      case "argb(IIII)I" -> { return (int) a[0] << 24 | (int) a[1] << 16 | (int) a[2] << 8 | (int) a[3]; }
      case "rgb(FFF)I" -> { return 0xff000000 | floats(a, 0); }
      case "argb(FFFF)I" -> { return (int) (f(a[0]) * 255 + .5f) << 24 | floats(a, 1); }
      case "red(J)F" -> { return bits(value((long) a[0]).c[0]); }
      case "green(J)F" -> { return bits(value((long) a[0]).c[1]); }
      case "blue(J)F" -> { return bits(value((long) a[0]).c[2]); }
      case "alpha(J)F" -> { return bits(value((long) a[0]).c[3]); }
      case "toArgb(J)I" -> { return argb((long) a[0]); }
      case "isSrgb(J)Z" -> { return ((long) a[0] & 63) == 0 ? 1 : 0; }
      case "isWideGamut(J)Z" -> { return ((long) a[0] & 63) == 0 || ((long) a[0] & 63) == 4 ? 0 : 1; }
      case "colorSpace(J)" + SPACE -> { return space(vm, (int) ((long) a[0] & 63)); }
      case "pack(I)J" -> { return (long) (int) a[0] << 32; }
      case "pack(FFF)J" -> { return new Value(new float[]{f(a[0]), f(a[1]), f(a[2]), 1}, 0).pack(); }
      case "pack(FFFF)J" -> { return new Value(new float[]{f(a[0]), f(a[1]), f(a[2]), f(a[3])}, 0).pack(); }
      case "pack(FFFF" + SPACE + ")J" -> {
        return new Value(new float[]{f(a[0]), f(a[1]), f(a[2]), f(a[3])}, (int) Gfx.data(a[4])).pack();
      }
      case "valueOf(I)" + COLOR -> { return peer(vm, value((int) a[0])); }
      case "valueOf(J)" + COLOR -> { return peer(vm, value((long) a[0])); }
      case "valueOf(FFF)" + COLOR -> { return peer(vm, new Value(new float[]{f(a[0]), f(a[1]), f(a[2]), 1}, 0)); }
      case "valueOf(FFFF)" + COLOR -> { return peer(vm, new Value(new float[]{f(a[0]), f(a[1]), f(a[2]), f(a[3])}, 0)); }
      case "valueOf(FFFF" + SPACE + ")" + COLOR -> {
        return peer(vm, new Value(new float[]{f(a[0]), f(a[1]), f(a[2]), f(a[3])}, (int) Gfx.data(a[4])));
      }
      case "convert(J" + SPACE + ")J", "convert(I" + SPACE + ")J" -> {
        Value v = a[0] instanceof Long l ? value(l) : value((int) a[0]);
        return v.convert((int) Gfx.data(a[1])).pack();
      }
      case "luminance(I)F" -> { return bits(luminance(value((int) a[0]))); }
      case "luminance(J)F" -> { return bits(luminance(value((long) a[0]))); }
      case "parseColor(Ljava/lang/String;)I" -> {
        if (a[0] == null || ((String) a[0]).isEmpty()) throw new Vm.Thrown(new StringIndexOutOfBoundsException("color"));
        return parse((String) a[0]);
      }
      case "colorToHSV(I[F)V", "RGBToHSV(III[F)V" -> {
        int rgb = a.length == 2 ? (int) a[0] : (int) a[0] << 16 | (int) a[1] << 8 | (int) a[2];
        float[] hsv = (float[]) a[a.length - 1];
        java.awt.Color.RGBtoHSB(rgb >>> 16 & 255, rgb >>> 8 & 255, rgb & 255, hsv);
        hsv[0] *= 360;
        return null;
      }
      case "HSVToColor([F)I", "HSVToColor(I[F)I" -> {
        float[] hsv = (float[]) a[a.length - 1];
        float h = Math.min(360, Math.max(0, hsv[0])) % 360, s = Math.min(1, Math.max(0, hsv[1])), v = Math.min(1, Math.max(0, hsv[2]));
        int rgb = java.awt.Color.HSBtoRGB(h / 360f, s, v);
        return a.length > 1 ? (int) a[0] << 24 | rgb & 0xffffff : rgb;
      }
      default -> throw new UnsupportedOperationException(COLOR + "." + method);
    }
  }

  private static int floats(Object[] a, int i) {
    return (int) (f(a[i]) * 255 + .5f) << 16 | (int) (f(a[i + 1]) * 255 + .5f) << 8 | (int) (f(a[i + 2]) * 255 + .5f);
  }

  static Object space(Vm vm, String owner, Obj self, String method, Object[] a) {
    if (method.equals("get(" + NAMED + ")" + SPACE)) return space(vm, Gfx.ordinal(a[0]));
    if (self == null || !(self.data instanceof Integer id)) throw new UnsupportedOperationException(owner + "." + method);
    String name = Hierarchy.type(NAMED).constants()[id];
    return switch (method) {
      case "getId()I" -> id;
      case "getName()Ljava/lang/String;", "toString()Ljava/lang/String;" -> id == 0 ? "sRGB IEC61966-2.1" : name;
      case "isSrgb()Z" -> id == 0 ? 1 : 0;
      case "isWideGamut()Z" -> id == 0 || id == 1 || id == 4 || id == 9 ? 0 : 1;
      case "getComponentCount()I" -> 3;
      case "getModel()Landroid/graphics/ColorSpace$Model;" -> vm.framework.graphics.constant("Landroid/graphics/ColorSpace$Model;",
          id == 14 ? "XYZ" : id == 15 || id == 18 ? "LAB" : "RGB");
      case "getMinValue(I)F" -> bits(min(id));
      case "getMaxValue(I)F" -> bits(max(id));
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && o.type.startsWith("Landroid/graphics/ColorSpace") && id.equals(o.data) ? 1 : 0;
      case "hashCode()I" -> id;
      default -> throw new UnsupportedOperationException(owner + "." + method);
    };
  }

  static long pack(int argb) { return (long) argb << 32; }

  private record Spaces(java.util.Map<Integer, Obj> all) {}

  static Obj space(Vm vm, int id) {
    return vm.state(Spaces.class, v -> new Spaces(new java.util.concurrent.ConcurrentHashMap<>())).all.computeIfAbsent(id, k -> {
      // RGB spaces are ColorSpace.Rgb instances, which some libraries check before reading the primaries.
      Obj o = vm.allocate(id == 14 || id == 15 || id == 18 ? SPACE : "Landroid/graphics/ColorSpace$Rgb;");
      o.data = id;
      return o;
    });
  }
}
