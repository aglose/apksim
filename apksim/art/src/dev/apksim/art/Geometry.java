package dev.apksim.art;

import static dev.apksim.art.Gfx.bits;
import static dev.apksim.art.Gfx.f;
import dev.apksim.art.Vm.Obj;
import java.awt.geom.Rectangle2D;
import java.util.HashMap;

/** Rect, RectF, Point, PointF and Insets. Their public fields live in Obj.fields under plain names. */
final class Geometry {
  static final String RECT = "Landroid/graphics/Rect;", RECTF = "Landroid/graphics/RectF;";
  private static final String POINT = "Landroid/graphics/Point;", POINTF = "Landroid/graphics/PointF;";
  static final String INSETS = "Landroid/graphics/Insets;";
  private static final String[] SIDES = {"left", "top", "right", "bottom"};

  static boolean rect(String owner) { return owner.equals(RECT) || owner.equals(RECTF); }
  static boolean handles(String owner) {
    return rect(owner) || owner.equals(POINT) || owner.equals(POINTF) || owner.equals(INSETS);
  }

  static int get(Obj o, String key) { return o.fields == null ? 0 : (int) o.fields.getOrDefault(key, 0); }

  private static void put(Obj o, Object... values) {
    if (o.fields == null) o.fields = new HashMap<>();
    for (int i = 0; i < values.length; i++) o.fields.put(SIDES[i], values[i]);
  }

  static Obj rect(Vm vm, int l, int t, int r, int b) {
    Obj o = vm.allocate(RECT);
    put(o, l, t, r, b);
    return o;
  }

  static void set(Obj rect, int l, int t, int r, int b) { put(rect, l, t, r, b); }

  /** Store in the units of the destination: rounded outwards for Rect. */
  static void set(Obj rect, Rectangle2D r) {
    if (floating(rect)) put(rect, bits(r.getMinX()), bits(r.getMinY()), bits(r.getMaxX()), bits(r.getMaxY()));
    else put(rect, (int) Math.floor(r.getMinX() + 1e-4), (int) Math.floor(r.getMinY() + 1e-4),
        (int) Math.ceil(r.getMaxX() - 1e-4), (int) Math.ceil(r.getMaxY() - 1e-4));
  }

  /** A guest subclass of Rect or RectF keeps the units of its platform parent. */
  private static boolean floating(Obj o) {
    if (o.type.equals(RECTF) || o.type.equals(POINTF)) return true;
    return o.data == RECTF;
  }

  static double side(Obj rect, String key) {
    int v = get(rect, key);
    return floating(rect) ? f(v) : v;
  }

  static Rectangle2D bounds(Obj rect) {
    double l = side(rect, "left"), t = side(rect, "top");
    return new Rectangle2D.Double(l, t, side(rect, "right") - l, side(rect, "bottom") - t);
  }

  static boolean same(Obj x, Obj y) {
    if (!x.type.equals(y.type)) return false;
    String[] keys = x.type.equals(POINT) || x.type.equals(POINTF) ? new String[]{"x", "y"} : SIDES;
    for (String key : keys) if (side(x, key) != side(y, key)) return false;
    return true;
  }

  static int hash(Obj o) {
    int h = 0;
    for (String key : o.type.equals(POINT) || o.type.equals(POINTF) ? new String[]{"x", "y"} : SIDES) h = 31 * h + get(o, key);
    return h;
  }

  private static String number(boolean fp, double v) { return fp ? Float.toString((float) v) : Integer.toString((int) v); }

  static Object invoke(Vm vm, String owner, Obj o, String method, Object[] a) {
    if (o != null && !o.type.equals(owner) && owner.equals(RECTF)) o.data = RECTF;
    if (rect(owner)) return rectangle(vm, owner, o, method, a);
    if (owner.equals(INSETS)) return insets(vm, o, method, a);
    boolean fp = owner.equals(POINTF);
    if (o == null) {
      if (method.equals("length(FF)F")) return bits(Math.hypot(f(a[0]), f(a[1])));
      throw new UnsupportedOperationException(owner + "." + method);
    }
    if (o.fields == null) o.fields = new HashMap<>();
    int x = get(o, "x"), y = get(o, "y");
    switch (method) {
      case "<init>()V", "<init>(FF)V", "<init>(II)V", "set(FF)V", "set(II)V" -> {
        o.fields.put("x", a.length == 0 ? 0 : a[0]);
        o.fields.put("y", a.length == 0 ? 0 : a[1]);
      }
      case "<init>(Landroid/graphics/Point;)V", "<init>(Landroid/graphics/PointF;)V", "set(Landroid/graphics/PointF;)V" -> {
        Obj from = (Obj) a[0];
        boolean convert = fp && !floating(from);
        o.fields.put("x", convert ? bits(get(from, "x")) : get(from, "x"));
        o.fields.put("y", convert ? bits(get(from, "y")) : get(from, "y"));
      }
      case "negate()V" -> {
        o.fields.put("x", fp ? bits(-f(x)) : -x);
        o.fields.put("y", fp ? bits(-f(y)) : -y);
      }
      case "offset(II)V", "offset(FF)V" -> {
        o.fields.put("x", fp ? bits(f(x) + f(a[0])) : x + (int) a[0]);
        o.fields.put("y", fp ? bits(f(y) + f(a[1])) : y + (int) a[1]);
      }
      case "equals(II)Z", "equals(FF)Z" -> { return x == (int) a[0] && y == (int) a[1] ? 1 : 0; }
      case "equals(Ljava/lang/Object;)Z" -> { return a[0] instanceof Obj other && same(o, other) ? 1 : 0; }
      case "hashCode()I" -> { return hash(o); }
      case "length()F" -> { return bits(Math.hypot(f(x), f(y))); }
      case "toString()Ljava/lang/String;" -> {
        return (fp ? "PointF(" : "Point(") + number(fp, side(o, "x")) + ", " + number(fp, side(o, "y")) + ")";
      }
      default -> throw new UnsupportedOperationException(owner + "." + method);
    }
    return null;
  }

