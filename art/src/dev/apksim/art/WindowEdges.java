package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.HashMap;
import java.util.Map;

/** WindowInsets and its builder. Fields hold one Insets per type bit, which {@link Insets} fills for a window. */
final class WindowEdges {
  static final String WINDOW = "Landroid/view/WindowInsets;", BUILDER = "Landroid/view/WindowInsets$Builder;";
  static final String TYPE = "Landroid/view/WindowInsets$Type;", EDGES = "Landroid/graphics/Insets;";
  static final String CUTOUT = "Landroid/view/DisplayCutout;", CORNER = "Landroid/view/RoundedCorner;";

  static Obj edges(int left, int top, int right, int bottom) {
    Obj result = new Obj(EDGES);
    result.fields = Map.of("left", left, "top", top, "right", right, "bottom", bottom);
    return result;
  }

  static Obj edges(int[] e) { return edges(e[0], e[1], e[2], e[3]); }

  private static int[] stable(Obj insets) {
    int[] out = new int[4];
    for (int bit = 1; bit <= 2; bit++) if (insets.fields != null && insets.fields.get("stable" + bit) instanceof Obj o) {
      int[] v = Rects.get(o);
      for (int i = 0; i < 4; i++) out[i] = Math.max(out[i], v[i]);
    }
    return out;
  }

  private static int visible(Obj insets, boolean ime) {
    return insets.fields != null && insets.fields.get("visible") instanceof Integer v ? v : ime ? 8 : 0;
  }

