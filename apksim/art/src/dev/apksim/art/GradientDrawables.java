package dev.apksim.art;

import static dev.apksim.art.Gfx.f;
import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.awt.BasicStroke;
import java.awt.Shape;
import java.awt.geom.Arc2D;
import java.awt.geom.Ellipse2D;
import java.awt.geom.Line2D;
import java.awt.geom.Path2D;
import java.awt.geom.Rectangle2D;

/** GradientDrawable, the &lt;shape&gt; of XML: rectangles, ovals, lines and rings with fills, gradients and strokes. */
final class GradientDrawables extends Drawables {
  private static final String ORIENTATION = PACKAGE + "GradientDrawable$Orientation;";
  /** Orientation constants in the order of angles 0, 45, 90 ... 315. */
  private static final String[] ANGLES = {"LEFT_RIGHT", "BL_TR", "BOTTOM_TOP", "BR_TL", "RIGHT_LEFT", "TR_BL", "TOP_BOTTOM", "TL_BR"};

  private int kind; // rectangle, oval, line, ring
  private Obj fill, border;
  private int[] colors;
  private float[] offsets;
  private String orientation = "TOP_BOTTOM";
  private int type; // linear, radial, sweep
  private float centerX = .5f, centerY = .5f, radius = .5f, corner;
  private int radiusUnit; // pixels, fraction of the shorter side, fraction of the parent
  private float[] corners;
  private int line = -1, w = -1, h = -1;
  private float dash, gap;
  private int[] pad;
  private int innerRadius = -1, thickness = -1;
  private float innerRatio = 3, thicknessRatio = 9;
  private boolean useLevel, levelShape = true;

  @Override int width() { return w; }
  @Override int height() { return h; }
  @Override int[] padding() { return pad; }
  @Override boolean stateful() {
    return super.stateful() || fill != null && Colors.stateful(fill) || border != null && Colors.stateful(border);
  }
  @Override boolean onState(int[] now) {
    if (!stateful()) return false;
    invalidate();
    return true;
  }
  @Override boolean onLevel(int now) {
    if (!useLevel && !(kind == 3 && levelShape)) return false;
    invalidate();
    return true;
  }

  private Rectangle2D area() {
    double in = line > 0 ? line / 2. : 0;
    return new Rectangle2D.Double(left + in, top + in, right - left - 2 * in, bottom - top - 2 * in);
  }

  private Shape shape(Rectangle2D r) {
    switch (kind) {
      case 1: return new Ellipse2D.Double(r.getX(), r.getY(), r.getWidth(), r.getHeight());
      case 2: return new Line2D.Double(r.getX(), r.getCenterY(), r.getMaxX(), r.getCenterY());
      case 3: {
        double thick = thickness >= 0 ? thickness : r.getWidth() / thicknessRatio, in = innerRadius >= 0 ? innerRadius : r.getWidth() / innerRatio;
        double sweep = levelShape ? 360. * level / 10000 : 360, out = in + thick, x = r.getCenterX(), y = r.getCenterY();
        if (sweep <= 0) return new Path2D.Double();
        Path2D ring = new Path2D.Double(Path2D.WIND_EVEN_ODD);
        if (sweep >= 360) {
          ring.append(new Ellipse2D.Double(x - out, y - out, 2 * out, 2 * out), false);
          ring.append(new Ellipse2D.Double(x - in, y - in, 2 * in, 2 * in), false);
        } else {
          ring.append(new Arc2D.Double(x - out, y - out, 2 * out, 2 * out, 0, -sweep, Arc2D.OPEN), false);
          ring.append(new Arc2D.Double(x - in, y - in, 2 * in, 2 * in, -sweep, sweep, Arc2D.OPEN), true);
          ring.closePath();
        }
        return ring;
      }
      default: {
        if (corners != null) return Paths.rounded(r, corners, true);
        double round = Math.min(corner, Math.min(r.getWidth(), r.getHeight()) / 2);
        return round > 0 ? Paths.rounded(r, round, round) : r;
      }
    }
  }

