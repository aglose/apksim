package dev.apksim.art;

import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;
import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.awt.image.BufferedImage;

/** Blurs, mask filters and RenderEffect image filters on premultiplied pixels. */
final class Effects {
  private static final String EFFECT = "Landroid/graphics/RenderEffect;";

  /** BlurMaskFilter. */
  record Blur(float radius, String style) {}

  /** A layer's pixels with the device position of its top left corner. */
  record Result(BufferedImage image, int x, int y) {}

  interface Effect {
    Result apply(Result in, Mat total);
    /** Device pixels beyond the output that can influence it. */
    default int margin(Mat total) { return 0; }
  }

  private static double scale(Mat t) { return Math.sqrt(Math.abs(t.getDeterminant())); }

  private static void average(int[] src, int[] dst, int w, int h, int r) {
    for (int y = 0; y < h; y++) {
      int sum = 0, start = y * w;
      for (int x = -r; x < w; x++) {
        if (x + r < w) sum += src[start + x + r];
        if (x > r) sum -= src[start + x - r - 1];
        if (x >= 0) dst[x * h + y] = (sum + r) / (2 * r + 1);
      }
    }
  }

  /** Three box passes per axis approximate a Gaussian. Values are 0..255, the edges fade to zero. */
  static int[] blur(int[] pixels, int w, int h, int rx, int ry) {
    int[] temp = new int[pixels.length];
    for (int pass = 0; pass < 3; pass++) {
      average(pixels, temp, w, h, rx);
      average(temp, pixels, h, w, ry);
    }
    return pixels;
  }

  /** A mask at its full size from one sample for each square of step pixels, the first at half a step. */
  static int[] stretch(int[] few, int stride, int step, int w, int h) {
    int[] out = new int[w * h];
    int last = few.length / stride - 1, unit = 2 * step, round = unit * unit / 2;
    for (int y = 0; y < h; y++) {
      int py = Math.max(0, 2 * y + 1 - step), row = py / unit, fy = py % unit, below = Math.min(last, row + 1) * stride;
      row *= stride;
      for (int x = 0; x < w; x++) {
        int px = Math.max(0, 2 * x + 1 - step), at = px / unit, fx = px % unit, next = Math.min(stride - 1, at + 1);
        int top = few[row + at] * (unit - fx) + few[row + next] * fx, low = few[below + at] * (unit - fx) + few[below + next] * fx;
        out[y * w + x] = (top * (unit - fy) + low * fy + round) / (unit * unit);
      }
    }
    return out;
  }

  /** One pixel of a BlurMaskFilter style from the blurred and the sharp mask. */
  static int masked(String style, int blurred, int sharp) {
    return switch (style) {
      case "SOLID" -> Math.max(blurred, sharp);
      case "OUTER" -> blurred * (255 - sharp) / 255;
      case "INNER" -> blurred * sharp / 255;
      default -> blurred;
    };
  }

  // The radius of each of three boxes for a Gaussian of this standard deviation.
  private static int box(double sigma) { return Math.max(0, Math.min(256, (int) Math.round((Math.sqrt(4 * sigma * sigma + 1) - 1) / 2))); }

  private static BufferedImage blur(BufferedImage in, int rx, int ry) {
    if (in instanceof GpuFrame.Layer l) return l.frame.blur(l, rx, ry);
    int w = in.getWidth(), h = in.getHeight();
    int[] src = Bitmaps.pixels(in), channel = new int[src.length];
    BufferedImage out = GuestCanvas.buffer(w, h);
    int[] dst = Bitmaps.pixels(out);
    for (int shift = 24; shift >= 0; shift -= 8) {
      for (int i = 0; i < src.length; i++) channel[i] = src[i] >>> shift & 255;
      channel = blur(channel, w, h, rx, ry);
      for (int i = 0; i < src.length; i++) dst[i] |= channel[i] << shift;
    }
    return out;
  }

  private static Effect of(Object effect) { return effect == null ? null : (Effect) data(effect); }

  static Effect effect(Obj peer) { return peer == null ? null : of(peer); }

  private static Obj peer(Vm vm, Effect e) {
    Obj o = vm.allocate(EFFECT);
    o.data = e;
    return o;
  }

  private static Effect chain(Effect outer, Effect inner) {
    if (inner == null) return outer;
    return new Effect() {
      public Result apply(Result in, Mat t) { return outer.apply(inner.apply(in, t), t); }
      public int margin(Mat t) { return outer.margin(t) + inner.margin(t); }
    };
  }

