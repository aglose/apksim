package dev.apksim.art;

import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;
import java.awt.geom.Path2D;
import java.awt.geom.Rectangle2D;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** VectorDrawable: groups, paths and clips in viewport units, scaled to the bounds. */
final class VectorDrawables extends Drawables {
  /** One element. Numbers keep the attribute names, which are also what animations address. */
  private static final class Node {
    final String kind; // group, path, clip-path
    String name;
    final Map<String, Float> numbers = new HashMap<>();
    List<VectorPath.Node> path = List.of();
    Path2D shape;
    boolean evenOdd;
    Object fill, stroke; // a color list, or a Fill for a gradient
    final List<Node> children = new ArrayList<>();

    Node(String kind) { this.kind = kind; }
    Node(Node from) {
      this(from.kind);
      name = from.name;
      numbers.putAll(from.numbers);
      path = from.path;
      shape = from.shape;
      evenOdd = from.evenOdd;
      fill = from.fill;
      stroke = from.stroke;
      for (Node child : from.children) children.add(new Node(child));
    }
    float number(String key) {
      Float set = numbers.get(key);
      return set != null ? set : switch (key) {
        case "scaleX", "scaleY", "fillAlpha", "strokeAlpha", "trimPathEnd", "alpha" -> 1;
        case "strokeMiterLimit" -> 4;
        default -> 0;
      };
    }
    void path(List<VectorPath.Node> next) {
      path = next;
      shape = VectorPath.build(next);
      shape.setWindingRule(evenOdd ? Path2D.WIND_EVEN_ODD : Path2D.WIND_NON_ZERO);
    }
    Node find(String wanted) {
      if (wanted.equals(name)) return this;
      for (Node child : children) {
        Node found = child.find(wanted);
        if (found != null) return found;
      }
      return null;
    }
    int paths() {
      int n = kind.equals("path") ? 1 : 0;
      for (Node child : children) n += child.paths();
      return n;
    }
  }

  /** A gradient used as a fill, in the vector's own coordinates. */
  private interface Fill { Shading make(); }

  private Node root = new Node("group");
  private float w = -1, h = -1, viewWidth, viewHeight, whole = 1;
  private boolean mirror;

  @Override int width() { return Math.round(w); }
  @Override int height() { return Math.round(h); }
  @Override boolean mirrored() { return mirror; }
  @Override boolean onDirection(int now) { return mirror; }
  @Override boolean stateful() { return super.stateful() || stateful(root); }
  private static boolean stateful(Node node) {
    if (node.fill instanceof Obj list && Colors.stateful(list) || node.stroke instanceof Obj edge && Colors.stateful(edge)) return true;
    for (Node child : node.children) if (stateful(child)) return true;
    return false;
  }
  @Override boolean onState(int[] now) {
    if (!stateful()) return false;
    invalidate();
    return true;
  }

  @Override Drawables copy() {
    VectorDrawables v = new VectorDrawables();
    v.root = new Node(root);
    v.w = w;
    v.h = h;
    v.viewWidth = viewWidth;
    v.viewHeight = viewHeight;
    v.whole = whole;
    v.mirror = mirror;
    return v.like(this);
  }

  // ---- drawing ----

  @Override void draw(GuestCanvas c) {
    if (right <= left || bottom <= top) return;
    Obj tone = tone();
    double a = whole * alpha / 255.;
    if (a <= 0 && tone == null) return;
    // Overlapping paths must fade and take the filter as one picture; a single one can do so by itself.
    boolean group = (a < 1 || filter != null || tone != null && tintMode != Blend.SRC_IN) && root.paths() > 1;
    c.save();
    c.clip(rect(), "INTERSECT");
    if (group) {
      Ink ink = new Ink((int) Math.round(a * 255) << 24);
      ink.colorFilter = tone;
      c.saveLayer(rect(), ink, null);
      tone = null;
      a = 1;
    }
    AffineTransform m = AffineTransform.getTranslateInstance(left, top);
    if (mirror && direction == 1) {
      m.translate(right - left, 0);
      m.scale(-1, 1);
    }
    double sx = (right - left) / (double) viewWidth, sy = (bottom - top) / (double) viewHeight;
    m.scale(sx, sy);
    draw(c, root, m, new AffineTransform(), Math.min(sx, sy), a, tone);
    if (group) c.restore();
    c.restore();
  }

