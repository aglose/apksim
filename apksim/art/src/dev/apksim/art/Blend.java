package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Porter-Duff and separable or HSL blending on premultiplied ARGB, plus the color filters built on it. */
enum Blend {
  CLEAR, SRC, DST, SRC_OVER, DST_OVER, SRC_IN, DST_IN, SRC_OUT, DST_OUT, SRC_ATOP, DST_ATOP, XOR, PLUS, MODULATE, SCREEN,
  OVERLAY, DARKEN, LIGHTEN, COLOR_DODGE, COLOR_BURN, HARD_LIGHT, SOFT_LIGHT, DIFFERENCE, EXCLUSION, MULTIPLY, HUE,
  SATURATION, COLOR, LUMINOSITY;

  /** From a PorterDuff.Mode or BlendMode constant. PorterDuff.MULTIPLY has always meant modulate. */
  static Blend of(Object constant) {
    if (constant == null) return SRC_OVER;
    Obj o = (Obj) constant;
    String name = (String) o.data;
    if (o.type.equals("Landroid/graphics/PorterDuff$Mode;")) {
      if (name.equals("MULTIPLY")) return MODULATE;
      if (name.equals("ADD")) return PLUS;
    }
    return valueOf(name);
  }

  /** android:tintMode and similar integer attributes. */
  static Blend attribute(int value) {
    return switch (value) {
      case 3 -> SRC_OVER;
      case 5 -> SRC_IN;
      case 9 -> SRC_ATOP;
      case 14 -> MODULATE;
      case 15 -> SCREEN;
      case 16 -> PLUS;
      default -> throw new UnsupportedOperationException("tint mode " + value);
    };
  }

  /** Whether a transparent source leaves the destination alone. Others affect the whole clip in a layer. */
  boolean bounded() {
    return switch (this) {
      case CLEAR, SRC, SRC_IN, DST_IN, SRC_OUT, DST_ATOP, MODULATE -> false;
      default -> true;
    };
  }

  static int mul(int a, int b) {
    int v = a * b + 128;
    return v + (v >> 8) >> 8;
  }

  static int scale(int argb, int a) {
    if (a == 255) return argb;
    int odd = (argb >>> 8 & 0xff00ff) * a + 0x800080, even = (argb & 0xff00ff) * a + 0x800080; // two channels at once
    return odd + (odd >>> 8 & 0xff00ff) & 0xff00ff00 | (even + (even >>> 8 & 0xff00ff) & 0xff00ff00) >>> 8;
  }

  /** Add channel by channel, stopping at 255: a shader's glow may hold more color than alpha. */
  static int plus(int p, int q) {
    int odd = (p >>> 8 & 0xff00ff) + (q >>> 8 & 0xff00ff), even = (p & 0xff00ff) + (q & 0xff00ff);
    int over = odd & 0x1000100, spill = even & 0x1000100;
    return ((odd | over - (over >>> 8)) & 0xff00ff) << 8 | (even | spill - (spill >>> 8)) & 0xff00ff;
  }

  static int premultiply(int argb) {
    int a = argb >>> 24;
    return a == 255 ? argb : a << 24 | mul(argb >> 16 & 255, a) << 16 | mul(argb >> 8 & 255, a) << 8 | mul(argb & 255, a);
  }

  static int straight(int argb) {
    int a = argb >>> 24;
    if (a == 255) return argb;
    if (a == 0) return 0;
    int r = Math.min(255, ((argb >> 16 & 255) * 255 + a / 2) / a), g = Math.min(255, ((argb >> 8 & 255) * 255 + a / 2) / a);
    return a << 24 | r << 16 | g << 8 | Math.min(255, ((argb & 255) * 255 + a / 2) / a);
  }

  private static int add(int s, int sf, int d, int df) {
    int a = Math.min(255, mul(s >>> 24, sf) + mul(d >>> 24, df));
    int r = Math.min(255, mul(s >> 16 & 255, sf) + mul(d >> 16 & 255, df));
    int g = Math.min(255, mul(s >> 8 & 255, sf) + mul(d >> 8 & 255, df));
    return a << 24 | r << 16 | g << 8 | Math.min(255, mul(s & 255, sf) + mul(d & 255, df));
  }