  private Shading shading(Rectangle2D r) {
    double level = useLevel ? this.level / 10000. : 1;
    int[] used = colors;
    double l = r.getX(), t = r.getY(), x = l + r.getWidth(), y = t + r.getHeight();
    float[] stops = offsets;
    if (type == 0) {
      double x0 = l, y0 = t, x1 = l, y1 = t;
      switch (orientation) {
        case "TOP_BOTTOM" -> y1 = level * y;
        case "BOTTOM_TOP" -> { y0 = y; y1 = level * t; }
        case "LEFT_RIGHT" -> x1 = level * x;
        case "RIGHT_LEFT" -> { x0 = x; x1 = level * l; }
        case "TR_BL" -> { x0 = x; x1 = level * l; y1 = level * y; }
        case "BR_TL" -> { x0 = x; y0 = y; x1 = level * l; y1 = level * t; }
        case "BL_TR" -> { y0 = y; x1 = level * x; y1 = level * t; }
        default -> { x1 = level * x; y1 = level * y; }
      }
      return Shading.linear(x0, y0, x1, y1, used, stops, "CLAMP");
    }
    double cx = l + r.getWidth() * centerX, cy = t + r.getHeight() * centerY;
    if (type == 1) {
      double size = radius;
      if (radiusUnit == 1) size *= Math.min(w >= 0 ? w : r.getWidth(), h >= 0 ? h : r.getHeight());
      else if (radiusUnit == 2) size *= Math.min(r.getWidth(), r.getHeight());
      if (useLevel) size *= level;
      return Shading.radial(cx, cy, Math.max(size, .001), used, stops, "CLAMP");
    }
    if (useLevel) {
      // The sweep shows as much of the circle as the level says, the rest keeps the last color.
      int n = colors.length;
      used = java.util.Arrays.copyOf(colors, n + 1);
      used[n] = colors[n - 1];
      stops = new float[n + 1];
      for (int i = 0; i < n; i++) stops[i] = (float) (i * level / (n - 1));
      stops[n] = 1;
    }
    return Shading.sweep(cx, cy, used, stops);
  }

  @Override void draw(GuestCanvas c) {
    Rectangle2D r = area();
    if (r.isEmpty()) return;
    int solid = fill == null ? 0 : Colors.at(fill, states), edge = border == null ? 0 : Colors.at(border, states);
    boolean fills = kind != 2 && (colors != null || solid >>> 24 != 0), strokes = line > 0 && edge >>> 24 != 0;
    Obj tone = tone();
    Shape shape = shape(r);
    // Fade fill and border as one picture where they overlap.
    boolean group = alpha < 255 && fills && strokes;
    if (group) c.saveLayer(new Rectangle2D.Double(left, top, right - left, bottom - top), new Ink(alpha << 24), null);
    if (fills) {
      Ink ink = new Ink(colors != null ? 0xff000000 : solid);
      if (!group) ink.color = faded(ink.color);
      ink.colorFilter = tone;
      if (colors != null) {
        ink.shader = new Obj("Landroid/graphics/Shader;");
        ink.shader.data = shading(r);
      }
      c.draw(shape, ink);
    }
    if (strokes) {
      Ink ink = new Ink(edge);
      if (!group) ink.color = faded(edge);
      ink.colorFilter = tone;
      ink.style = 1;
      ink.width = line;
      if (dash > 0 && gap > 0) {
        BasicStroke dashes = new BasicStroke(line, BasicStroke.CAP_BUTT, BasicStroke.JOIN_MITER, 4, new float[]{dash, gap}, 0);
        ink.style = 0;
        c.draw(dashes.createStrokedShape(shape), ink);
      } else c.draw(shape, ink);
    }
    if (group) c.restore();
  }

  @Override int opacity() {
    if (alpha != 255 || kind != 0 || corner > 0 || corners != null) return -3;
    if (colors != null) { for (int color : colors) if (color >>> 24 != 255) return -3; return -1; }
    return fill != null && Colors.at(fill, states) >>> 24 == 255 ? -1 : -3;
  }