  private void draw(GuestCanvas c, Node group, AffineTransform view, AffineTransform outer, double unit, double alpha, Obj tone) {
    AffineTransform m = new AffineTransform(outer);
    float px = group.number("pivotX"), py = group.number("pivotY");
    m.translate(group.number("translateX") + px, group.number("translateY") + py);
    m.rotate(Math.toRadians(group.number("rotation")));
    m.scale(group.number("scaleX"), group.number("scaleY"));
    m.translate(-px, -py);
    boolean clipped = false;
    for (Node node : group.children) {
      switch (node.kind) {
        case "group" -> draw(c, node, view, m, unit, alpha, tone);
        case "clip-path" -> {
          if (!clipped) c.save();
          clipped = true;
          AffineTransform all = new AffineTransform(view);
          all.concatenate(m);
          c.clip(node.shape == null ? new Rectangle2D.Double() : all.createTransformedShape(node.shape), "INTERSECT");
        }
        default -> path(c, node, view, m, unit, alpha, tone);
      }
    }
    if (clipped) c.restore();
  }

  private void path(GuestCanvas c, Node node, AffineTransform view, AffineTransform m, double unit, double alpha, Obj tone) {
    if (node.shape == null) return;
    // The stroke keeps one width around the path however its group is stretched.
    double ax = Math.hypot(m.getScaleX(), m.getShearY()), ay = Math.hypot(m.getShearX(), m.getScaleY());
    double most = Math.max(ax, ay), scale = most == 0 ? 0 : Math.abs(m.getDeterminant()) / most;
    if (scale == 0) return;
    AffineTransform all = new AffineTransform(view);
    all.concatenate(m);
    Path2D shape = new Path2D.Double(trimmed(node), all);
    if (node.fill != null) {
      Ink ink = ink(node.fill, node.number("fillAlpha") * alpha, all, tone);
      if (ink != null) c.draw(shape, ink);
    }
    double width = node.number("strokeWidth") * unit * scale;
    if (node.stroke != null && width > 0) {
      Ink ink = ink(node.stroke, node.number("strokeAlpha") * alpha, all, tone);
      if (ink == null) return;
      ink.style = 1;
      ink.width = (float) width;
      ink.cap = (int) node.number("strokeLineCap");
      ink.join = (int) node.number("strokeLineJoin");
      ink.miter = node.number("strokeMiterLimit");
      c.draw(shape, ink);
    }
  }

  private Ink ink(Object color, double alpha, AffineTransform place, Obj tone) {
    int argb = color instanceof Obj list ? Colors.at(list, states) : 0xff000000;
    argb = (int) Math.round((argb >>> 24) * Math.max(0, Math.min(1, alpha))) << 24 | argb & 0xffffff;
    if (argb >>> 24 == 0) return null;
    Ink ink = new Ink(argb);
    ink.colorFilter = tone;
    if (color instanceof Fill fill) {
      Shading shading = fill.make();
      shading.local(new Mat(place));
      ink.shader = new Obj("Landroid/graphics/Shader;");
      ink.shader.data = shading;
    }
    return ink;
  }

  private static Path2D trimmed(Node node) {
    float from = node.number("trimPathStart"), to = node.number("trimPathEnd"), offset = node.number("trimPathOffset");
    if (from == 0 && to == 1) return node.shape;
    double start = (from + offset) % 1, end = (to + offset) % 1;
    Path2D out = new Path2D.Double(node.shape.getWindingRule());
    for (Paths.Contour contour : Paths.Contour.of(node.shape, false)) {
      double a = start * contour.length, b = end * contour.length;
      if (a > b) {
        contour.segment(a, contour.length, out, true);
        contour.segment(0, b, out, true);
      } else contour.segment(a, b, out, true);
      break; // like Android, trimming measures the first contour only
    }
    return out;
  }

  // ---- XML ----

  @Override void inflate(DrawableXml xml) {
    w = xml.number("width", 0);
    h = xml.number("height", 0);
    viewWidth = xml.number("viewportWidth", 0);
    viewHeight = xml.number("viewportHeight", 0);
    if (!(viewWidth > 0 && viewHeight > 0)) throw broken("<vector> tag requires viewportWidth and viewportHeight > 0");
    if (!(w > 0 && h > 0)) throw broken("<vector> tag requires width and height > 0");
    root = new Node("group");
    root.name = xml.text("name");
    if (xml.has("tint")) setTint(xml.colors("tint"));
    if (xml.has("tintMode")) setTintMode(Blend.attribute(xml.whole("tintMode", 5)));
    whole = xml.number("alpha", 1);
    mirror = xml.flag("autoMirrored", false);
    children(root, xml);
    if (root.paths() == 0) throw broken("no path defined");
  }