  /** dst + (src - dst) * coverage. */
  static int lerp(int d, int s, int c) {
    if (c == 255) return s;
    int k = 255 - c;
    return mul(s >>> 24, c) + mul(d >>> 24, k) << 24 | mul(s >> 16 & 255, c) + mul(d >> 16 & 255, k) << 16
        | mul(s >> 8 & 255, c) + mul(d >> 8 & 255, k) << 8 | mul(s & 255, c) + mul(d & 255, k);
  }

  int mix(int s, int d) {
    int sa = s >>> 24, da = d >>> 24;
    return switch (this) {
      case CLEAR -> 0;
      case SRC -> s;
      case DST -> d;
      case SRC_OVER -> sa == 255 ? s : sa == 0 && s == 0 ? d : add(s, 255, d, 255 - sa);
      case DST_OVER -> add(s, 255 - da, d, 255);
      case SRC_IN -> scale(s, da);
      case DST_IN -> scale(d, sa);
      case SRC_OUT -> scale(s, 255 - da);
      case DST_OUT -> scale(d, 255 - sa);
      case SRC_ATOP -> add(s, da, d, 255 - sa);
      case DST_ATOP -> add(s, 255 - da, d, sa);
      case XOR -> add(s, 255 - da, d, 255 - sa);
      case PLUS -> add(s, 255, d, 255);
      case MODULATE -> mul(sa, da) << 24 | mul(s >> 16 & 255, d >> 16 & 255) << 16 | mul(s >> 8 & 255, d >> 8 & 255) << 8
          | mul(s & 255, d & 255);
      case HUE, SATURATION, COLOR, LUMINOSITY -> hsl(s, d);
      default -> {
        int a = sa + da - mul(sa, da), out = a << 24;
        for (int shift = 16; shift >= 0; shift -= 8)
          out |= Math.min(a, Math.max(0, Math.round(255 * channel((s >> shift & 255) / 255f, sa / 255f,
              (d >> shift & 255) / 255f, da / 255f)))) << shift;
        yield out;
      }
    };
  }

  // Formulas of the W3C compositing specification on premultiplied values.
  private float channel(float s, float sa, float d, float da) {
    float rest = s * (1 - da) + d * (1 - sa);
    return switch (this) {
      case SCREEN -> s + d - s * d;
      case MULTIPLY -> rest + s * d;
      case OVERLAY -> rest + (2 * d <= da ? 2 * s * d : sa * da - 2 * (da - d) * (sa - s));
      case HARD_LIGHT -> rest + (2 * s <= sa ? 2 * s * d : sa * da - 2 * (da - d) * (sa - s));
      case DARKEN -> s + d - Math.max(s * da, d * sa);
      case LIGHTEN -> s + d - Math.min(s * da, d * sa);
      case DIFFERENCE -> s + d - 2 * Math.min(s * da, d * sa);
      case EXCLUSION -> s + d - 2 * s * d;
      case COLOR_DODGE -> d == 0 ? s * (1 - da) : s >= sa ? s + d * (1 - sa)
          : sa * Math.min(da, d * sa / (sa - s)) + rest;
      case COLOR_BURN -> d >= da ? d + s * (1 - da) : s <= 0 ? d * (1 - sa)
          : sa * (da - Math.min(da, (da - d) * sa / s)) + rest;
      case SOFT_LIGHT -> {
        float m = da > 0 ? d / da : 0, s2 = 2 * s;
        if (s2 <= sa) yield d * (sa + (s2 - sa) * (1 - m)) + rest;
        float k = 4 * d <= da ? ((16 * m - 12) * m + 3) * m : (float) Math.sqrt(m) - m;
        yield d * sa + da * (s2 - sa) * k + rest;
      }
      default -> throw new AssertionError(this);
    };
  }

