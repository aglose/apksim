package dev.apksim.art;

import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;
import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;

/** Colors of android.graphics.Shader subclasses, evaluated per pixel in the shader's own coordinates. */
abstract class Shading {
  Mat local; // setLocalMatrix, a copy
  private Mat inverse;

  /** Premultiplied sRGB at a point of the shader's local space. */
  abstract int at(double x, double y);

  /** Consecutive points along a device row. */
  void span(double x, double y, double dx, double dy, int count, int[] out) {
    for (int i = 0; i < count; i++) out[i] = at(x + i * dx, y + i * dy);
  }

  /** True when a row costs enough to be worth another thread. */
  boolean heavy() { return false; }

  /** A BitmapShader's own pixels for setInputBuffer: no filtering between texels. */
  static Shading raw(Shading s) {
    if (!(s instanceof Image image)) throw new UnsupportedOperationException("setInputBuffer with " + s.getClass().getSimpleName());
    Image out = new Image(image);
    out.local(image.local);
    return out;
  }

  void local(Mat matrix) {
    local = matrix == null || matrix.isIdentity() ? null : new Mat(matrix);
    inverse = local == null ? null : local.inverse();
  }

  /** Sample as a child of another shader, in the parent's coordinates. */
  final int sample(double x, double y) {
    if (local == null) return at(x, y);
    return inverse == null ? 0 : at(inverse.mapX(x, y), inverse.mapY(x, y));
  }

  /** A row of samples as a child of another shader. */
  final void samples(double x, double y, double dx, double dy, int count, int[] out) {
    if (local == null) span(x, y, dx, dy, count, out);
    else if (inverse != null && !inverse.perspective()) span(inverse.mapX(x, y), inverse.mapY(x, y),
        inverse.getScaleX() * dx + inverse.getShearX() * dy, inverse.getShearY() * dx + inverse.getScaleY() * dy, count, out);
    else for (int i = 0; i < count; i++) out[i] = sample(x + i * dx, y + i * dy);
  }

  static Shading linear(double x0, double y0, double x1, double y1, int[] colors, float[] stops, String mode) {
    return new Gradient(0, new double[]{x0, y0, x1, y1}, colors, stops, mode);
  }
  static Shading radial(double x, double y, double radius, int[] colors, float[] stops, String mode) {
    return new Gradient(1, new double[]{x, y, radius}, colors, stops, mode);
  }
  static Shading sweep(double x, double y, int[] colors, float[] stops) {
    return new Gradient(2, new double[]{x, y}, colors, stops, "CLAMP");
  }

  static Shading of(Object shader) {
    if (shader == null) return null;
    if (data(shader) instanceof Shading s) return s;
    // The base class draws nothing by itself, like a null native shader.
    throw new UnsupportedOperationException("paint shader " + ((Obj) shader).type);
  }

  private static double tile(double t, String mode) {
    return switch (mode) {
      case "REPEAT" -> t - Math.floor(t);
      case "MIRROR" -> { double u = t - 2 * Math.floor(t / 2); yield u > 1 ? 2 - u : u; }
      case "DECAL" -> t < 0 || t > 1 ? Double.NaN : t;
      default -> t < 0 ? 0 : Math.min(t, 1);
    };
  }

  static final class Gradient extends Shading {
    final int kind; // 0 linear, 1 radial, 2 sweep, 3 between two circles
    final double[] g;
    final String mode;
    final float[][] colors;
    final float[] stops;

    Gradient(int kind, double[] geometry, int[] argb, float[] positions, String mode) {
      this.kind = kind;
      this.mode = mode;
      g = geometry;
      if (argb.length < 2) throw new Vm.Thrown(new IllegalArgumentException("needs >= 2 number of colors"));
      if (positions != null && positions.length != argb.length)
        throw new Vm.Thrown(new IllegalArgumentException("color and position arrays must be of equal length"));
      colors = new float[argb.length][];
      stops = new float[argb.length];
      for (int i = 0; i < argb.length; i++) {
        float a = argb[i] >>> 24;
        colors[i] = new float[]{(argb[i] >> 16 & 255) * a / 255, (argb[i] >> 8 & 255) * a / 255, (argb[i] & 255) * a / 255, a};
        float p = positions == null ? i / (argb.length - 1f) : positions[i];
        stops[i] = Float.isNaN(p) ? 0 : Math.min(1, Math.max(i == 0 ? 0 : stops[i - 1], p));
      }
      if (kind == 0) {
        double dx = g[2] - g[0], dy = g[3] - g[1], length = dx * dx + dy * dy;
        g[2] = length == 0 ? 0 : dx / length;
        g[3] = length == 0 ? 0 : dy / length;
      }
    }