  private static Vm.Thrown broken(String message) { return new Vm.Thrown(new RuntimeException(message)); }

  private static final Set<String> NUMBERS = Set.of("rotation", "pivotX", "pivotY", "scaleX", "scaleY", "translateX", "translateY",
      "fillAlpha", "strokeAlpha", "strokeWidth", "strokeLineCap", "strokeLineJoin", "strokeMiterLimit", "trimPathStart", "trimPathEnd", "trimPathOffset");

  private static void children(Node parent, DrawableXml xml) {
    for (DrawableXml child : xml.children()) {
      String kind = child.name();
      if (!kind.equals("group") && !kind.equals("path") && !kind.equals("clip-path")) throw new UnsupportedOperationException("<vector> with <" + kind + ">");
      Node node = new Node(kind);
      node.name = child.text("name");
      for (Layouts.Attr attr : child.tag.attrs().items)
        if (NUMBERS.contains(attr.name()) && child.has(attr.name())) node.numbers.put(attr.name(), child.number(attr.name(), 0));
      node.evenOdd = child.whole("fillType", 0) == 1;
      String data = child.text("pathData");
      if (data != null) node.path(VectorPath.nodes(data));
      node.fill = paint(child, "fillColor");
      node.stroke = paint(child, "strokeColor");
      parent.children.add(node);
      children(node, child);
    }
  }

  private static Object paint(DrawableXml xml, String key) {
    if (!xml.has(key)) return null;
    int id = xml.id(key);
    Resources.Value v = id == 0 ? null : xml.vm.resources.resolve(id, 0);
    if (v == null || v.type() != 3) return xml.colors(key);
    Layouts.Tag tag = xml.open(id);
    if (!tag.name().equals("gradient")) return xml.colors(key);
    DrawableXml g = xml.child(tag);
    List<Integer> colors = new ArrayList<>();
    List<Float> stops = new ArrayList<>();
    for (DrawableXml item : g.children()) {
      colors.add(item.color("color", 0));
      stops.add(item.number("offset", 0));
    }
    if (colors.isEmpty()) {
      colors.add(g.color("startColor", 0));
      if (g.has("centerColor")) colors.add(g.color("centerColor", 0));
      colors.add(g.color("endColor", 0));
      for (int i = 0; i < colors.size(); i++) stops.add(i / (colors.size() - 1f));
    } else if (colors.size() == 1) {
      colors.add(colors.get(0));
      stops.add(1f);
    }
    int[] all = colors.stream().mapToInt(Integer::intValue).toArray();
    float[] at = new float[all.length];
    for (int i = 0; i < at.length; i++) at[i] = stops.get(i);
    String mode = new String[]{"CLAMP", "REPEAT", "MIRROR"}[Math.max(0, g.whole("tileMode", 0))];
    double cx = g.number("centerX", 0), cy = g.number("centerY", 0);
    switch (g.whole("type", 0)) {
      case 1 -> {
        double r = g.number("gradientRadius", 0);
        if (!(r > 0)) throw broken("<gradient> tag requires 'gradientRadius' attribute with radial type");
        return (Fill) () -> Shading.radial(cx, cy, r, all, at, mode);
      }
      case 2 -> { return (Fill) () -> Shading.sweep(cx, cy, all, at); }
      default -> {
        double x0 = g.number("startX", 0), y0 = g.number("startY", 0), x1 = g.number("endX", 0), y1 = g.number("endY", 0);
        return (Fill) () -> Shading.linear(x0, y0, x1, y1, all, at, mode);
      }
    }
  }

  @Override Object call(String name, String method, Object[] a) {
    switch (name) {
      case "setAutoMirrored" -> {
        if (mirror == ((int) a[0] != 0)) return null;
        mirror = !mirror;
        invalidate();
        return null;
      }
      default -> { return Platform.MISSING; }
    }
  }

  // ---- AnimatedVectorDrawable ----

  /** A property of one element over time. */
  private static final class Track {
    final Node node; // null for the vector itself
    final String property;
    final long start, duration;
    final int repeat;
    final boolean reverse;
    final Easing easing;
    final double[] times;
    final Object[] values; // Float, Integer colors, or path nodes; the first is null to begin at the current value
    final Easing[] steps;
    Object from;