  static Object invoke(Vm vm, String owner, Obj self, String method, Object[] args, boolean ime) {
    if (owner.equals(CUTOUT)) return cutoutCall(vm, self, method, args);
    if (owner.equals(CORNER)) return cornerCall(vm, self, method, args);
    if (owner.equals(TYPE)) return switch (method) {
      case "statusBars()I" -> 1;
      case "navigationBars()I" -> 2;
      case "captionBar()I" -> 4;
      case "ime()I" -> 8;
      case "systemGestures()I" -> 16;
      case "mandatorySystemGestures()I" -> 32;
      case "tappableElement()I" -> 64;
      case "displayCutout()I" -> 128;
      case "systemOverlays()I" -> 512;
      case "systemBars()I" -> 1 | 2 | 4 | 512;
      case "all()I" -> -1;
      default -> throw new UnsupportedOperationException(owner + method);
    };
    switch (method) {
      case "of(IIII)" + EDGES:
        return edges((int) args[0], (int) args[1], (int) args[2], (int) args[3]);
      case "<init>()V": case "<init>(" + WINDOW + ")V":
        self.fields = new HashMap<>();
        if (args.length > 0 && args[0] instanceof Obj src && src.fields != null) self.fields.putAll(src.fields);
        return null;
      case "build()" + WINDOW: {
        Obj result = new Obj(WINDOW);
        result.fields = new HashMap<>(self.fields);
        return result;
      }
      case "consumeDisplayCutout()" + WINDOW: case "consumeStableInsets()" + WINDOW:
      case "consumeSystemWindowInsets()" + WINDOW: {
        Obj result = new Obj(WINDOW);
        result.fields = self.fields == null ? new HashMap<>() : new HashMap<>(self.fields);
        int consumed = self.data instanceof Integer n ? n : 0;
        // The system window insets are the bars and the keyboard, with the cutout where it counts as one (Insets.system).
        boolean system = method.startsWith("consumeSystem");
        int mask = method.startsWith("consumeDisplay") ? 128 : !system ? 0 : 15 | 16 | 32 | 64 | (Insets.sent(self) ? 128 : 0);
        for (int bit = 1; bit <= 512; bit <<= 1)
          if ((mask & bit) != 0) result.fields.remove(Integer.toString(bit));
        if ((mask & 128) != 0) result.fields.remove("cutout");
        if (mask == 0) { result.fields.remove("stable1"); result.fields.remove("stable2"); }
        // Without a cutout or stable insets left, consuming the system part consumes everything.
        result.data = consumed | (mask == 128 ? 1 : mask == 0 ? 2 : 7);
        return result;
      }
      case "setInsets(I" + EDGES + ")" + BUILDER: {
        int mask = (int) args[0];
        for (int bit = 1; bit <= 512; bit <<= 1)
          if ((mask & bit) != 0) self.fields.put(Integer.toString(bit), args[1]);
        return self;
      }
      case "setVisible(IZ)" + BUILDER: {
        int visible = visible(self, ime);
        self.fields.put("visible", (int) args[1] != 0 ? visible | (int) args[0] : visible & ~(int) args[0]);
        return self;
      }
      case "setInsetsIgnoringVisibility(I" + EDGES + ")" + BUILDER:
        if (((int) args[0] & 8) != 0) throw new Vm.Thrown(new IllegalArgumentException("Maximum inset not available for IME"));
        for (int bit = 1; bit <= 2; bit <<= 1) if (((int) args[0] & bit) != 0) self.fields.put("stable" + bit, args[1]);
        return self;
      case "setDisplayCutout(Landroid/view/DisplayCutout;)" + BUILDER:
        if (args[0] == null) { self.fields.remove("cutout"); self.fields.remove("128"); }
        else {
          self.fields.put("cutout", args[0]);
          if (args[0] instanceof Obj c && c.fields != null && c.fields.get("safe") instanceof int[] s)
            self.fields.put("128", edges(s));
        }
        return self;
      case "setRoundedCorner(ILandroid/view/RoundedCorner;)" + BUILDER:
        if (args[1] == null) self.fields.remove("corner" + (int) args[0]);
        else self.fields.put("corner" + (int) args[0], args[1]);
        return self;
      case "setSystemWindowInsets(" + EDGES + ")" + BUILDER: {
        Obj e = (Obj) args[0];
        self.fields.put("1", edges((int) e.fields.get("left"), (int) e.fields.get("top"), (int) e.fields.get("right"), 0));
        self.fields.put("2", edges(0, 0, 0, (int) e.fields.get("bottom")));
        self.fields.remove("8");
        self.fields.remove("sent"); // the builder takes the system bars alone for them from here
        return self;
      }
      case "setStableInsets(" + EDGES + ")" + BUILDER: {
        Obj e = (Obj) args[0];
        self.fields.put("stable1", edges((int) e.fields.get("left"), (int) e.fields.get("top"), (int) e.fields.get("right"), 0));
        self.fields.put("stable2", edges(0, 0, 0, (int) e.fields.get("bottom")));
        return self;
      }
      case "setSystemGestureInsets(" + EDGES + ")" + BUILDER: self.fields.put("16", args[0]); return self;
      case "setMandatorySystemGestureInsets(" + EDGES + ")" + BUILDER: self.fields.put("32", args[0]); return self;
      case "setTappableElementInsets(" + EDGES + ")" + BUILDER: self.fields.put("64", args[0]); return self;
      case "getSystemWindowInsetLeft()I": return Insets.system(self)[0];
      case "getSystemWindowInsetTop()I": return Insets.system(self)[1];
      case "getSystemWindowInsetRight()I": return Insets.system(self)[2];
      case "getSystemWindowInsetBottom()I": return Insets.system(self)[3];
      case "hasSystemWindowInsets()Z": {
        int[] e = Insets.system(self);
        return (e[0] | e[1] | e[2] | e[3]) != 0 ? 1 : 0;
      }
      case "hasInsets()Z": {
        int[] e = Insets.type(self, 1023);
        return (e[0] | e[1] | e[2] | e[3]) != 0 ? 1 : 0;
      }
      case "hasStableInsets()Z": return stable(self)[1] + stable(self)[3] != 0 ? 1 : 0;
      case "getStableInsetLeft()I": return stable(self)[0];
      case "getStableInsetTop()I": return stable(self)[1];
      case "getStableInsetRight()I": return stable(self)[2];
      case "getStableInsetBottom()I": return stable(self)[3];
      case "getStableInsets()" + EDGES: return edges(stable(self));
      case "getSystemWindowInsets()" + EDGES: return edges(Insets.system(self));
      case "getSystemGestureInsets()" + EDGES: return edges(Insets.type(self, 16));
      case "getMandatorySystemGestureInsets()" + EDGES: return edges(Insets.type(self, 32));
      case "getTappableElementInsets()" + EDGES: return edges(Insets.type(self, 64));
      case "getRoundedCorner(I)Landroid/view/RoundedCorner;":
        return self.fields != null ? self.fields.get("corner" + (int) args[0]) : null;
      case "getPrivacyIndicatorBounds()Landroid/graphics/Rect;": {
        Obj r = new Obj("Landroid/graphics/Rect;");
        r.fields = new HashMap<>(Map.of("left", 0, "top", 0, "right", 0, "bottom", 0));
        return r;
      }
      case "replaceSystemWindowInsets(IIII)" + WINDOW: {
        Obj result = new Obj(WINDOW);
        result.fields = self.fields == null ? new HashMap<>() : new HashMap<>(self.fields);
        result.data = self.data;
        result.fields.remove("8");
        result.fields.remove("sent");
        result.fields.put("1", edges((int) args[0], (int) args[1], (int) args[2], 0));
        result.fields.put("2", edges(0, 0, 0, (int) args[3]));
        return result;
      }
      case "replaceSystemWindowInsets(Landroid/graphics/Rect;)" + WINDOW: {
        int[] r = Rects.get((Obj) args[0]);
        return invoke(vm, owner, self, "replaceSystemWindowInsets(IIII)" + WINDOW, new Object[]{r[0], r[1], r[2], r[3]}, ime);
      }
      case "inset(IIII)" + WINDOW: {
        Obj result = new Obj(WINDOW);
        result.fields = self.fields == null ? new HashMap<>() : new HashMap<>(self.fields);
        result.data = self.data;
        result.fields.replaceAll((key, value) -> {
          if (!(value instanceof Obj o)) return value;
          int[] e = Rects.get(o);
          for (int i = 0; i < 4; i++) e[i] = Math.max(0, e[i] - (int) args[i]);
          return edges(e);
        });
        return result;
      }
      case "getInsetsIgnoringVisibility(I)" + EDGES: {
        int mask = (int) args[0];
        if ((mask & 8) != 0) throw new Vm.Thrown(new IllegalArgumentException("Unable to query the maximum insets for IME"));
        int[] e = Insets.type(self, mask);
        for (int bit = 1; bit <= 2; bit <<= 1)
          if ((mask & bit) != 0 && self.fields != null && self.fields.get("stable" + bit) instanceof Obj o) {
            int[] v = Rects.get(o);
            for (int i = 0; i < 4; i++) e[i] = Math.max(e[i], v[i]);
          }
        return edges(e);
      }
      case "getInsets(I)" + EDGES: {
        int mask = (int) args[0];
        Obj result = edges(0, 0, 0, 0);
        result.fields = new HashMap<>(result.fields);
        if (self.fields != null) for (int bit = 1; bit <= 512; bit <<= 1) {
          if ((mask & bit) == 0 || !(self.fields.get(Integer.toString(bit)) instanceof Obj edge)) continue;
          edge.fields.forEach((name, value) -> result.fields.merge(name, value, (x, y) -> Math.max((int) x, (int) y)));
        }
        return result;
      }
      case "getDisplayCutout()Landroid/view/DisplayCutout;":
        return self.fields != null ? self.fields.get("cutout") : null;
      case "isConsumed()Z": return Integer.valueOf(7).equals(self.data) ? 1 : 0;
      case "isRound()Z": return 0;
      case "isVisible(I)Z": return (visible(self, ime) & (int) args[0]) == (int) args[0] ? 1 : 0;
      default: throw new UnsupportedOperationException(owner + "." + method);
    }
  }