    private double position(double x, double y) {
      return switch (kind) {
        case 0 -> g[2] == 0 && g[3] == 0 ? 1 : (x - g[0]) * g[2] + (y - g[1]) * g[3];
        case 1 -> Math.hypot(x - g[0], y - g[1]) / g[2];
        case 2 -> {
          double t = Math.atan2(y - g[1], x - g[0]) / (2 * Math.PI);
          yield t < 0 ? t + 1 : t;
        }
        default -> {
          // Largest t with a nonnegative radius whose interpolated circle passes through the point.
          double cx = g[3] - g[0], cy = g[4] - g[1], cr = g[5] - g[2], px = x - g[0], py = y - g[1];
          double a = cx * cx + cy * cy - cr * cr, b = px * cx + py * cy + g[2] * cr, c = px * px + py * py - g[2] * g[2];
          if (Math.abs(a) < 1e-9) yield b == 0 ? Double.NaN : c / (2 * b);
          double root = b * b - a * c;
          if (root < 0) yield Double.NaN;
          root = Math.sqrt(root);
          double t1 = (b + root) / a, t2 = (b - root) / a, hi = Math.max(t1, t2), lo = Math.min(t1, t2);
          yield g[2] + hi * cr >= 0 ? hi : g[2] + lo * cr >= 0 ? lo : Double.NaN;
        }
      };
    }

    @Override int at(double x, double y) {
      double t = tile(position(x, y), mode);
      if (Double.isNaN(t)) return 0;
      int i = 1;
      while (i < stops.length - 1 && t >= stops[i]) i++;
      float from = stops[i - 1], to = stops[i];
      float k = to <= from ? (t < from ? 0 : 1) : (float) Math.min(1, Math.max(0, (t - from) / (to - from)));
      float[] c = colors[i - 1], d = colors[i];
      return (int) (c[3] + k * (d[3] - c[3]) + .5f) << 24 | (int) (c[0] + k * (d[0] - c[0]) + .5f) << 16
          | (int) (c[1] + k * (d[1] - c[1]) + .5f) << 8 | (int) (c[2] + k * (d[2] - c[2]) + .5f);
    }
  }

  /** A bitmap as a shader, also used to draw bitmaps that need blending or a color filter. */
  static final class Image extends Shading {
    private int[] pixels; // null for a layer on the GPU until the CPU asks
    final BufferedImage image;
    final int width, height, stride, offset;
    final String tileX, tileY;
    boolean filter = true;

    Image(BufferedImage image, String tileX, String tileY) { this(image, 0, 0, image.getWidth(), image.getHeight(), tileX, tileY); }

    /** The same pixels and tiling, unfiltered. */
    Image(Image s) {
      image = s.image;
      pixels = s.pixels;
      width = s.width;
      height = s.height;
      stride = s.stride;
      offset = s.offset;
      tileX = s.tileX;
      tileY = s.tileY;
      filter = false;
    }

    Image(BufferedImage image, int x, int y, int w, int h, String tileX, String tileY) {
      this.image = image;
      pixels = image instanceof GpuFrame.Layer ? null : Bitmaps.pixels(image);
      stride = image.getWidth();
      offset = y * stride + x;
      width = w;
      height = h;
      this.tileX = tileX;
      this.tileY = tileY;
    }

    int[] pixels() {
      int[] p = pixels;
      if (p == null) pixels = p = Bitmaps.pixels(image);
      return p;
    }

    private static int wrap(int i, int n, String mode) {
      return switch (mode) {
        case "REPEAT" -> Math.floorMod(i, n);
        case "MIRROR" -> { int k = Math.floorMod(i, 2 * n); yield k < n ? k : 2 * n - 1 - k; }
        case "DECAL" -> i < 0 || i >= n ? -1 : i;
        default -> i < 0 ? 0 : Math.min(i, n - 1);
      };
    }

    private int pixel(int x, int y) {
      int[] pixels = pixels();
      if (x >= 0 && y >= 0 && x < width && y < height) return pixels[offset + y * stride + x];
      x = wrap(x, width, tileX);
      y = wrap(y, height, tileY);
      return x < 0 || y < 0 ? 0 : pixels[offset + y * stride + x];
    }

    @Override void span(double x, double y, double dx, double dy, int count, int[] out) {
      double fx = x - .5 - Math.floor(x - .5), fy = y - .5 - Math.floor(y - .5);
      boolean whole = !filter || fx * 256 < 1 && fy * 256 < 1;
      if (dx != 1 || dy != 0 || !whole) { super.span(x, y, dx, dy, count, out); return; }
      // Pixels that are neither scaled nor between two others: copy what lies inside.
      int ix = (int) Math.floor(filter ? x - .5 : x), iy = (int) Math.floor(filter ? y - .5 : y);
      int from = 0, to = 0;
      if (iy >= 0 && iy < height) {
        from = Math.min(count, Math.max(0, -ix));
        to = Math.max(from, Math.min(count, width - ix));
        if (to > from) System.arraycopy(pixels(), offset + iy * stride + ix + from, out, from, to - from);
      }
      for (int i = 0; i < from; i++) out[i] = pixel(ix + i, iy);
      for (int i = to; i < count; i++) out[i] = pixel(ix + i, iy);
    }