    Track(Node node, String property, long start, long duration, int repeat, boolean reverse, Easing easing,
          double[] times, Object[] values, Easing[] steps) {
      this.node = node;
      this.property = property;
      this.start = start;
      this.duration = duration;
      this.repeat = repeat;
      this.reverse = reverse;
      this.easing = easing;
      this.times = times;
      this.values = values;
      this.steps = steps;
    }

    long end() { return repeat < 0 ? Long.MAX_VALUE : start + duration * (repeat + 1L); }

    Object at(long now) {
      long passed = now - start, turn = duration == 0 ? repeat : passed / duration;
      double t = duration == 0 ? 1 : passed % duration / (double) duration;
      if (repeat >= 0 && turn > repeat) { turn = repeat; t = 1; }
      if (duration == 0 && repeat < 0) turn = 0;
      if (reverse && (turn & 1) == 1) t = 1 - t;
      t = easing.at(t);
      int i = 1;
      while (i < times.length - 1 && t >= times[i]) i++;
      double span = times[i] - times[i - 1], u = span == 0 ? 1 : (t - times[i - 1]) / span;
      if (steps[i] != null) u = steps[i].at(u);
      Object a = values[i - 1] == null ? from : values[i - 1], b = values[i];
      if (a instanceof Float x) return (float) (x + ((Float) b - x) * u);
      if (a instanceof Integer x) return mix(x, (Integer) b, u);
      @SuppressWarnings("unchecked") var p = (List<VectorPath.Node>) a;
      @SuppressWarnings("unchecked") var q = (List<VectorPath.Node>) b;
      return VectorPath.between(p, q, u);
    }
  }

  /** ArgbEvaluator: colors mix in linear light. */
  static int mix(int a, int b, double t) {
    int out = 0;
    for (int shift = 24; shift >= 0; shift -= 8) {
      double x = (a >>> shift & 255) / 255., y = (b >>> shift & 255) / 255., v;
      if (shift == 24) v = x + (y - x) * t;
      else {
        x = Math.pow(x, 2.2);
        y = Math.pow(y, 2.2);
        v = Math.pow(Math.max(0, x + (y - x) * t), 1 / 2.2);
      }
      out |= (int) Math.round(Math.max(0, Math.min(1, v)) * 255) << shift;
    }
    return out;
  }

  private Object get(Node node, String property) {
    if (node == null) return whole;
    switch (property) {
      case "pathData" -> { return node.path; }
      case "fillColor", "strokeColor" -> {
        Object now = property.equals("fillColor") ? node.fill : node.stroke;
        return now instanceof Obj list ? Colors.at(list, states) : 0;
      }
      default -> { return node.number(property); }
    }
  }

  @SuppressWarnings("unchecked")
  private void set(Node node, String property, Object value) {
    if (node == null) whole = (Float) value;
    else switch (property) {
      case "pathData" -> node.path((List<VectorPath.Node>) value);
      case "fillColor" -> node.fill = Colors.single((Integer) value);
      case "strokeColor" -> node.stroke = Colors.single((Integer) value);
      default -> node.numbers.put(property, (Float) value);
    }
  }

  static final class Animated extends Drawables {
    private record Target(String name, Layouts.Tag animation) {}
    private VectorDrawables shown;
    private Obj inner, theme;
    private final List<Target> targets = new ArrayList<>();
    private List<Track> tracks = List.of();
    private final ImageDrawables.Listeners listeners = new ImageDrawables.Listeners();
    private Node resting;
    private float restingAlpha;
    private long started = -1, length;
    private boolean backwards;
    private int turn;

    @Override int width() { return shown == null ? -1 : shown.width(); }
    @Override int height() { return shown == null ? -1 : shown.height(); }
    @Override boolean stateful() { return shown != null && shown.stateful(); }
    @Override boolean mirrored() { return shown != null && shown.mirrored(); }
    @Override void onBounds() { if (inner != null) bounds(vm, inner, left, top, right, bottom); }
    @Override boolean onState(int[] now) { return inner != null && state(vm, inner, now); }
    @Override boolean onLevel(int now) { return inner != null && level(vm, inner, now); }
    @Override boolean onDirection(int now) { return inner != null && (int) vm.call(inner, "setLayoutDirection", "(I)Z", now) != 0; }
    @Override void setAlpha(int a) { super.setAlpha(a); if (shown != null) shown.setAlpha(a); }
    @Override void setFilter(Obj f) { super.setFilter(f); if (shown != null) shown.setFilter(f); }
    @Override void setTint(Obj list) { super.setTint(list); if (shown != null) shown.setTint(list); }
    @Override void setTintMode(Blend mode) { super.setTintMode(mode); if (shown != null) shown.setTintMode(mode); }
    @Override void outline(Obj out) { if (shown != null) shown.outline(out); }