  private static Object cutoutCall(Vm vm, Obj self, String method, Object[] args) {
    int[] safe = self != null && self.fields != null && self.fields.get("safe") instanceof int[] s ? s : new int[4];
    // The bounds at each side; null where there is none.
    int[][] rects = self != null && self.fields != null && self.fields.get("rects") instanceof int[][] r ? r : new int[4][];
    return switch (method) {
      case "getSafeInsetLeft()I" -> safe[0];
      case "getSafeInsetTop()I" -> safe[1];
      case "getSafeInsetRight()I" -> safe[2];
      case "getSafeInsetBottom()I" -> safe[3];
      case "getSafeInsets()" + EDGES -> edges(safe);
      case "getWaterfallInsets()" + EDGES -> self != null && self.fields != null && self.fields.get("waterfall") instanceof int[] w ? edges(w) : edges(0, 0, 0, 0);
      case "getBoundingRects()Ljava/util/List;" -> {
        var list = new java.util.ArrayList<>();
        for (int[] r : rects) if (r != null) list.add(bound(vm, r));
        yield list;
      }
      case "getBoundingRectLeft()Landroid/graphics/Rect;" -> bound(vm, rects[0]);
      case "getBoundingRectTop()Landroid/graphics/Rect;" -> bound(vm, rects[1]);
      case "getBoundingRectRight()Landroid/graphics/Rect;" -> bound(vm, rects[2]);
      case "getBoundingRectBottom()Landroid/graphics/Rect;" -> bound(vm, rects[3]);
      case "equals(Ljava/lang/Object;)Z" -> args[0] instanceof Obj o && o.type.equals(CUTOUT) && o.fields != null
          && java.util.Arrays.equals(safe, (int[]) o.fields.get("safe"))
          && java.util.Arrays.deepEquals(rects, o.fields.get("rects") instanceof int[][] r ? r : new int[4][]) ? 1 : 0;
      case "hashCode()I" -> java.util.Arrays.hashCode(safe);
      case "toString()Ljava/lang/String;" -> "DisplayCutout{insets=" + java.util.Arrays.toString(safe) + "}";
      default -> throw new UnsupportedOperationException(CUTOUT + "." + method);
    };
  }