  private static float lum(float[] c) { return .3f * c[0] + .59f * c[1] + .11f * c[2]; }
  private static float sat(float[] c) { return Math.max(c[0], Math.max(c[1], c[2])) - Math.min(c[0], Math.min(c[1], c[2])); }

  private static float[] saturation(float[] c, float s) {
    float min = Math.min(c[0], Math.min(c[1], c[2])), range = sat(c);
    float[] out = new float[3];
    if (range > 0) for (int i = 0; i < 3; i++) out[i] = (c[i] - min) * s / range;
    return out;
  }

  private static float[] luminance(float[] c, float a, float target) {
    float delta = target - lum(c);
    float[] out = {c[0] + delta, c[1] + delta, c[2] + delta};
    float l = lum(out), min = Math.min(out[0], Math.min(out[1], out[2])), max = Math.max(out[0], Math.max(out[1], out[2]));
    for (int i = 0; i < 3; i++) {
      if (min < 0 && l > min) out[i] = l + (out[i] - l) * l / (l - min);
      if (max > a && max > l) out[i] = l + (out[i] - l) * (a - l) / (max - l);
    }
    return out;
  }

  private int hsl(int s, int d) {
    float sa = (s >>> 24) / 255f, da = (d >>> 24) / 255f;
    float[] sc = new float[3], dc = new float[3], ss = new float[3], dd = new float[3];
    for (int i = 0; i < 3; i++) {
      sc[i] = (s >> 16 - 8 * i & 255) / 255f;
      dc[i] = (d >> 16 - 8 * i & 255) / 255f;
      ss[i] = sc[i] * da;
      dd[i] = dc[i] * sa;
    }
    float a = sa * da;
    float[] mixed = switch (this) {
      case HUE -> luminance(saturation(ss, sat(dd)), a, lum(dd));
      case SATURATION -> luminance(saturation(dd, sat(ss)), a, lum(dd));
      case COLOR -> luminance(ss, a, lum(dd));
      default -> luminance(dd, a, lum(ss));
    };
    int alpha = Math.round(255 * (sa + da - a)), out = alpha << 24;
    for (int i = 0; i < 3; i++)
      out |= Math.min(alpha, Math.max(0, Math.round(255 * (sc[i] * (1 - da) + dc[i] * (1 - sa) + mixed[i])))) << 16 - 8 * i;
    return out;
  }

  /** A color filter works on premultiplied pixels. */
  interface Tone {
    int apply(int premultiplied);
    /** The same for a paint or drawable color with straight alpha. */
    default int color(int argb) { return straight(apply(premultiply(argb))); }
  }

  record Tint(int color, Blend mode) implements Tone {
    public int apply(int pixel) { return mode.mix(premultiply(color), pixel); }
    @Override public int color(int argb) {
      // Exact for the common tint of an opaque or transparent icon.
      if (mode == SRC_IN) return mul(argb >>> 24, color >>> 24) << 24 | color & 0xffffff;
      if (mode == SRC) return color;
      return Tone.super.color(argb);
    }
  }

  record Matrix(float[] m) implements Tone {
    public int apply(int pixel) {
      if (pixel == 0 && m[19] <= 0) return 0;
      return premultiply(color(straight(pixel)));
    }
    @Override public int color(int argb) {
      int out = 0;
      float r = argb >> 16 & 255, g = argb >> 8 & 255, b = argb & 255, a = argb >>> 24;
      for (int i = 0; i < 4; i++) {
        float v = m[i * 5] * r + m[i * 5 + 1] * g + m[i * 5 + 2] * b + m[i * 5 + 3] * a + m[i * 5 + 4];
        out |= Math.min(255, Math.max(0, Math.round(v))) << (i == 3 ? 24 : 16 - 8 * i);
      }
      return out;
    }
  }

  static Tone tone(Object filter) {
    if (filter == null) return null;
    if (Gfx.data(filter) instanceof Tone tone) return tone;
    throw new UnsupportedOperationException("color filter " + ((Obj) filter).type);
  }