  @Override void outline(Obj out) {
    if (right <= left || bottom <= top) return;
    boolean opaque = colors != null || fill != null && Colors.at(fill, states) >>> 24 != 0;
    if (colors != null) for (int color : colors) opaque &= color >>> 24 != 0;
    switch (kind) {
      case 0 -> {
        if (corners != null) out.data = new Paths.Trace(Paths.rounded(rect(), corners, true));
        else vm.call(out, "setRoundRect", "(IIIIF)V", left, top, right, bottom,
            Gfx.bits(Math.min(corner, Math.min(right - left, bottom - top) / 2f)));
      }
      case 1 -> vm.call(out, "setOval", "(IIII)V", left, top, right, bottom);
      case 2 -> {
        int half = line <= 0 ? 0 : (int) Math.ceil(line / 2f), mid = (top + bottom) / 2;
        vm.call(out, "setRect", "(IIII)V", left, mid - half, right, mid + half);
      }
      default -> { return; }
    }
    Beans.set(out, "alpha", Gfx.bits(opaque ? alpha / 255. : 0));
  }

  @Override Drawables copy() {
    GradientDrawables g = new GradientDrawables();
    g.kind = kind;
    g.fill = fill;
    g.border = border;
    g.colors = colors;
    g.offsets = offsets;
    g.orientation = orientation;
    g.type = type;
    g.centerX = centerX;
    g.centerY = centerY;
    g.radius = radius;
    g.radiusUnit = radiusUnit;
    g.corner = corner;
    g.corners = corners == null ? null : corners.clone();
    g.line = line;
    g.w = w;
    g.h = h;
    g.dash = dash;
    g.gap = gap;
    g.pad = pad;
    g.innerRadius = innerRadius;
    g.innerRatio = innerRatio;
    g.thickness = thickness;
    g.thicknessRatio = thicknessRatio;
    g.useLevel = useLevel;
    g.levelShape = levelShape;
    return g.like(this);
  }

  // ---- XML ----

  @Override void inflate(DrawableXml xml) {
    kind = xml.whole("shape", 0);
    innerRadius = xml.size("innerRadius", -1);
    innerRatio = xml.number("innerRadiusRatio", 3);
    thickness = xml.size("thickness", -1);
    thicknessRatio = xml.number("thicknessRatio", 9);
    levelShape = xml.flag("useLevel", true);
    xml.common(this);
    for (DrawableXml child : xml.children()) switch (child.name()) {
      case "solid" -> { fill = child.colors("color"); colors = null; }
      case "size" -> { w = child.size("width", -1); h = child.size("height", -1); }
      case "padding" -> pad = new int[]{child.offset("left", 0), child.offset("top", 0), child.offset("right", 0), child.offset("bottom", 0)};
      case "corners" -> {
        corner = child.size("radius", 0);
        int[] each = {child.size("topLeftRadius", (int) corner), child.size("topRightRadius", (int) corner),
            child.size("bottomRightRadius", (int) corner), child.size("bottomLeftRadius", (int) corner)};
        boolean same = true;
        for (int r : each) same &= r == (int) corner;
        if (!same) corners = new float[]{each[0], each[0], each[1], each[1], each[2], each[2], each[3], each[3]};
      }
      case "stroke" -> {
        line = child.size("width", 0);
        border = child.colors("color");
        dash = child.number("dashWidth", 0);
        gap = child.number("dashGap", 0);
      }
      case "gradient" -> gradient(child);
      default -> throw new UnsupportedOperationException("<shape> with <" + child.name() + ">");
    }
  }

  private void gradient(DrawableXml xml) {
    int first = xml.color("startColor", 0), last = xml.color("endColor", 0);
    centerX = center(xml, "centerX");
    centerY = center(xml, "centerY");
    if (xml.has("centerColor")) {
      colors = new int[]{first, xml.color("centerColor", 0), last};
      // The middle color of a linear gradient sits at whichever center was moved.
      offsets = new float[]{0, centerX != .5f ? centerX : centerY, 1};
    } else {
      colors = new int[]{first, last};
      offsets = null;
    }
    fill = null;
    useLevel = xml.flag("useLevel", false);
    type = xml.whole("type", 0);
    orientation = ANGLES[Math.floorMod((int) xml.number("angle", 0), 360) / 45];
    if (type == 1) {
      float[] share = xml.fraction("gradientRadius");
      if (share != null) { radius = share[0]; radiusUnit = share[1] == 1 ? 2 : 1; }
      else if (xml.has("gradientRadius")) { radius = xml.number("gradientRadius", 0); radiusUnit = 0; }
      else throw new Vm.Thrown(new RuntimeException("<gradient> tag requires 'gradientRadius' attribute with radial type"));
    }
  }