    private void hold(Obj vector) {
      if (!(vector.data instanceof VectorDrawables v)) throw broken("<animated-vector> tag requires a vector drawable");
      inner = vector;
      shown = v;
      vm.call(inner, "setCallback", "(" + CALLBACK + ")V", peer);
      resting = new Node(v.root);
      restingAlpha = v.whole;
    }

    @Override void draw(GuestCanvas c) {
      if (shown == null) return;
      advance();
      shown.draw(c);
    }

    private boolean running() { return started >= 0; }
    @Override void nextFrame() { if (running()) animate(); }

    /** Bring the vector to the present moment, and ask for the next frame while it moves. */
    private void advance() {
      if (!running()) return;
      long passed = vm.framework.now() - started;
      boolean over = length != Long.MAX_VALUE && passed >= length;
      apply(over ? length : passed);
      if (!over) animate();
    }
    private void apply(long passed) {
      long now = backwards ? length - passed : passed;
      if (backwards) for (int i = tracks.size() - 1; i >= 0; i--) {
        Track t = tracks.get(i);
        if (now <= t.end()) shown.set(t.node, t.property, t.at(Math.max(t.start, now)));
      } else for (Track t : tracks) if (now >= t.start) shown.set(t.node, t.property, t.at(now));
    }

    /** Begin, and answer how long it will take: Long.MAX_VALUE for ever. */
    long play(boolean back) {
      turn++;
      tracks = new ArrayList<>();
      length = 0;
      for (Target t : targets) {
        Node node = t.name.equals(shown.root.name) ? null : shown.root.find(t.name);
        if (node == null && !t.name.equals(shown.root.name)) throw broken("target " + t.name + " is not in the vector");
        length = Math.max(length, tracks(node, new DrawableXml(vm, theme, t.animation, 0, 0), 0));
      }
      if (back && length == Long.MAX_VALUE) back = false; // an endless animation cannot be reversed
      for (Track t : tracks) t.from = shown.get(t.node, t.property);
      backwards = back;
      started = vm.framework.now();
      int mine = turn;
      if (length != Long.MAX_VALUE) vm.framework.graphics.later(length, () -> { if (mine == turn) finish(); });
      listeners.tell(vm, "onAnimationStart", peer);
      invalidate();
      return length;
    }

    private void finish() {
      if (!running()) return;
      apply(length == Long.MAX_VALUE ? Math.max(0, vm.framework.now() - started) : length);
      started = -1;
      turn++;
      listeners.tell(vm, "onAnimationEnd", peer);
      invalidate();
    }

    @Override void jump() { finish(); }

    // ---- animator XML ----

    private long tracks(Node node, DrawableXml xml, long start) {
      if (xml.name().equals("set")) {
        boolean sequential = xml.whole("ordering", 0) == 1;
        long end = start, at = start + xml.whole("startOffset", 0);
        for (DrawableXml child : xml.children()) {
          long done = tracks(node, child, sequential ? at : start);
          end = Math.max(end, done);
          if (!sequential) continue;
          if (done == Long.MAX_VALUE) break;
          at = done;
        }
        return end;
      }
      if (!xml.name().equals("objectAnimator")) throw new UnsupportedOperationException("vector animation <" + xml.name() + ">");
      long from = start + xml.whole("startOffset", 0), duration = Math.max(0, xml.whole("duration", 300));
      int repeat = xml.whole("repeatCount", 0);
      boolean reverse = xml.whole("repeatMode", 1) == 2;
      Easing easing = easing(xml, Easing.SMOOTH);
      long end = from;
      if (xml.has("propertyName")) end = add(node, xml, from, duration, repeat, reverse, easing);
      for (DrawableXml holder : xml.children()) {
        if (!holder.name().equals("propertyValuesHolder")) throw new UnsupportedOperationException("<objectAnimator> with <" + holder.name() + ">");
        end = Math.max(end, add(node, holder, from, duration, repeat, reverse, easing));
      }
      return end;
    }

