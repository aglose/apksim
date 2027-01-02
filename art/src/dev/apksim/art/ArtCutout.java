package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.HashMap;
import java.util.Locale;

/**
 * A display with a cutout, as Developer options' "Simulate a display with a cutout" makes one ({@code cutout NAME},
 * {@code --cutout NAME}): the emulator's overlays, as the default engine's Cutouts has them. An app here reads a cutout's
 * bounds and never its path, so this holds the bounds of each overlay's path in dp, with its curved edges. It stands in for the skin's own ({@link ArtSkin}).
 */
final class ArtCutout {
  static final String NAMES = "none|hole|tall|double|corner|waterfall";

  /** {@code across}: where the hole is between the sides, 0 at the left, 1 in the middle, 2 at the right. */
  private enum Kind {
    NONE(0, 0, 0, 0, 0, 0, false),
    HOLE(0, 15.238f, 14.857f, 48.762f, 48.381f, 0, false),
    TALL(1, -48, 0, 48, 48, 0, false),
    DOUBLE(1, -72, 0, 72, 32, 0, true),
    CORNER(2, -48, 0, 0, 48, 0, false),
    WATERFALL(0, 0, 0, 0, 0, 20, false);

    final int across;
    final float left, top, right, bottom, edge;
    final boolean below; // the same again at the bottom

    Kind(int across, float left, float top, float right, float bottom, float edge, boolean below) {
      this.across = across;
      this.left = left;
      this.top = top;
      this.right = right;
      this.bottom = bottom;
      this.edge = edge;
      this.below = below;
    }
  }

  /** {@code rects}: the bounds at the left, top, right and bottom side, null where there is none. */
  record Shape(int[][] rects, int[] waterfall, int[] safe) {}

  private volatile Kind kind = Kind.NONE;

  private ArtCutout() {}

  static ArtCutout of(Vm vm) { return vm.state(ArtCutout.class, v -> new ArtCutout()); }

  static String parse(String name) {
    if (!name.matches(NAMES)) throw new IllegalArgumentException("--cutout takes none, hole, tall, double, corner or waterfall");
    return name;
  }

  void set(String name) { kind = Kind.valueOf(name.toUpperCase(Locale.ROOT)); }

  boolean on() { return kind != Kind.NONE; }

  /** How far the screen curves over the edge at the top, which is there when a waterfall's display is turned. */
  int edgeTop(Framework fw) {
    Shape s = shape(fw);
    return s == null ? 0 : s.waterfall[1];
  }

  /** On the display as it is turned now: the cutout is at the top of its natural orientation. Null with none. */
  Shape shape(Framework fw) {
    Kind k = kind;
    if (k == Kind.NONE) return null;
    int turn = fw.rotation & 3;
    int w = turn % 2 == 1 ? fw.height : fw.width, h = turn % 2 == 1 ? fw.width : fw.height;
    float d = fw.dpi / 160f;
    int[][] rects = new int[4][];
    int[] waterfall = new int[4], safe = new int[4];
    if (k.bottom > 0) {
      float x = w / 2f * k.across;
      int l = Math.max(0, Math.round(x + k.left * d)), r = Math.min(w, Math.round(x + k.right * d)), deep = Math.round(k.bottom * d);
      put(rects, safe, 1, turn, new int[]{l, Math.round(k.top * d), r, deep}, deep, w, h);
      if (k.below) put(rects, safe, 3, turn, new int[]{l, h - deep, r, h}, deep, w, h);
    }
    int edge = Math.round(k.edge * d);
    for (int side : new int[]{0, 2}) {
      int to = side - turn & 3;
      waterfall[to] = edge;
      safe[to] = Math.max(safe[to], edge);
    }
    return new Shape(rects, waterfall, safe);
  }

  private static void put(int[][] rects, int[] safe, int side, int turn, int[] r, int deep, int w, int h) {
    int to = side - turn & 3;
    rects[to] = ArtSkin.turnRect(r[0], r[1], r[2] - r[0], r[3] - r[1], turn, w, h);
    rects[to][2] += rects[to][0];
    rects[to][3] += rects[to][1];
    safe[to] = deep;
  }

  /** The app's DisplayCutout, as {@link WindowEdges} reads it. */
  Obj object(Framework fw) {
    Shape s = shape(fw);
    if (s == null) return null;
    Obj out = new Obj(WindowEdges.CUTOUT);
    out.fields = new HashMap<>();
    out.fields.put("safe", s.safe);
    out.fields.put("rects", s.rects);
    out.fields.put("waterfall", s.waterfall);
    return out;
  }

  /** CUTOUT as a window at these edges of a W x H display hears of it, in its own coordinates: null where it doesn't touch it. */
  static Obj within(Obj cutout, int left, int top, int right, int bottom, int w, int h) {
    if (cutout == null || right <= left || bottom <= top || left <= 0 && top <= 0 && right >= w && bottom >= h) return cutout;
    Obj out = new Obj(WindowEdges.CUTOUT);
    out.fields = new HashMap<>(cutout.fields);
    int[] off = {left, top, w - right, h - bottom};
    boolean touches = false;
    for (String name : new String[] {"safe", "waterfall"}) {
      if (!(cutout.fields.get(name) instanceof int[] sides)) continue;
      int[] own = new int[4];
      for (int i = 0; i < 4; i++) touches |= (own[i] = Math.max(0, sides[i] - Math.max(0, off[i]))) > 0;
      out.fields.put(name, own);
    }
    if (!touches) return null;
    if (cutout.fields.get("rects") instanceof int[][] rects) {
      int[][] own = new int[rects.length][];
      for (int i = 0; i < rects.length; i++)
        if (rects[i] != null) own[i] = new int[] {rects[i][0] - left, rects[i][1] - top, rects[i][2] - left, rects[i][3] - top};
      out.fields.put("rects", own);
    }
    return out;
  }

  /** Takes PAD at each side, which a window keeps clear of itself, off the cutout that INSETS tell of. */
  static void inset(Obj insets, int[] pad) {
    int far = 1 << 20; // the display's size plays no part
    Obj left = insets.fields.get("cutout") instanceof Obj cutout ? within(cutout, pad[0], pad[1], far - pad[2], far - pad[3], far, far) : null;
    if (left == null) { insets.fields.remove("cutout"); insets.fields.remove("128"); return; }
    int[] safe = (int[]) left.fields.get("safe");
    insets.fields.put("cutout", left);
    insets.fields.put("128", WindowEdges.edges(safe[0], safe[1], safe[2], safe[3]));
  }

  /** {@code cutout [NAME]}: the cutout, and where it is on the display as it is turned now. */
  String command(Framework fw, String arg) {
    String name = arg.trim();
    if (!name.isEmpty()) {
      if (!name.matches(NAMES)) return "error: usage: cutout [" + NAMES + "]";
      set(name);
      ArtSkin.refreshWindows(fw);
      if (fw.vm.processes != null) fw.vm.processes.deviceChanged("cutout", name, "ok");
    }
    StringBuilder b = new StringBuilder(kind.name().toLowerCase(Locale.ROOT));
    Shape s = shape(fw);
    if (s == null) return b.toString();
    b.append(" [");
    String comma = "";
    for (int[] r : s.rects) {
      if (r == null) continue;
      b.append(comma).append(rect(r));
      comma = ", ";
    }
    return b.append("] safe=").append(rect(s.safe)).toString();
  }

  private static String rect(int[] r) {
    return "Rect(" + r[0] + ", " + r[1] + " - " + r[2] + ", " + r[3] + ")";
  }
}