  private static float center(DrawableXml xml, String key) {
    float[] share = xml.fraction(key);
    return share != null ? share[0] : xml.number(key, .5f);
  }

  // ---- calls ----

  @Override Object call(String name, String method, Object[] a) {
    switch (name) {
      case "<init>", "setOrientation" -> {
        if (a[0] != null) orientation = (String) Gfx.data(a[0]);
        if (a.length > 1) colors((int[]) a[1], null);
        if (name.equals("<init>")) return null;
      }
      case "getOrientation" -> { return vm.framework.graphics.constant(ORIENTATION, orientation); }
      case "setShape" -> kind = (int) a[0];
      case "getShape" -> { return kind; }
      case "setColor" -> {
        fill = a[0] instanceof Integer color ? Colors.single(color) : (Obj) a[0];
        colors = null;
      }
      case "getColor" -> { return colors != null ? null : fill; }
      case "setColors" -> colors((int[]) a[0], a.length > 1 ? (float[]) a[1] : null);
      case "getColors" -> { return colors == null ? null : colors.clone(); }
      case "setCornerRadius" -> { corner = Math.max(0, f(a[0])); corners = null; }
      case "getCornerRadius" -> { return Gfx.bits(corner); }
      case "setCornerRadii" -> { corners = a[0] == null ? null : ((float[]) a[0]).clone(); if (corners == null) corner = 0; }
      case "getCornerRadii" -> {
        if (corners == null) throw new Vm.Thrown(new NullPointerException("no corner radii"));
        return corners.clone();
      }
      case "setStroke" -> {
        line = (int) a[0];
        border = a[1] instanceof Integer color ? Colors.single(color) : (Obj) a[1];
        dash = a.length > 2 ? f(a[2]) : 0;
        gap = a.length > 2 ? f(a[3]) : 0;
      }
      case "setSize" -> { w = (int) a[0]; h = (int) a[1]; }
      case "setGradientType" -> type = (int) a[0];
      case "getGradientType" -> { return type; }
      case "setGradientCenter" -> { centerX = f(a[0]); centerY = f(a[1]); }
      case "getGradientCenterX" -> { return Gfx.bits(centerX); }
      case "getGradientCenterY" -> { return Gfx.bits(centerY); }
      case "setGradientRadius" -> { radius = f(a[0]); radiusUnit = 0; }
      case "getGradientRadius" -> {
        double r = radius;
        if (radiusUnit != 0) r *= Math.min(right - left, bottom - top);
        return type == 1 ? Gfx.bits(r) : 0;
      }
      case "setUseLevel" -> useLevel = (int) a[0] != 0;
      case "getUseLevel" -> { return useLevel ? 1 : 0; }
      case "setPadding" -> pad = new int[]{(int) a[0], (int) a[1], (int) a[2], (int) a[3]};
      case "setInnerRadius" -> innerRadius = (int) a[0];
      case "getInnerRadius" -> { return innerRadius; }
      case "setInnerRadiusRatio" -> innerRatio = f(a[0]);
      case "getInnerRadiusRatio" -> { return Gfx.bits(innerRatio); }
      case "setThickness" -> thickness = (int) a[0];
      case "getThickness" -> { return thickness; }
      case "setThicknessRatio" -> thicknessRatio = f(a[0]);
      case "getThicknessRatio" -> { return Gfx.bits(thicknessRatio); }
      default -> { return Platform.MISSING; }
    }
    invalidate();
    return null;
  }

  private void colors(int[] all, float[] at) {
    colors = all == null ? null : all.clone();
    offsets = at == null ? null : at.clone();
    fill = null;
    if (colors != null && colors.length == 1) colors = new int[]{colors[0], colors[0]};
  }
}