    private Easing easing(DrawableXml xml, Easing missing) {
      int id = xml.id("interpolator");
      if (id == 0) id = xml.tag.attrs().ref("interpolator", 0); // the platform's own are not in the app's table
      return id == 0 ? missing : Easing.load(vm, id, theme);
    }

    private long add(Node node, DrawableXml xml, long start, long duration, int repeat, boolean reverse, Easing easing) {
      String property = xml.text("propertyName");
      if (node == null ? !property.equals("alpha") : !NUMBERS.contains(property) && !property.equals("pathData")
          && !property.equals("fillColor") && !property.equals("strokeColor"))
        throw broken("Property: " + property + " is not supported for an element of a vector");
      double[] times = {0, 1};
      Object[] values;
      Easing[] steps = new Easing[2];
      List<DrawableXml> frames = xml.children().stream().filter(k -> k.name().equals("keyframe")).toList();
      if (frames.isEmpty()) {
        values = new Object[]{value(xml, property, "valueFrom"), value(xml, property, "valueTo")};
        if (values[1] == null) { values[1] = values[0]; values[0] = null; }
        if (values[1] == null) throw broken("no values for " + property);
      } else {
        int n = frames.size();
        List<Object[]> all = new ArrayList<>(); // {time, value, easing}
        for (int i = 0; i < n; i++) {
          DrawableXml k = frames.get(i);
          all.add(new Object[]{(double) k.number("fraction", n == 1 ? 1 : i / (n - 1f)), value(k, property, "value"), easing(k, null)});
        }
        if ((double) all.get(0)[0] > 0) all.add(0, new Object[]{0., null, null});
        if ((double) all.get(all.size() - 1)[0] < 1) all.add(new Object[]{1., all.get(all.size() - 1)[1], null});
        n = all.size();
        times = new double[n];
        values = new Object[n];
        steps = new Easing[n];
        for (int i = 0; i < n; i++) {
          times[i] = (double) all.get(i)[0];
          values[i] = all.get(i)[1];
          steps[i] = (Easing) all.get(i)[2];
        }
      }
      if (property.equals("pathData")) for (int i = 1; i < values.length; i++) {
        @SuppressWarnings("unchecked") var a = (List<VectorPath.Node>) (values[i - 1] == null ? node.path : values[i - 1]);
        @SuppressWarnings("unchecked") var b = (List<VectorPath.Node>) values[i];
        if (!VectorPath.alike(a, b)) throw new Vm.Thrown(new IllegalArgumentException(" Can't morph between paths of different commands"));
      }
      Track track = new Track(node, property, start, duration, repeat, reverse, easing, times, values, steps);
      tracks.add(track);
      return track.end();
    }

    private static Object value(DrawableXml xml, String property, String key) {
      if (!xml.has(key)) return null;
      return switch (property) {
        case "pathData" -> VectorPath.nodes(xml.text(key));
        case "fillColor", "strokeColor" -> xml.color(key, 0);
        default -> xml.number(key, 0);
      };
    }

    @Override void inflate(DrawableXml xml) {
      theme = xml.theme;
      Obj vector = xml.drawable("drawable");
      for (DrawableXml child : xml.children()) {
        if (child.name().equals("vector")) vector = child.make();
        if (!child.name().equals("target")) continue;
        int id = child.id("animation");
        if (id == 0) throw broken("<target> requires an animation");
        targets.add(new Target(child.text("name"), xml.open(id)));
      }
      if (vector == null) throw broken("<animated-vector> requires a drawable");
      hold(vector);
    }

    @Override Drawables copy() {
      if (inner == null) return new Animated().like(this);
      Animated out = new Animated();
      out.like(this);
      Drawables v = shown.copy();
      ((VectorDrawables) v).root = new Node(resting);
      out.hold(wrap(vm, "VectorDrawable", v));
      out.theme = theme;
      out.targets.addAll(targets);
      return out;
    }

    @Override Object call(String name, String method, Object[] a) {
      switch (name) {
        case "start" -> { if (!running() && shown != null) play(false); }
        case "stop" -> finish();
        case "reset" -> {
          boolean was = running();
          started = -1;
          turn++;
          if (shown != null) {
            shown.root = new Node(resting);
            shown.whole = restingAlpha;
          }
          if (was) listeners.tell(vm, "onAnimationEnd", peer);
          invalidate();
        }
        case "isRunning" -> { return running() ? 1 : 0; }
        case "setAutoMirrored" -> { if (shown != null) shown.call(name, method, a); }
        default -> { return listeners.call(name, a); }
      }
      return null;
    }
  }
}
