package dev.apksim.art;

import dev.apksim.art.Layouts.Attr;
import dev.apksim.art.Layouts.Tag;
import dev.apksim.art.Resources.Value;
import dev.apksim.art.Vm.Obj;
import java.util.Arrays;

/** Android ColorStateList, including ordered positive and negative state predicates. */
final class Colors {
  // Public android.R.color defaults from the Android SDK framework resource table.
  // A fresh standalone device has no user wallpaper or per-user palette overlay.
  private static final int[] SYSTEM = {
      0xffffffff, 0xfffefbff, 0xfff1f0f7, 0xffe2e2e9, 0xffc6c6cd, 0xffababb1, 0xff909097, 0xff76777d,
      0xff5d5e64, 0xff45464c, 0xff2f3036, 0xff1a1b20, 0xff000000, 0xffffffff, 0xfffefbff, 0xfff0f0fa,
      0xffe1e2ec, 0xffc5c6d0, 0xffa9abb4, 0xff8f9099, 0xff757780, 0xff5c5e67, 0xff44464f, 0xff2e3038,
      0xff191b23, 0xff000000, 0xffffffff, 0xfffefbff, 0xffeef0ff, 0xffd9e2ff, 0xffb0c6ff, 0xff94aae4,
      0xff7a90c8, 0xff6076ac, 0xff475d92, 0xff2f4578, 0xff152e60, 0xff001945, 0xff000000, 0xffffffff,
      0xfffefbff, 0xffeef0ff, 0xffdce2f9, 0xffc0c6dc, 0xffa4abc1, 0xff8a90a5, 0xff70778b, 0xff575e71,
      0xff404659, 0xff2a3042, 0xff151b2c, 0xff000000, 0xffffffff, 0xfffffbff, 0xffffebfa, 0xfffdd7fa,
      0xffe0bbdd, 0xffc3a0c1, 0xffa886a6, 0xff8c6d8c, 0xff725572, 0xff593d59, 0xff412742, 0xff2a122c,
      0xff000000, 0xffd9e2ff, 0xff2f4578, 0xff475d92, 0xffffffff, 0xffdce2f9, 0xff404659, 0xff575e71,
      0xffffffff, 0xfffdd7fa, 0xff593d59, 0xff725572, 0xffffffff, 0xfffaf8ff, 0xff1a1b20, 0xfffaf8ff,
      0xff1a1b20, 0xfff4f3fa, 0xffffffff, 0xffeeedf4, 0xffe8e7ef, 0xffe2e2e9, 0xfffaf8ff, 0xffdad9e0,
      0xffe1e2ec, 0xff44464f, 0xff757780, 0xffba1a1a, 0xffffffff, 0xffffdad6, 0xff93000a, 0xffd9e2ff,
      0xff44464f, 0xff000000, 0xffe2e2e9, 0xffc5c6d0, 0xffe2e2e9, 0xffe2e2e9, 0xffe2e2e9, 0xff6076ac,
      0xff70778b, 0xff8c6d8c, 0xff76777d, 0xff757780, 0xff2f4578, 0xffd9e2ff, 0xffb0c6ff, 0xff152e60,
      0xff404659, 0xffdce2f9, 0xffc0c6dc, 0xff2a3042, 0xff593d59, 0xfffdd7fa, 0xffe0bbdd, 0xff412742,
      0xff121318, 0xffe2e2e9, 0xff121318, 0xffe2e2e9, 0xff1a1b20, 0xff0c0e13, 0xff1e1f25, 0xff282a2f,
      0xff33343a, 0xff38393f, 0xff121318, 0xff44464f, 0xffc5c6d0, 0xff8f9099, 0xffffb4ab, 0xff690005,
      0xff93000a, 0xffffdad6, 0xff2f4578, 0xffc5c6d0, 0xffffffff, 0xff1a1b20, 0xff44464f, 0xff1a1b20,
      0xff1a1b20, 0xff1a1b20, 0xff6076ac, 0xff70778b, 0xff8c6d8c, 0xff76777d, 0xff757780, 0xffd9e2ff,
      0xffb0c6ff, 0xff001945, 0xff2f4578, 0xffdce2f9, 0xffc0c6dc, 0xff151b2c, 0xff404659, 0xfffdd7fa,
      0xffe0bbdd, 0xff2a122c, 0xff593d59, 0xffc5c6d0, 0xff44464f
  };
  private static final int[] ERROR = {
      0xffffffff, 0xfffffbff, 0xffffedea, 0xffffdad6, 0xffffb4ab, 0xffff897d, 0xffff5449, 0xffde3730,
      0xffba1a1a, 0xff93000a, 0xff690005, 0xff410002, 0xff000000
  };

  static Value system(int id) {
    if (id >= 0x0106001d && id < 0x0106001d + SYSTEM.length) return new Value(28, SYSTEM[id - 0x0106001d]);
    if (id >= 0x010600c5 && id < 0x010600c5 + ERROR.length) return new Value(28, ERROR[id - 0x010600c5]);
    return null;
  }

  static final String LIST = "Landroid/content/res/ColorStateList;";
  private final int[][] states;
  private final int[] colors;
  private final int fallback;