  static Obj insets(Vm vm, int l, int t, int r, int b) {
    Obj o = vm.allocate(INSETS);
    put(o, l, t, r, b);
    return o;
  }

  private static Object insets(Vm vm, Obj o, String method, Object[] a) {
    if (o == null) switch (method) {
      case "of(IIII)Landroid/graphics/Insets;" -> { return insets(vm, (int) a[0], (int) a[1], (int) a[2], (int) a[3]); }
      case "of(Landroid/graphics/Rect;)Landroid/graphics/Insets;" -> {
        Obj r = (Obj) a[0];
        return insets(vm, get(r, "left"), get(r, "top"), get(r, "right"), get(r, "bottom"));
      }
      case "add(Landroid/graphics/Insets;Landroid/graphics/Insets;)Landroid/graphics/Insets;",
           "subtract(Landroid/graphics/Insets;Landroid/graphics/Insets;)Landroid/graphics/Insets;",
           "max(Landroid/graphics/Insets;Landroid/graphics/Insets;)Landroid/graphics/Insets;",
           "min(Landroid/graphics/Insets;Landroid/graphics/Insets;)Landroid/graphics/Insets;" -> {
        int[] r = new int[4];
        for (int i = 0; i < 4; i++) {
          int x = get((Obj) a[0], SIDES[i]), y = get((Obj) a[1], SIDES[i]);
          r[i] = method.startsWith("add") ? x + y : method.startsWith("sub") ? x - y
              : method.startsWith("max") ? Math.max(x, y) : Math.min(x, y);
        }
        return insets(vm, r[0], r[1], r[2], r[3]);
      }
    } else switch (method) {
      case "equals(Ljava/lang/Object;)Z" -> { return a[0] instanceof Obj other && same(o, other) ? 1 : 0; }
      case "hashCode()I" -> { return hash(o); }
      case "toString()Ljava/lang/String;" -> {
        return "Insets{left=" + get(o, "left") + ", top=" + get(o, "top") + ", right=" + get(o, "right")
            + ", bottom=" + get(o, "bottom") + "}";
      }
    }
    throw new UnsupportedOperationException(INSETS + "." + method);
  }