  static Obj tint(Vm vm, int color, Blend mode) {
    Obj o = vm.allocate("Landroid/graphics/PorterDuffColorFilter;");
    o.data = new Tint(color, mode);
    return o;
  }

  static Object filter(Vm vm, String owner, Obj self, String method, Object[] a) {
    switch (owner + "." + method) {
      case "Landroid/graphics/ColorFilter;.<init>()V", "Landroid/graphics/Xfermode;.<init>()V" -> {}
      case "Landroid/graphics/PorterDuffColorFilter;.<init>(ILandroid/graphics/PorterDuff$Mode;)V",
           "Landroid/graphics/BlendModeColorFilter;.<init>(ILandroid/graphics/BlendMode;)V" ->
          self.data = new Tint((int) a[0], of(a[1]));
      case "Landroid/graphics/BlendModeColorFilter;.<init>(JLandroid/graphics/BlendMode;)V" ->
          self.data = new Tint(Tones.argb((long) a[0]), of(a[1]));
      case "Landroid/graphics/PorterDuffColorFilter;.getColor()I", "Landroid/graphics/BlendModeColorFilter;.getColor()I" -> {
        return ((Tint) self.data).color;
      }
      case "Landroid/graphics/BlendModeColorFilter;.getMode()Landroid/graphics/BlendMode;" -> {
        return vm.framework.graphics.constant("Landroid/graphics/BlendMode;", ((Tint) self.data).mode.name());
      }
      case "Landroid/graphics/PorterDuffColorFilter;.getMode()Landroid/graphics/PorterDuff$Mode;" -> {
        Blend mode = ((Tint) self.data).mode;
        return vm.framework.graphics.constant("Landroid/graphics/PorterDuff$Mode;",
            mode == MODULATE ? "MULTIPLY" : mode == PLUS ? "ADD" : mode.name());
      }
      case "Landroid/graphics/ColorMatrixColorFilter;.<init>([F)V", "Landroid/graphics/ColorMatrixColorFilter;.setColorMatrixArray([F)V" -> {
        if (((float[]) a[0]).length < 20) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException());
        self.data = new Matrix(((float[]) a[0]).clone());
      }
      case "Landroid/graphics/ColorMatrixColorFilter;.<init>(Landroid/graphics/ColorMatrix;)V",
           "Landroid/graphics/ColorMatrixColorFilter;.setColorMatrix(Landroid/graphics/ColorMatrix;)V" ->
          self.data = new Matrix(a[0] == null ? identity() : ((float[]) Gfx.data(a[0])).clone());
      case "Landroid/graphics/ColorMatrixColorFilter;.getColorMatrix(Landroid/graphics/ColorMatrix;)V" ->
          ((Obj) a[0]).data = ((Matrix) self.data).m.clone();
      case "Landroid/graphics/LightingColorFilter;.<init>(II)V" -> {
        int multiply = (int) a[0], add = (int) a[1];
        float[] m = identity();
        for (int i = 0; i < 3; i++) {
          m[i * 6] = (multiply >> 16 - 8 * i & 255) / 255f;
          m[i * 5 + 4] = add >> 16 - 8 * i & 255;
        }
        self.data = new Matrix(m);
        self.fields = new java.util.HashMap<>(java.util.Map.of("mul", multiply, "add", add));
      }
      case "Landroid/graphics/LightingColorFilter;.getColorMultiply()I" -> { return self.fields.get("mul"); }
      case "Landroid/graphics/LightingColorFilter;.getColorAdd()I" -> { return self.fields.get("add"); }
      case "Landroid/graphics/PorterDuffXfermode;.<init>(Landroid/graphics/PorterDuff$Mode;)V" -> self.data = of(a[0]);
      default -> {
        if (method.equals("equals(Ljava/lang/Object;)Z")) return a[0] instanceof Obj o && o.type.equals(self.type)
            && (o.data instanceof Tint ? o.data.equals(self.data) : o == self) ? 1 : 0;
        if (method.equals("hashCode()I")) return self.data instanceof Tint ? self.data.hashCode() : System.identityHashCode(self);
        throw new UnsupportedOperationException(owner + "." + method);
      }
    }
    return null;
  }

  private static float[] identity() { return new float[]{1,0,0,0,0, 0,1,0,0,0, 0,0,1,0,0, 0,0,0,1,0}; }

  private static float[] concat(float[] a, float[] b) {
    float[] out = new float[20];
    for (int j = 0; j < 20; j += 5) for (int i = 0; i < 5; i++) {
      out[j + i] = a[j] * b[i] + a[j + 1] * b[5 + i] + a[j + 2] * b[10 + i] + a[j + 3] * b[15 + i] + (i == 4 ? a[j + 4] : 0);
    }
    return out;
  }

  static Object colorMatrix(Obj self, String method, Object[] a) {
    float[] m = (float[]) self.data;
    switch (method) {
      case "<init>()V", "reset()V" -> self.data = identity();
      case "<init>([F)V", "set([F)V" -> self.data = java.util.Arrays.copyOf((float[]) a[0], 20);
      case "<init>(Landroid/graphics/ColorMatrix;)V", "set(Landroid/graphics/ColorMatrix;)V" -> self.data = ((float[]) Gfx.data(a[0])).clone();
      case "getArray()[F" -> { return m; }
      case "setScale(FFFF)V" -> {
        float[] out = new float[20];
        for (int i = 0; i < 4; i++) out[i * 6] = Gfx.f(a[i]);
        self.data = out;
      }
      case "setRotate(IF)V" -> {
        float[] out = identity();
        double angle = Math.toRadians(Gfx.f(a[1]));
        float s = (float) Math.sin(angle), c = (float) Math.cos(angle);
        int axis = (int) a[0], x = (axis + 1) % 3, y = (axis + 2) % 3;
        if (axis < 0 || axis > 2) throw new Vm.Thrown(new RuntimeException());
        out[x * 6] = out[y * 6] = c;
        out[x * 5 + y] = s;
        out[y * 5 + x] = -s;
        self.data = out;
      }
      case "setConcat(Landroid/graphics/ColorMatrix;Landroid/graphics/ColorMatrix;)V" ->
          self.data = concat((float[]) Gfx.data(a[0]), (float[]) Gfx.data(a[1]));
      case "preConcat(Landroid/graphics/ColorMatrix;)V" -> self.data = concat(m, (float[]) Gfx.data(a[0]));
      case "postConcat(Landroid/graphics/ColorMatrix;)V" -> self.data = concat((float[]) Gfx.data(a[0]), m);
      case "setSaturation(F)V" -> {
        float sat = Gfx.f(a[0]), r = .213f * (1 - sat), g = .715f * (1 - sat), b = .072f * (1 - sat);
        self.data = new float[]{r + sat, g, b, 0, 0, r, g + sat, b, 0, 0, r, g, b + sat, 0, 0, 0, 0, 0, 1, 0};
      }
      case "setRGB2YUV()V" -> self.data = new float[]{.299f, .587f, .114f, 0, 0, -.16874f, -.33126f, .5f, 0, 0,
          .5f, -.41869f, -.08131f, 0, 0, 0, 0, 0, 1, 0};
      case "setYUV2RGB()V" -> self.data = new float[]{1, 0, 1.402f, 0, 0, 1, -.34414f, -.71414f, 0, 0,
          1, 1.772f, 0, 0, 0, 0, 0, 0, 1, 0};
      case "equals(Ljava/lang/Object;)Z" -> {
        return a[0] instanceof Obj o && o.data instanceof float[] other && o.type.equals(self.type)
            && java.util.Arrays.equals(m, other) ? 1 : 0;
      }
      case "hashCode()I" -> { return java.util.Arrays.hashCode(m); }
      default -> throw new UnsupportedOperationException("Landroid/graphics/ColorMatrix;." + method);
    }
    return null;
  }
}