  private Colors(int[][] specs, int[] values) {
    if (specs.length != values.length) throw new Vm.Thrown(new IllegalArgumentException("state/color count mismatch"));
    states = specs;
    colors = values;
    int color = values.length == 0 ? 0xffff0000 : values[0];
    for (int i = 0; i < states.length; i++) if (states[i].length == 0) { color = colors[i]; break; }
    fallback = color;
  }

  private Obj peer() {
    Obj result = new Obj(LIST);
    result.data = this;
    return result;
  }

  static Obj single(int argb) { return new Colors(new int[][]{{}}, new int[]{argb}).peer(); }
  static int defaultColor(Obj value) { return ((Colors) value.data).fallback; }

  /** The color for a drawable or view in these states. */
  static int at(Obj list, int[] states) {
    Colors c = (Colors) list.data;
    return c.select(states, c.fallback);
  }
  static boolean stateful(Obj list) {
    Colors c = (Colors) list.data;
    return c.states.length > 0 && c.states[0].length != 0;
  }

  private int select(int[] active, int otherwise) {
    for (int i = 0; i < states.length; i++) if (matches(states[i], active)) return colors[i];
    return otherwise;
  }

  static boolean matches(int[] spec, int[] active) {
    for (int state : spec) {
      if (state == 0) break;
      boolean found = false;
      if (active != null) for (int enabled : active) {
        if (enabled == 0) break;
        if (enabled == Math.abs(state)) { found = true; break; }
      }
      if ((state > 0) != found) return false;
    }
    return true;
  }

  static Obj load(Vm vm, int id, Obj theme) { return load(vm, id, theme, 0); }

  private static Obj load(Vm vm, int id, Obj theme, int depth) {
    Value v = vm.resources.resolve(id, 0);
    if (v == null || depth > 16) throw vm.resources.missing(id);
    if (v.type() >= 28 && v.type() <= 31) return single(v.data());
    if (v.type() != 3) throw vm.resources.missing(id);
    Tag root = Layouts.read(vm, id);
    if (!root.name().equals("selector")) throw vm.resources.missing(id);
    int[][] specs = new int[root.children().size()][];
    int[] colors = new int[specs.length];
    int index = 0;
    for (Tag item : root.children()) {
      if (!item.name().equals("item")) throw vm.resources.missing(id);
      int[] states = new int[item.attrs().items.size()];
      int n = 0, argb = 0xffff00ff;
      float alpha = 1;
      for (Attr attr : item.attrs().items) {
        Value value = attr.value();
        if (value.type() == 2 && theme != null) {
          Obj out = vm.construct(Themes.VALUE);
          if ((int) vm.call(theme, "resolveAttribute", "(I" + Themes.VALUE + "Z)Z", value.data(), out, 0) != 0)
            value = new Value((int) out.fields.get("type"), (int) out.fields.get("data"));
        }
        if (attr.name().equals("color")) {
          if (value.type() == 1) argb = defaultColor(load(vm, value.data(), theme, depth + 1));
          else if (value.type() >= 28 && value.type() <= 31) argb = value.data();
          else if (attr.value().type() == 2 && theme != null) argb = 0xffff00ff; // as a phone shows what a theme lacks
          else throw new UnsupportedOperationException("unresolved selector color in 0x" + Integer.toHexString(id));
        } else if (attr.name().equals("alpha")) {
          if (value.type() == 1) value = vm.resources.resolve(value.data(), 0);
          if (value != null && value.type() == 4) alpha = Float.intBitsToFloat(value.data());
        } else if (attr.name().startsWith("state_")) states[n++] = value.data() == 0 ? -attr.id() : attr.id();
      }
      specs[index] = Arrays.copyOf(states, n);
      colors[index++] = argb & 0xffffff | Math.min(255, Math.max(0, Math.round((argb >>> 24) * alpha))) << 24;
    }
    return new Colors(specs, colors).peer();
  }

  static Object invoke(Obj self, String method, Object[] a) {
    if (method.equals("valueOf(I)" + LIST)) return single((int) a[0]);
    if (method.equals("<init>([[I[I)V")) {
      Object[] input = (Object[]) a[0];
      self.data = new Colors(Arrays.copyOf(input, input.length, int[][].class), (int[]) a[1]);
      return null;
    }
    Colors list = (Colors) self.data;
    return switch (method) {
      case "getDefaultColor()I" -> list.fallback;
      case "isOpaque()Z" -> java.util.Arrays.stream(list.colors).allMatch(c -> c >>> 24 == 255) ? 1 : 0;
      case "isStateful()Z" -> list.states.length != 0 && list.states[0].length != 0 ? 1 : 0;
      case "getColorForState([II)I" -> list.select((int[]) a[0], (int) a[1]);
      case "withAlpha(I)" + LIST -> {
        int[] colors = list.colors.clone();
        for (int i = 0; i < colors.length; i++) colors[i] = colors[i] & 0xffffff | (int) a[0] << 24;
        yield new Colors(list.states, colors).peer();
      }
      default -> throw new UnsupportedOperationException(LIST + "." + method);
    };
  }
}