    @Override int at(double x, double y) {
      if (!filter) return pixel((int) Math.floor(x), (int) Math.floor(y));
      x -= .5;
      y -= .5;
      int ix = (int) Math.floor(x), iy = (int) Math.floor(y);
      int fx = (int) ((x - ix) * 256), fy = (int) ((y - iy) * 256);
      if (fx == 0 && fy == 0) return pixel(ix, iy);
      int a, b, c, d;
      if (ix >= 0 && iy >= 0 && ix < width - 1 && iy < height - 1) {
        int from = offset + iy * stride + ix;
        int[] pixels = pixels();
        a = pixels[from];
        b = pixels[from + 1];
        c = pixels[from + stride];
        d = pixels[from + stride + 1];
      } else {
        a = pixel(ix, iy);
        b = pixel(ix + 1, iy);
        c = pixel(ix, iy + 1);
        d = pixel(ix + 1, iy + 1);
      }
      if (a == b && a == c && a == d) return a;
      int out = 0;
      for (int shift = 24; shift >= 0; shift -= 8) {
        int top = (a >>> shift & 255) * (256 - fx) + (b >>> shift & 255) * fx;
        int bottom = (c >>> shift & 255) * (256 - fx) + (d >>> shift & 255) * fx;
        out |= top * (256 - fy) + bottom * fy + 32768 >>> 16 << shift;
      }
      return out;
    }
  }

  static final class Compose extends Shading {
    final Shading below, above;
    final Blend mode;
    Compose(Shading below, Shading above, Blend mode) { this.below = below; this.above = above; this.mode = mode; }

    @Override int at(double x, double y) { return mode.mix(above.sample(x, y), below.sample(x, y)); }
    @Override void span(double x, double y, double dx, double dy, int count, int[] out) {
      int[] top = new int[count];
      below.samples(x, y, dx, dy, count, out);
      above.samples(x, y, dx, dy, count, top);
      for (int i = 0; i < count; i++) out[i] = mode.mix(top[i], out[i]);
    }
    @Override boolean heavy() { return above.heavy() || below.heavy(); }
  }

  private static int[] colors(Object value) {
    if (value == null) throw new Vm.Thrown(new NullPointerException("colors"));
    if (value instanceof int[] argb) return argb;
    long[] packed = (long[]) value;
    int[] argb = new int[packed.length];
    for (int i = 0; i < argb.length; i++) argb[i] = Tones.argb(packed[i]);
    return argb;
  }

  private static int color(Object value) { return value instanceof Long l ? Tones.argb(l) : (int) value; }

  private static Shading gradient(int kind, int geometry, Object[] a) {
    double[] g = new double[geometry];
    for (int i = 0; i < geometry; i++) g[i] = f(a[i]);
    boolean list = a[geometry] == null || a[geometry].getClass().isArray();
    int[] argb = list ? colors(a[geometry]) : new int[]{color(a[geometry]), color(a[geometry + 1])};
    float[] stops = list ? (float[]) a[geometry + 1] : null;
    String mode = kind == 2 ? "CLAMP" : (String) data(a[geometry + 2]);
    if (kind == 1 && !(g[2] > 0) || kind == 3 && !(g[5] > 0))
      throw new Vm.Thrown(new IllegalArgumentException("ending radius must be > 0"));
    return new Gradient(kind, g, argb, stops, mode);
  }

  static Object invoke(Vm vm, String owner, Obj self, String method, Object[] a) {
    if (method.startsWith("<init>(")) {
      switch (owner) {
        case "Landroid/graphics/Shader;" -> { return null; }
        case "Landroid/graphics/LinearGradient;" -> { self.data = gradient(0, 4, a); return null; }
        case "Landroid/graphics/RadialGradient;" -> {
          int floats = method.startsWith("<init>(FFFFFF") ? 6 : 3;
          Object[] args = a;
          if (floats == 6) args = new Object[]{a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8]};
          self.data = gradient(floats == 6 ? 3 : 1, floats, args);
          return null;
        }
        case "Landroid/graphics/SweepGradient;" -> { self.data = gradient(2, 2, a); return null; }
        case "Landroid/graphics/BitmapShader;" -> {
          self.data = new Image(Bitmaps.image(a[0]), (String) data(a[1]), (String) data(a[2]));
          return null;
        }
        case "Landroid/graphics/ComposeShader;" -> {
          Shading below = of(a[0]), above = of(a[1]);
          Blend mode = a[2] instanceof Obj o && o.data instanceof Blend b ? b : Blend.of(a[2]);
          self.data = new Compose(below, above, mode);
          return null;
        }
      }
    }
    switch (method) {
      case "setLocalMatrix(Landroid/graphics/Matrix;)V" -> { of(self).local((Mat) data(a[0])); return null; }
      case "getLocalMatrix(Landroid/graphics/Matrix;)Z" -> {
        Mat m = of(self).local;
        if (m != null) ((Mat) data(a[0])).setTransform(m);
        return m == null ? 0 : 1;
      }
      case "setFilterMode(I)V" -> { ((Image) self.data).filter = (int) a[0] != 1; return null; }
      case "getFilterMode()I" -> { return ((Image) self.data).filter ? 2 : 1; }
      case "setMaxAnisotropy(I)V" -> { return null; } // sampling quality hint with no software equivalent
    }
    throw new UnsupportedOperationException(owner + "." + method);
  }
}
