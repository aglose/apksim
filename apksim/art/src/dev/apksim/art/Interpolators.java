package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.geom.Path2D;

/** The android.view.animation interpolators. */
final class Interpolators implements Hosts.Attached {
  private static final String PKG = "Landroid/view/animation/";
  private final Vm vm;
  private final Obj peer;
  private float[] p = {};
  private float[] xs, ys; // a path interpolator's flattened curve
  Interpolators(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  static void hosts() {
    for (String kind : new String[]{"Base", "Linear", "Accelerate", "Decelerate", "AccelerateDecelerate", "Path", "Overshoot", "Anticipate",
        "AnticipateOvershoot", "Bounce", "Cycle"}) Hosts.host(PKG + kind + "Interpolator;", Interpolators.class);
  }

  private String kind() {
    String type = peer.type;
    while (!type.startsWith(PKG)) type = vm.superType(type);
    return type.substring(PKG.length(), type.length() - "Interpolator;".length());
  }

  void init() {}
  void init(float a) { p = new float[]{a}; }
  void init(float a, float b) {
    if (kind().equals("Path")) { Path2D.Float path = new Path2D.Float(); path.moveTo(0, 0); path.quadTo(a, b, 1, 1); curve(path); }
    else p = new float[]{a, b};
  }
  void init(float a, float b, float c, float d) {
    Path2D.Float path = new Path2D.Float();
    path.moveTo(0, 0);
    path.curveTo(a, b, c, d, 1, 1);
    curve(path);
  }
  @Hosts.Sig("(Landroid/graphics/Path;)") void init(Obj path) { curve((Path2D) path.data); }
  @Hosts.Sig("(Landroid/content/Context;") void init(Obj context, Obj set) { read(new Attrs(vm, context, set, 0, 0)); }

  private void read(Attrs a) {
    switch (kind()) {
      case "Accelerate", "Decelerate" -> p = new float[]{a.f(A.factor, 1)};
      case "Overshoot", "Anticipate" -> p = new float[]{a.f(A.tension, 2)};
      case "AnticipateOvershoot" -> p = new float[]{a.f(A.tension, 2), a.f(A.extraTension, 1.5f)};
      case "Cycle" -> p = new float[]{a.f(A.cycles, 1)};
      case "Path" -> {
        String data = a.string(A.pathData);
        if (data != null) curve(VectorPath.parse(data));
        else if (a.has(A.controlX2)) init(a.f(A.controlX1, 0), a.f(A.controlY1, 0), a.f(A.controlX2, 1), a.f(A.controlY2, 1));
        else init(a.f(A.controlX1, 0), a.f(A.controlY1, 0));
      }
      default -> {}
    }
  }

  private void curve(Path2D path) {
    java.util.List<float[]> points = new java.util.ArrayList<>();
    float[] c = new float[6];
    for (var it = new java.awt.geom.FlatteningPathIterator(path.getPathIterator(null), .0005, 12); !it.isDone(); it.next()) {
      it.currentSegment(c);
      points.add(new float[]{c[0], c[1]});
    }
    int n = points.size();
    if (n < 2 || Math.abs(points.get(0)[0]) > .001f || Math.abs(points.get(0)[1]) > .001f
        || Math.abs(points.get(n - 1)[0] - 1) > .001f || Math.abs(points.get(n - 1)[1] - 1) > .001f)
      throw new Vm.Thrown(new IllegalArgumentException("The Path must start at (0,0) and end at (1,1)"));
    xs = new float[n];
    ys = new float[n];
    for (int i = 0; i < n; i++) {
      xs[i] = points.get(i)[0];
      ys[i] = points.get(i)[1];
      if (i > 0 && xs[i] < xs[i - 1]) throw new Vm.Thrown(new IllegalArgumentException("The Path cannot loop back on itself."));
    }
  }

  float getInterpolation(float t) {
    float a = p.length > 0 ? p[0] : 0;
    return switch (kind()) {
      case "Linear" -> t;
      case "Accelerate" -> p.length == 0 || a == 1 ? t * t : (float) Math.pow(t, 2 * a);
      case "Decelerate" -> p.length == 0 || a == 1 ? 1 - (1 - t) * (1 - t) : (float) (1 - Math.pow(1 - t, 2 * a));
      case "AccelerateDecelerate" -> (float) (Math.cos((t + 1) * Math.PI) / 2) + .5f;
      case "Overshoot" -> { float s = p.length == 0 ? 2 : a, u = t - 1; yield u * u * ((s + 1) * u + s) + 1; }
      case "Anticipate" -> { float s = p.length == 0 ? 2 : a; yield t * t * ((s + 1) * t - s); }
      case "AnticipateOvershoot" -> {
        float s = (p.length == 0 ? 2 : a) * (p.length > 1 ? p[1] : 1.5f);
        if (t < .5f) { float u = 2 * t; yield .5f * u * u * ((s + 1) * u - s); }
        float u = 2 * t - 2;
        yield .5f * (u * u * ((s + 1) * u + s) + 2);
      }
      case "Bounce" -> {
        float u = t * 1.1226f;
        yield u < .3535f ? 8 * u * u : u < .7408f ? 8 * (u - .54719f) * (u - .54719f) + .7f
            : u < .9644f ? 8 * (u - .8526f) * (u - .8526f) + .9f : 8 * (u - 1.0435f) * (u - 1.0435f) + .95f;
      }
      case "Cycle" -> (float) Math.sin(2 * (p.length == 0 ? 1 : a) * Math.PI * t);
      case "Path" -> {
        if (t <= 0) yield 0f;
        if (t >= 1) yield 1f;
        int lo = 0, hi = xs.length - 1;
        while (hi - lo > 1) { int mid = (lo + hi) >>> 1; if (t < xs[mid]) hi = mid; else lo = mid; }
        yield xs[hi] == xs[lo] ? ys[lo] : ys[lo] + (t - xs[lo]) / (xs[hi] - xs[lo]) * (ys[hi] - ys[lo]);
      }
      default -> throw new UnsupportedOperationException(peer.type + ".getInterpolation(F)F");
    };
  }

  static Obj make(Vm vm, String kind) { return vm.construct(PKG + kind + "Interpolator;"); }

  /** An interpolator resource. */
  static Obj load(Vm vm, Obj context, int id) {
    Layouts.Tag tag = Layouts.read(vm, id);
    String name = tag.name();
    if (!name.endsWith("nterpolator")) throw new Vm.Thrown(new RuntimeException("Unknown interpolator name: " + name));
    Obj peer = vm.allocate(PKG + Character.toUpperCase(name.charAt(0)) + name.substring(1) + ";");
    if (Hosts.of(peer.type) != Interpolators.class) throw new Vm.Thrown(new RuntimeException("Unknown interpolator name: " + name));
    Interpolators out = new Interpolators(vm, peer);
    peer.data = out;
    out.read(Attrs.tag(vm, context, tag));
    return peer;
  }

  /** Bend a fraction. Null is linear. */
  static float at(Vm vm, Obj curve, float t) {
    if (curve == null) return t;
    if (curve.data instanceof Interpolators i && curve.type.startsWith(PKG)) return i.getInterpolation(t);
    return Float.intBitsToFloat((int) vm.call(curve, "getInterpolation", "(F)F", Float.floatToRawIntBits(t)));
  }
}