  private static Obj bound(Vm vm, int[] r) {
    return r == null ? Rects.make(vm, 0, 0, 0, 0) : Rects.make(vm, r[0], r[1], r[2], r[3]);
  }

  private static Object cornerCall(Vm vm, Obj self, String method, Object[] args) {
    int pos = self != null && self.fields != null && self.fields.get("position") instanceof Integer p ? p : 0;
    int radius = self != null && self.fields != null && self.fields.get("radius") instanceof Integer r ? r : 0;
    int cx = self != null && self.fields != null && self.fields.get("cx") instanceof Integer x ? x : 0;
    int cy = self != null && self.fields != null && self.fields.get("cy") instanceof Integer y ? y : 0;
    return switch (method) {
      case "getPosition()I" -> pos;
      case "getRadius()I" -> radius;
      case "getCenter()Landroid/graphics/Point;" -> vm.construct("Landroid/graphics/Point;", "(II)V", cx, cy);
      case "describeContents()I" -> 0;
      case "equals(Ljava/lang/Object;)Z" -> args[0] instanceof Obj o && o.type.equals(CORNER) && o.fields != null
          && Integer.valueOf(pos).equals(o.fields.get("position")) && Integer.valueOf(radius).equals(o.fields.get("radius")) ? 1 : 0;
      case "hashCode()I" -> pos * 31 + radius;
      case "toString()Ljava/lang/String;" -> "RoundedCorner{position=" + pos + ", radius=" + radius + ", center=(" + cx + "," + cy + ")}";
      default -> throw new UnsupportedOperationException(CORNER + "." + method);
    };
  }
}
