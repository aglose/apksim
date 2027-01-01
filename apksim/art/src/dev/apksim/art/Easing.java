package dev.apksim.art;

import java.awt.geom.Path2D;
import java.awt.geom.PathIterator;

/** The curves of animation interpolators, from interpolator XML or the platform's public IDs. */
interface Easing {
  double at(double t);

  Easing LINEAR = t -> t;
  Easing SMOOTH = t -> .5 - .5 * Math.cos(t * Math.PI);

  static Easing accelerate(double factor) { return t -> Math.pow(t, 2 * factor); }
  static Easing decelerate(double factor) { return t -> 1 - Math.pow(1 - t, 2 * factor); }
  private static double pull(double t, double s) { return t * t * ((s + 1) * t - s); }
  private static double push(double t, double s) { return t * t * ((s + 1) * t + s); }
  static Easing anticipate(double tension) { return t -> pull(t, tension); }
  static Easing overshoot(double tension) { return t -> push(t - 1, tension) + 1; }
  static Easing both(double tension) { return t -> t < .5 ? .5 * pull(t * 2, tension) : .5 * (push(t * 2 - 2, tension) + 2); }
  static Easing cycle(double cycles) { return t -> Math.sin(2 * cycles * Math.PI * t); }
  Easing BOUNCE = x -> {
    double t = x * 1.1226;
    return t < .3535 ? 8 * t * t : t < .7408 ? 8 * (t - .54719) * (t - .54719) + .7
        : t < .9644 ? 8 * (t - .8526) * (t - .8526) + .9 : 8 * (t - 1.0435) * (t - 1.0435) + .95;
  };

  static Easing cubic(double x1, double y1, double x2, double y2) {
    return t -> {
      if (t <= 0 || t >= 1) return t <= 0 ? 0 : 1;
      double lo = 0, hi = 1;
      for (int i = 0; i < 30; i++) {
        double mid = (lo + hi) / 2;
        if (curve(mid, x1, x2) < t) lo = mid; else hi = mid;
      }
      return curve((lo + hi) / 2, y1, y2);
    };
  }
  private static double curve(double t, double a, double b) {
    double u = 1 - t;
    return 3 * u * t * (u * a + t * b) + t * t * t;
  }

  static Easing path(Path2D path) {
    java.util.List<double[]> points = new java.util.ArrayList<>();
    double[] p = new double[6];
    for (PathIterator it = path.getPathIterator(null, .0005); !it.isDone(); it.next()) {
      it.currentSegment(p);
      points.add(new double[]{p[0], p[1]});
    }
    if (points.size() < 2 || Math.abs(points.get(points.size() - 1)[0] - 1) > 1e-3)
      throw new Vm.Thrown(new IllegalArgumentException("The Path must start at (0,0) and end at (1,1)"));
    return t -> {
      if (t <= 0 || t >= 1) return t <= 0 ? 0 : 1;
      double[] from = points.get(0);
      for (double[] to : points) {
        if (to[0] >= t) return to[0] == from[0] ? to[1] : from[1] + (to[1] - from[1]) * (t - from[0]) / (to[0] - from[0]);
        from = to;
      }
      return 1;
    };
  }

  /** android.R.interpolator, in ID order from accelerate_quad. */
  static Easing platform(int id) {
    return switch (id - 0x010c0000) {
      case 0 -> accelerate(1);
      case 1 -> decelerate(1);
      case 2 -> accelerate(1.5);
      case 3 -> decelerate(1.5);
      case 4 -> accelerate(2.5);
      case 5 -> decelerate(2.5);
      case 6 -> SMOOTH;
      case 7 -> anticipate(2);
      case 8 -> overshoot(2);
      case 9 -> both(3);
      case 10 -> BOUNCE;
      case 11 -> LINEAR;
      case 12 -> cycle(1);
      case 13 -> cubic(.4, 0, .2, 1);
      case 14 -> cubic(0, 0, .2, 1);
      case 15 -> cubic(.4, 0, 1, 1);
      case 16 -> path(VectorPath.parse("M 0,0 C 0.05, 0, 0.133333, 0.06, 0.166666, 0.4 C 0.208333, 0.82, 0.25, 1, 1, 1"));
      default -> null;
    };
  }

  static Easing load(Vm vm, int id, Vm.Obj theme) {
    Easing known = platform(id);
    if (known != null) return known;
    return load(new DrawableXml(vm, theme, Layouts.read(vm, id), id, 0));
  }

  /** Inline as aapt:attr, or the root of an interpolator file. */
  static Easing load(DrawableXml xml) {
    return switch (xml.name()) {
      case "linearInterpolator" -> LINEAR;
      case "accelerateDecelerateInterpolator" -> SMOOTH;
      case "accelerateInterpolator" -> accelerate(xml.number("factor", 1));
      case "decelerateInterpolator" -> decelerate(xml.number("factor", 1));
      case "anticipateInterpolator" -> anticipate(xml.number("tension", 2));
      case "overshootInterpolator" -> overshoot(xml.number("tension", 2));
      case "anticipateOvershootInterpolator" -> both(xml.number("tension", 2) * xml.number("extraTension", 1.5f));
      case "bounceInterpolator" -> BOUNCE;
      case "cycleInterpolator" -> cycle(xml.number("cycles", 1));
      case "pathInterpolator" -> {
        String data = xml.text("pathData");
        if (data != null) yield path(VectorPath.parse(data));
        double x = xml.number("controlX1", 0), y = xml.number("controlY1", 0);
        yield xml.has("controlX2") ? cubic(x, y, xml.number("controlX2", 1), xml.number("controlY2", 1))
            : cubic(x * 2 / 3, y * 2 / 3, x * 2 / 3 + 1 / 3., y * 2 / 3 + 1 / 3.); // one point is a quadratic curve
      }
      default -> throw new UnsupportedOperationException("interpolator " + xml.name());
    };
  }
}
