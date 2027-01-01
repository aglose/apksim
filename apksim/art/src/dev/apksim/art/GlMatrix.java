package dev.apksim.art;

/** android.opengl.Matrix: 4x4 column-major matrices in float arrays. It is plain arithmetic, and needs no GL. */
final class GlMatrix {
  static final String TYPE = "Landroid/opengl/Matrix;";

  static Object call(String method, Object[] a) {
    int open = method.indexOf('(');
    String name = method.substring(0, open), types = method.substring(open + 1, method.indexOf(')'));
    // Floats arrive as their bits.
    float[] f = new float[a.length];
    for (int i = 0, at = 0; i < a.length; i++, at++) {
      char type = types.charAt(at);
      if (type == '[') at++;
      else if (type == 'F') f[i] = Float.intBitsToFloat(((Number) a[i]).intValue());
    }
    switch (name) {
      case "setIdentityM" -> put(a[0], a[1], identity());
      case "multiplyMM" -> put(a[0], a[1], multiply(get(a[2], a[3]), get(a[4], a[5])));
      case "multiplyMV" -> {
        float[] m = get(a[2], a[3]), v = (float[]) a[4], out = (float[]) a[0];
        int from = (int) a[5], to = (int) a[1];
        float x = v[from], y = v[from + 1], z = v[from + 2], w = v[from + 3];
        for (int r = 0; r < 4; r++) out[to + r] = m[r] * x + m[4 + r] * y + m[8 + r] * z + m[12 + r] * w;
      }
      case "transposeM" -> {
        float[] m = get(a[2], a[3]), t = new float[16];
        for (int i = 0; i < 16; i++) t[i] = m[i % 4 * 4 + i / 4];
        put(a[0], a[1], t);
      }
      case "invertM" -> {
        float[] inverse = invert(get(a[2], a[3]));
        if (inverse == null) return 0;
        put(a[0], a[1], inverse);
        return 1;
      }
      case "scaleM" -> {
        if (a.length == 5) put(a[0], a[1], multiply(get(a[0], a[1]), scale(f[2], f[3], f[4])));
        else put(a[0], a[1], multiply(get(a[2], a[3]), scale(f[4], f[5], f[6])));
      }
      case "translateM" -> {
        if (a.length == 5) put(a[0], a[1], multiply(get(a[0], a[1]), translate(f[2], f[3], f[4])));
        else put(a[0], a[1], multiply(get(a[2], a[3]), translate(f[4], f[5], f[6])));
      }
      case "rotateM" -> {
        if (a.length == 6) put(a[0], a[1], multiply(get(a[0], a[1]), rotate(f[2], f[3], f[4], f[5])));
        else put(a[0], a[1], multiply(get(a[2], a[3]), rotate(f[4], f[5], f[6], f[7])));
      }
      case "setRotateM" -> put(a[0], a[1], rotate(f[2], f[3], f[4], f[5]));
      case "orthoM", "frustumM" -> {
        float left = f[2], right = f[3], bottom = f[4], top = f[5], near = f[6], far = f[7];
        if (left == right) throw bad("left == right");
        if (bottom == top) throw bad(name.equals("orthoM") ? "bottom == top" : "top == bottom");
        if (near == far) throw bad("near == far");
        float[] m = new float[16];
        float w = 1 / (right - left), h = 1 / (top - bottom), d = 1 / (far - near);
        if (name.equals("orthoM")) {
          m[0] = 2 * w; m[5] = 2 * h; m[10] = -2 * d; m[15] = 1;
          m[12] = -(right + left) * w; m[13] = -(top + bottom) * h; m[14] = -(far + near) * d;
        } else {
          if (near <= 0) throw bad("near <= 0.0f");
          if (far <= 0) throw bad("far <= 0.0f");
          m[0] = 2 * near * w; m[5] = 2 * near * h; m[10] = -(far + near) * d; m[11] = -1;
          m[8] = (right + left) * w; m[9] = (top + bottom) * h; m[14] = -2 * far * near * d;
        }
        put(a[0], a[1], m);
      }
      case "perspectiveM" -> {
        float scale = 1 / (float) Math.tan(f[2] * Math.PI / 360), range = 1 / (f[4] - f[5]);
        float[] m = new float[16];
        m[0] = scale / f[3]; m[5] = scale; m[10] = (f[5] + f[4]) * range; m[11] = -1; m[14] = 2 * f[5] * f[4] * range;
        put(a[0], a[1], m);
      }
      case "setLookAtM" -> {
        float[] forward = unit(f[5] - f[2], f[6] - f[3], f[7] - f[4]);
        float[] side = unit(forward[1] * f[10] - forward[2] * f[9], forward[2] * f[8] - forward[0] * f[10], forward[0] * f[9] - forward[1] * f[8]);
        float ux = side[1] * forward[2] - side[2] * forward[1], uy = side[2] * forward[0] - side[0] * forward[2], uz = side[0] * forward[1] - side[1] * forward[0];
        float[] view = {side[0], ux, -forward[0], 0, side[1], uy, -forward[1], 0, side[2], uz, -forward[2], 0, 0, 0, 0, 1};
        put(a[0], a[1], multiply(view, translate(-f[2], -f[3], -f[4])));
      }
      case "length" -> { return Float.floatToIntBits((float) Math.sqrt(f[0] * f[0] + f[1] * f[1] + f[2] * f[2])); }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static Vm.Thrown bad(String message) { return new Vm.Thrown(new IllegalArgumentException(message)); }
  private static float[] identity() { return scale(1, 1, 1); }
  private static float[] scale(float x, float y, float z) { return new float[]{x, 0, 0, 0, 0, y, 0, 0, 0, 0, z, 0, 0, 0, 0, 1}; }
  private static float[] translate(float x, float y, float z) { return new float[]{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y, z, 1}; }

  private static float[] unit(float x, float y, float z) {
    float k = 1 / (float) Math.sqrt(x * x + y * y + z * z);
    return new float[]{x * k, y * k, z * k};
  }

  private static float[] rotate(float degrees, float x, float y, float z) {
    float[] axis = unit(x, y, z);
    x = axis[0]; y = axis[1]; z = axis[2];
    float s = (float) Math.sin(degrees * Math.PI / 180), c = (float) Math.cos(degrees * Math.PI / 180), n = 1 - c;
    return new float[]{x * x * n + c, x * y * n + z * s, z * x * n - y * s, 0, x * y * n - z * s, y * y * n + c, y * z * n + x * s, 0,
        z * x * n + y * s, y * z * n - x * s, z * z * n + c, 0, 0, 0, 0, 1};
  }

  private static float[] get(Object array, Object offset) {
    if (array == null) throw bad("matrix == null");
    int at = (int) offset;
    if (at < 0 || at + 16 > ((float[]) array).length) throw bad("matrix.length - offset < 16");
    return java.util.Arrays.copyOfRange((float[]) array, at, at + 16);
  }

  private static void put(Object array, Object offset, float[] m) {
    if (array == null) throw bad("matrix == null");
    int at = (int) offset;
    if (at < 0 || at + 16 > ((float[]) array).length) throw bad("matrix.length - offset < 16");
    System.arraycopy(m, 0, (float[]) array, at, 16);
  }

  private static float[] multiply(float[] l, float[] r) {
    float[] out = new float[16];
    for (int c = 0; c < 4; c++) for (int row = 0; row < 4; row++) {
      float sum = 0;
      for (int k = 0; k < 4; k++) sum += l[4 * k + row] * r[4 * c + k];
      out[4 * c + row] = sum;
    }
    return out;
  }

  /** Gauss-Jordan elimination with the largest pivot. Null when the matrix has no inverse. */
  private static float[] invert(float[] m) {
    double[][] rows = new double[4][8];
    for (int r = 0; r < 4; r++) {
      for (int c = 0; c < 4; c++) rows[r][c] = m[4 * c + r];
      rows[r][4 + r] = 1;
    }
    for (int c = 0; c < 4; c++) {
      int best = c;
      for (int r = c + 1; r < 4; r++) if (Math.abs(rows[r][c]) > Math.abs(rows[best][c])) best = r;
      if (rows[best][c] == 0) return null;
      double[] pivot = rows[best];
      rows[best] = rows[c];
      rows[c] = pivot;
      double k = pivot[c];
      for (int i = 0; i < 8; i++) pivot[i] /= k;
      for (int r = 0; r < 4; r++) {
        if (r == c) continue;
        double times = rows[r][c];
        for (int i = 0; i < 8; i++) rows[r][i] -= times * pivot[i];
      }
    }
    float[] out = new float[16];
    for (int r = 0; r < 4; r++) for (int c = 0; c < 4; c++) out[4 * c + r] = (float) rows[r][4 + c];
    return out;
  }
}