  static Object invoke(Vm vm, Obj self, String name, String method, Object[] a) {
    switch (name) {
      case "createBlurEffect" -> {
        float x = f(a[0]), y = f(a[1]);
        Effect input = a.length == 4 ? of(a[2]) : null;
        String edge = (String) data(a[a.length - 1]);
        Effect blur = new Effect() {
          // Radii convert to standard deviations as in Skia, then follow the canvas scale.
          private int rx(Mat t) { return x <= 0 ? 0 : box((x * .57735 + .5) * scale(t)); }
          private int ry(Mat t) { return y <= 0 ? 0 : box((y * .57735 + .5) * scale(t)); }
          public int margin(Mat t) { return edge.equals("DECAL") ? 3 * Math.max(rx(t), ry(t)) : 0; }
          public Result apply(Result in, Mat t) {
            int rx = rx(t), ry = ry(t);
            if (rx == 0 && ry == 0) return in;
            if (edge.equals("DECAL")) return new Result(blur(in.image, rx, ry), in.x, in.y);
            // Other edge treatments extend the content past its bounds before blurring.
            int px = 3 * rx, py = 3 * ry, w = in.image.getWidth(), h = in.image.getHeight();
            Shading.Image source = new Shading.Image(in.image, edge, edge);
            source.filter = false;
            if (in.image instanceof GpuFrame.Layer l) {
              GpuFrame.Layer wide = redraw(l, w + 2 * px, h + 2 * py, source, -px, -py, null, Blend.SRC);
              Shading.Image middle = new Shading.Image(l.frame.blur(wide, rx, ry), px, py, w, h, "DECAL", "DECAL");
              middle.filter = false;
              return new Result(redraw(l, w, h, middle, 0, 0, null, Blend.SRC), in.x, in.y);
            }
            BufferedImage wide = GuestCanvas.buffer(w + 2 * px, h + 2 * py);
            int[] p = Bitmaps.pixels(wide);
            for (int j = 0, i = 0; j < wide.getHeight(); j++) for (int k = 0; k < wide.getWidth(); k++) p[i++] = source.at(k - px, j - py);
            wide = blur(wide, rx, ry);
            BufferedImage out = GuestCanvas.buffer(w, h);
            int[] q = Bitmaps.pixels(out);
            p = Bitmaps.pixels(wide);
            for (int j = 0; j < h; j++) System.arraycopy(p, (j + py) * wide.getWidth() + px, q, j * w, w);
            return new Result(out, in.x, in.y);
          }
        };
        return peer(vm, chain(blur, input));
      }
      case "createOffsetEffect" -> {
        float x = f(a[0]), y = f(a[1]);
        Effect move = new Effect() {
          private int dx(Mat t) { return (int) Math.round(t.getScaleX() * x + t.getShearX() * y); }
          private int dy(Mat t) { return (int) Math.round(t.getShearY() * x + t.getScaleY() * y); }
          public int margin(Mat t) { return Math.max(Math.abs(dx(t)), Math.abs(dy(t))); }
          public Result apply(Result in, Mat t) { return new Result(in.image, in.x + dx(t), in.y + dy(t)); }
        };
        return peer(vm, chain(move, a.length == 3 ? of(a[2]) : null));
      }
      case "createColorFilterEffect" -> {
        Blend.Tone tone = Blend.tone(a[0]);
        Effect filter = (in, t) -> {
          if (in.image instanceof GpuFrame.Layer l) return new Result(redraw(l, l.getWidth(), l.getHeight(), plain(l), 0, 0, tone, Blend.SRC), in.x, in.y);
          BufferedImage out = GuestCanvas.buffer(in.image.getWidth(), in.image.getHeight());
          int[] p = Bitmaps.pixels(in.image), q = Bitmaps.pixels(out);
          for (int i = 0; i < p.length; i++) q[i] = tone.apply(p[i]);
          return new Result(out, in.x, in.y);
        };
        return peer(vm, chain(filter, a.length == 2 ? of(a[1]) : null));
      }
      case "createBitmapEffect" -> {
        BufferedImage image = Bitmaps.image(a[0]);
        Rectangle whole = new Rectangle(0, 0, image.getWidth(), image.getHeight());
        var src = a.length == 1 || a[1] == null ? whole : Geometry.bounds((Obj) a[1]);
        var dst = a.length == 1 ? whole : Geometry.bounds((Obj) a[2]);
        return peer(vm, (in, t) -> draw(in, t, c -> c.image(image, src, dst, null)));
      }
      case "createShaderEffect" -> {
        Obj shader = (Obj) a[0];
        return peer(vm, (in, t) -> draw(in, t, c -> {
          GuestCanvas.Ink ink = new GuestCanvas.Ink(0xff000000);
          ink.shader = shader;
          c.cover(ink);
        }));
      }
      case "createRuntimeShaderEffect" -> {
        Obj shader = (Obj) a[0];
        String input = (String) a[1];
        return peer(vm, (in, t) -> {
          // The shader sees the content as a child shader in layer coordinates.
          Shading.Image content = new Shading.Image(in.image, "DECAL", "DECAL");
          Mat device = new Mat(java.awt.geom.AffineTransform.getTranslateInstance(in.x, in.y));
          Mat inverse = t.inverse();
          if (inverse != null) content.local(new Mat(inverse).pre(device));
          Shader program = (Shader) shader.data;
          Object before = program.child(input, content);
          try { return draw(in, t, c -> {
            GuestCanvas.Ink ink = new GuestCanvas.Ink(0xff000000);
            ink.shader = shader;
            c.cover(ink);
          }); } finally { program.child(input, before); } // the layer is gone after this frame
        });
      }
      case "createBlendModeEffect" -> {
        Effect dst = of(a[0]), src = of(a[1]);
        Blend mode = Blend.of(a[2]);
        return peer(vm, new Effect() {
          public int margin(Mat t) { return Math.max(dst == null ? 0 : dst.margin(t), src == null ? 0 : src.margin(t)); }
          public Result apply(Result in, Mat t) {
            Result below = dst == null ? in : dst.apply(in, t), above = src == null ? in : src.apply(in, t);
            if (in.image instanceof GpuFrame.Layer l) {
              GpuFrame.Layer made = redraw(l, l.getWidth(), l.getHeight(), plain(below.image), in.x - below.x, in.y - below.y, null, Blend.SRC);
              paint(l.frame, made, plain(above.image), in.x - above.x, in.y - above.y, null, mode);
              return new Result(made, in.x, in.y);
            }
            BufferedImage out = GuestCanvas.buffer(in.image.getWidth(), in.image.getHeight());
            int[] q = Bitmaps.pixels(out);
            int w = out.getWidth();
            for (int i = 0; i < q.length; i++)
              q[i] = mode.mix(pixel(above, in.x + i % w, in.y + i / w), pixel(below, in.x + i % w, in.y + i / w));
            return new Result(out, in.x, in.y);
          }
        });
      }
      case "createChainEffect" -> { return peer(vm, chain(of(a[0]), of(a[1]))); }
    }
    throw new UnsupportedOperationException(EFFECT + "." + method);
  }

