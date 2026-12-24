package dev.apksim.xr;

/** Vectors (x, y, z), rotations (x, y, z, w) and column-major 4x4 transforms, in metres with y up and -z ahead. */
final class XrMath {
  private XrMath() {}

  static float[] compose(float[] p, float[] q, float[] s) {
    float x = q[0], y = q[1], z = q[2], w = q[3];
    return new float[] {
      s[0] * (1 - 2 * (y * y + z * z)), s[0] * 2 * (x * y + z * w), s[0] * 2 * (x * z - y * w), 0,
      s[1] * 2 * (x * y - z * w), s[1] * (1 - 2 * (x * x + z * z)), s[1] * 2 * (y * z + x * w), 0,
      s[2] * 2 * (x * z + y * w), s[2] * 2 * (y * z - x * w), s[2] * (1 - 2 * (x * x + y * y)), 0,
      p[0], p[1], p[2], 1};
  }

  static float[] multiply(float[] a, float[] b) {
    float[] m = new float[16];
    for (int c = 0; c < 4; c++) {
      for (int r = 0; r < 4; r++) {
        for (int i = 0; i < 4; i++) m[c * 4 + r] += a[i * 4 + r] * b[c * 4 + i];
      }
    }
    return m;
  }

  static float[] point(float[] m, float x, float y, float z) {
    return new float[] {m[0] * x + m[4] * y + m[8] * z + m[12], m[1] * x + m[5] * y + m[9] * z + m[13],
      m[2] * x + m[6] * y + m[10] * z + m[14]};
  }

  static float[] origin(float[] m) {
    return new float[] {m[12], m[13], m[14]};
  }

  static float[] column(float[] m, int c) {
    return new float[] {m[c * 4], m[c * 4 + 1], m[c * 4 + 2]};
  }

  static float dot(float[] a, float[] b) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  }

  static float[] cross(float[] a, float[] b) {
    return new float[] {a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]};
  }

  static float[] minus(float[] a, float[] b) {
    return new float[] {a[0] - b[0], a[1] - b[1], a[2] - b[2]};
  }

  /** a + b * t */
  static float[] along(float[] a, float[] b, float t) {
    return new float[] {a[0] + b[0] * t, a[1] + b[1] * t, a[2] + b[2] * t};
  }

  static float length(float[] a) {
    return (float) Math.sqrt(dot(a, a));
  }

  static float[] unit(float[] a) {
    float l = length(a);
    return l < 1e-9f ? new float[] {0, 0, -1} : new float[] {a[0] / l, a[1] / l, a[2] / l};
  }

  /** Turned left by yaw, then up by pitch (degrees). */
  static float[] rotation(float yaw, float pitch) {
    double y = Math.toRadians(yaw) / 2, p = Math.toRadians(pitch) / 2;
    return new float[] {(float) (Math.cos(y) * Math.sin(p)), (float) (Math.sin(y) * Math.cos(p)),
      (float) (-Math.sin(y) * Math.sin(p)), (float) (Math.cos(y) * Math.cos(p))};
  }

  /** The rotation of a transform, whatever its scale. */
  static float[] rotationOf(float[] m) {
    float[] x = unit(column(m, 0)), y = unit(column(m, 1)), z = unit(column(m, 2));
    float trace = x[0] + y[1] + z[2];
    float[] q;
    if (trace > 0) {
      float s = (float) Math.sqrt(trace + 1) * 2;
      q = new float[] {(y[2] - z[1]) / s, (z[0] - x[2]) / s, (x[1] - y[0]) / s, s / 4};
    } else if (x[0] > y[1] && x[0] > z[2]) {
      float s = (float) Math.sqrt(1 + x[0] - y[1] - z[2]) * 2;
      q = new float[] {s / 4, (y[0] + x[1]) / s, (z[0] + x[2]) / s, (y[2] - z[1]) / s};
    } else if (y[1] > z[2]) {
      float s = (float) Math.sqrt(1 + y[1] - x[0] - z[2]) * 2;
      q = new float[] {(y[0] + x[1]) / s, s / 4, (z[1] + y[2]) / s, (z[0] - x[2]) / s};
    } else {
      float s = (float) Math.sqrt(1 + z[2] - x[0] - y[1]) * 2;
      q = new float[] {(z[0] + x[2]) / s, (z[1] + y[2]) / s, s / 4, (x[1] - y[0]) / s};
    }
    return q;
  }

  /**
   * How far along the ray the plane through [m]'s origin is met, {@code normal} being the axis
   * across it; NaN when the ray runs beside it or away from it.
   */
  static float meets(float[] origin, float[] direction, float[] m, int normal) {
    float[] plane = cross(column(m, (normal + 1) % 3), column(m, (normal + 2) % 3));
    if (length(plane) < 1e-9f) return Float.NaN;  // no width or no height
    float[] n = unit(plane);
    float across = dot(direction, n);
    if (Math.abs(across) < 1e-6f) return Float.NaN;
    float t = dot(minus(origin(m), origin), n) / across;
    return t > 0 ? t : Float.NaN;
  }

  /**
   * The inverse of an affine transform. Its columns need not be at right angles: a panel turned
   * under a parent of uneven scale is a sheared one. One without depth, which a panel does not
   * need, counts as a metre deep across its plane.
   */
  static float[] inverse(float[] m) {
    float[] x = column(m, 0), y = column(m, 1), z = column(m, 2);
    if (dot(z, z) < 1e-12f) z = unit(cross(x, y));
    float[][] rows = {cross(y, z), cross(z, x), cross(x, y)};
    float size = dot(x, rows[0]);
    float by = Math.abs(size) < 1e-18f ? 0 : 1 / size;
    float[] out = new float[16];
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 3; c++) out[c * 4 + r] = rows[r][c] * by;
      out[12 + r] = -dot(rows[r], origin(m)) * by;
    }
    out[15] = 1;
    return out;
  }

  /** A world point in [m]'s own coordinates. */
  static float[] inside(float[] m, float[] world) {
    return point(inverse(m), world[0], world[1], world[2]);
  }
}