  // Arithmetic is on doubles. Every int and float is exact there, so results round once when stored.
  private static Object rectangle(Vm vm, String owner, Obj o, String method, Object[] a) {
    boolean fp = owner.equals(RECTF);
    double[] v = new double[4];
    double[] arg = new double[4];
    int count = 0;
    boolean other = a.length > 0 && a[a.length - 1] instanceof Obj peer && peer.fields != null && handles(peer.type) || a.length > 0
        && a[a.length - 1] instanceof Obj sub && (vm.isInstance(sub, RECT) || vm.isInstance(sub, RECTF));
    if (o != null) for (int i = 0; i < 4; i++) v[i] = side(o, SIDES[i]);
    if (other && !method.startsWith("round")) {
      for (int i = 0; i < 4; i++) arg[i] = side((Obj) a[a.length - 1], SIDES[i]);
      count = 4;
    } else for (Object x : a) if (x instanceof Integer n && count < 4) arg[count++] = fp ? f(n) : n;
    if (o == null) {
      switch (method) {
        case "intersects(Landroid/graphics/Rect;Landroid/graphics/Rect;)Z", "intersects(Landroid/graphics/RectF;Landroid/graphics/RectF;)Z" -> {
          for (int i = 0; i < 4; i++) v[i] = side((Obj) a[0], SIDES[i]);
          return v[0] < arg[2] && arg[0] < v[2] && v[1] < arg[3] && arg[1] < v[3] ? 1 : 0;
        }
        case "unflattenFromString(Ljava/lang/String;)Landroid/graphics/Rect;" -> {
          if (a[0] == null || !((String) a[0]).matches("-?\\d+ -?\\d+ -?\\d+ -?\\d+")) return null;
          String[] n = ((String) a[0]).split(" ");
          return rect(vm, Integer.parseInt(n[0]), Integer.parseInt(n[1]), Integer.parseInt(n[2]), Integer.parseInt(n[3]));
        }
        default -> throw new UnsupportedOperationException(owner + "." + method);
      }
    }
    String name = method.substring(0, method.indexOf('('));
    double l = v[0], t = v[1], r = v[2], b = v[3];
    boolean empty = !(l < r && t < b);
    switch (name) {
      case "<init>", "set", "setEmpty" -> { store(o, fp, arg); return null; }
      case "offset" -> { store(o, fp, l + arg[0], t + arg[1], r + arg[0], b + arg[1]); return null; }
      case "offsetTo" -> { store(o, fp, arg[0], arg[1], arg[0] + r - l, arg[1] + b - t); return null; }
      case "inset" -> {
        if (count == 4) store(o, fp, l + arg[0], t + arg[1], r - arg[2], b - arg[3]);
        else store(o, fp, l + arg[0], t + arg[1], r - arg[0], b - arg[1]);
        return null;
      }
      case "contains" -> {
        boolean in = !empty && l <= arg[0] && t <= arg[1]
            && (count == 2 ? arg[0] < r && arg[1] < b : r >= arg[2] && b >= arg[3]);
        return in ? 1 : 0;
      }
      case "intersects" -> { return l < arg[2] && arg[0] < r && t < arg[3] && arg[1] < b ? 1 : 0; }
      case "setIntersect" -> {
        for (int i = 0; i < 4; i++) v[i] = side((Obj) a[0], SIDES[i]);
        if (!(v[0] < arg[2] && arg[0] < v[2] && v[1] < arg[3] && arg[1] < v[3])) return 0;
        store(o, fp, Math.max(v[0], arg[0]), Math.max(v[1], arg[1]), Math.min(v[2], arg[2]), Math.min(v[3], arg[3]));
        return 1;
      }
      case "intersect", "intersectUnchecked" -> {
        if (name.equals("intersect") && !(l < arg[2] && arg[0] < r && t < arg[3] && arg[1] < b)) return 0;
        store(o, fp, Math.max(l, arg[0]), Math.max(t, arg[1]), Math.min(r, arg[2]), Math.min(b, arg[3]));
        return 1;
      }
      case "union" -> {
        if (count == 2) store(o, fp, Math.min(l, arg[0]), Math.min(t, arg[1]), Math.max(r, arg[0]), Math.max(b, arg[1]));
        else if (arg[0] < arg[2] && arg[1] < arg[3]) {
          if (empty) store(o, fp, arg);
          else store(o, fp, Math.min(l, arg[0]), Math.min(t, arg[1]), Math.max(r, arg[2]), Math.max(b, arg[3]));
        }
        return null;
      }
      case "sort" -> { store(o, fp, Math.min(l, r), Math.min(t, b), Math.max(l, r), Math.max(t, b)); return null; }
      case "isEmpty" -> { return empty ? 1 : 0; }
      case "width" -> { return fp ? bits((float) r - (float) l) : (int) r - (int) l; }
      case "height" -> { return fp ? bits((float) b - (float) t) : (int) b - (int) t; }
      case "centerX" -> { return fp ? bits((l + r) * .5) : (int) l + (int) r >> 1; }
      case "centerY" -> { return fp ? bits((t + b) * .5) : (int) t + (int) b >> 1; }
      case "exactCenterX" -> { return bits((l + r) * .5); }
      case "exactCenterY" -> { return bits((t + b) * .5); }
      case "round", "roundOut" -> {
        boolean out = name.equals("roundOut");
        put((Obj) a[0], (int) (out ? Math.floor(l) : Math.floor(l + .5)), (int) (out ? Math.floor(t) : Math.floor(t + .5)),
            (int) (out ? Math.ceil(r) : Math.floor(r + .5)), (int) (out ? Math.ceil(b) : Math.floor(b + .5)));
        return null;
      }
      case "equals" -> { return a[0] instanceof Obj x && same(o, x) ? 1 : 0; }
      case "hashCode" -> { return hash(o); }
      case "describeContents" -> { return 0; }
      case "flattenToString" -> { return (int) l + " " + (int) t + " " + (int) r + " " + (int) b; }
      case "toShortString" -> {
        return "[" + number(fp, l) + "," + number(fp, t) + "][" + number(fp, r) + "," + number(fp, b) + "]";
      }
      case "toString" -> {
        return fp ? "RectF(" + (float) l + ", " + (float) t + ", " + (float) r + ", " + (float) b + ")"
            : "Rect(" + (int) l + ", " + (int) t + " - " + (int) r + ", " + (int) b + ")";
      }
      default -> throw new UnsupportedOperationException(owner + "." + method);
    }
  }

  private static void store(Obj o, boolean fp, double... v) {
    if (fp) put(o, bits(v[0]), bits(v[1]), bits(v[2]), bits(v[3]));
    else put(o, (int) (long) v[0], (int) (long) v[1], (int) (long) v[2], (int) (long) v[3]);
  }
}