  private static int pixel(Result r, int x, int y) {
    x -= r.x;
    y -= r.y;
    return x < 0 || y < 0 || x >= r.image.getWidth() || y >= r.image.getHeight() ? 0 : Bitmaps.pixels(r.image)[y * r.image.getWidth() + x];
  }

  private static Shading.Image plain(BufferedImage image) {
    Shading.Image out = new Shading.Image(image, "DECAL", "DECAL");
    out.filter = false;
    return out;
  }

  /** On the GPU: a new layer covered by an image, whose pixel x, y comes to the corner. */
  private static GpuFrame.Layer redraw(GpuFrame.Layer of, int w, int h, Shading.Image source, int x, int y, Blend.Tone tone, Blend mode) {
    GpuFrame.Layer out = of.frame.layer(w, h);
    paint(of.frame, out, source, x, y, tone, mode);
    return out;
  }
  private static void paint(GpuFrame frame, GpuFrame.Layer to, Shading.Image source, int x, int y, Blend.Tone tone, Blend mode) {
    frame.draw(to, new Rectangle(0, 0, to.getWidth(), to.getHeight()), null, source, new Mat(java.awt.geom.AffineTransform.getTranslateInstance(-x, -y)), 255, 1, tone, mode);
  }

  private static Result draw(Result in, Mat t, java.util.function.Consumer<GuestCanvas> content) {
    if (in.image instanceof GpuFrame.Layer l) {
      GpuFrame.Layer out = l.frame.layer(l.getWidth(), l.getHeight());
      try (GuestCanvas c = GuestCanvas.on(out, new Mat(java.awt.geom.AffineTransform.getTranslateInstance(-in.x, -in.y)).pre(t))) { content.accept(c); }
      return new Result(out, in.x, in.y);
    }
    BufferedImage out = GuestCanvas.buffer(in.image.getWidth(), in.image.getHeight());
    java.awt.Graphics2D g = GuestCanvas.graphics(out);
    g.translate(-in.x, -in.y);
    g.transform(t);
    try (GuestCanvas c = new GuestCanvas(g, out.getWidth(), out.getHeight(), null)) { content.accept(c); }
    return new Result(out, in.x, in.y);
  }

  static Object maskFilter(String owner, Obj self, String method, Object[] a) {
    if (owner.equals("Landroid/graphics/MaskFilter;") && method.equals("<init>()V")) return null;
    if (!owner.equals("Landroid/graphics/BlurMaskFilter;") || !method.startsWith("<init>(FL"))
      throw new UnsupportedOperationException(owner + "." + method);
    if (!(f(a[0]) > 0)) throw new Vm.Thrown(new IllegalArgumentException("radius must be > 0"));
    self.data = new Blur(f(a[0]), (String) data(a[1]));
    return null;
  }
}
