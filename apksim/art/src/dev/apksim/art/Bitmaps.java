package dev.apksim.art;

import static dev.apksim.art.Gfx.bits;
import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;
import static dev.apksim.art.Gfx.illegal;
import dev.apksim.art.Tones.Value;
import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.awt.geom.AffineTransform;
import java.awt.geom.Rectangle2D;
import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;

/** Bitmap, BitmapFactory, BitmapRegionDecoder and NinePatch over premultiplied ARGB pixels. */
final class Bitmaps {
  static final String TYPE = "Landroid/graphics/Bitmap;", CONFIG = "Landroid/graphics/Bitmap$Config;";
  private static final String OPTIONS = "Landroid/graphics/BitmapFactory$Options;";
  static final int DENSITY = 320; // of the display, and of bitmaps that name no other

  /** Premultiplied channels in the bitmap's space. F16 also keeps the actual half words:
   * Java2D and the shader sampler can only see an eight-bit projection of those pixels. */
  static final class Pixels extends BufferedImage {
    String config = "ARGB_8888";
    int density = DENSITY, generation = 1;
    boolean mutable = true, alpha = true, premultiplied = true, mipmap;
    Patch patch;
    Object space;
    ArmBitmaps.Hardware hardware;
    private long[] halves;

    int spaceId() {
      if (space == null) return config.equals("RGBA_F16") ? 2 : 0;
      if (config.equals("ALPHA_8")) return 0;
      int id = (int) data(space);
      return config.equals("RGBA_F16") && id <= 1 ? id + 2 : id;
    }

    // Leave the old sRGB approximation for spaces for which we have no transfer or primaries.
    int drawingSpace() {
      int id = spaceId();
      return Tones.rgbSpace(id) ? id : 0;
    }

    /** The codecs currently produce sRGB. Convert before any decoder-supplied drawing. */
    void decodedSpace(Object target) {
      if (target == null) return;
      int to = (int) data(target);
      if (to == 14 || to == 15 || to == 18) throw illegal("The color space must be RGB");
      if (to == 0 || !Tones.rgbSpace(to)) return;
      int[] dst = pixels(this);
      for (int i = 0; i < dst.length; i++) dst[i] = recolor(dst[i], 0, to);
      space = target;
    }

    boolean needsFit() { return config.equals("RGB_565") || config.equals("ALPHA_8") || config.equals("RGBA_F16"); }

    // Lazily materialize the full-precision plane when starting from an eight-bit image.
    long[] halves() {
      if (halves == null) {
        int[] src = pixels(this);
        halves = new long[src.length];
        for (int i = 0; i < src.length; i++) halves[i] = rgba(src[i]);
      }
      return halves;
    }

    void putHalf(int i, long rgba) {
      halves()[i] = rgba;
      pixels(this)[i] = projection(rgba);
    }

    Value color(int i) {
      if (!config.equals("RGBA_F16")) return Tones.channels(Blend.straight(pixels(this)[i]), drawingSpace());
      long v = halves()[i];
      float a = component(v, 3), scale = a == 0 ? 0 : 1 / a;
      int id = drawingSpace();
      return new Value(new float[]{Tones.clamp(component(v, 0) * scale, id), Tones.clamp(component(v, 1) * scale, id),
          Tones.clamp(component(v, 2) * scale, id), a}, id);
    }

    int pixel(int i) {
      return drawingSpace() == 0 && !config.equals("RGBA_F16") ? Blend.straight(pixels(this)[i]) : color(i).argb();
    }

    void set(int i, int argb) {
      if (config.equals("RGBA_F16")) putHalf(i, rgba(Tones.value(argb).convert(drawingSpace()), 1));
      else {
        if (drawingSpace() != 0) argb = Tones.value(argb).convert(drawingSpace()).channels();
        pixels(this)[i] = fit(this, Blend.premultiply(argb));
      }
    }

    /** Source and source-over with coverage, in premultiplied half-float channels. */
    void fillHalf(Rectangle area, int[] mask, Value value, float fade, Blend mode) {
      long[] dst = halves();
      int[] view = pixels(this);
      long src = rgba(value, fade);
      float opacity = mode == Blend.SRC ? 1 : component(src, 3);
      for (int y = 0, m = 0; y < area.height; y++) {
        int i = (area.y + y) * getWidth() + area.x;
        for (int x = 0; x < area.width; x++, i++, m++) {
          float coverage = mask == null ? 1 : mask[m] / 255f;
          if (coverage == 0) continue;
          float keep = 1 - coverage * opacity;
          long out = src;
          if (keep != 0) {
            out = 0;
            for (int k = 0; k < 4; k++) {
              float v = component(src, k) * coverage + component(dst[i], k) * keep;
              out |= (long) Tones.half(v) << (16 * k);
            }
          }
          dst[i] = out;
          view[i] = projection(out);
        }
      }
    }

    /** Quantize the covered pixels after each eight-bit blend, before the next draw reads them. */
    void finish(Rectangle area, int[] mask) {
      int[] dst = pixels(this);
      for (int y = 0, m = 0; y < area.height; y++) {
        int i = (area.y + y) * getWidth() + area.x;
        for (int x = 0; x < area.width; x++, i++, m++) {
          if (mask != null && mask[m] == 0) continue;
          dst[i] = fit(this, dst[i]);
          if (halves != null) halves[i] = rgba(dst[i]);
        }
      }
    }

    void erase(Value value) {
      value = value.convert(drawingSpace());
      if (config.equals("RGBA_F16")) {
        long v = rgba(value, 1);
        if (halves == null) halves = new long[pixels(this).length];
        Arrays.fill(halves, v);
        Arrays.fill(pixels(this), projection(v));
      } else Arrays.fill(pixels(this), fit(this, Blend.premultiply(value.channels())));
    }

    Pixels(int w, int h) { super(w, h, TYPE_INT_ARGB_PRE); }

    Pixels like(Pixels other) {
      config = other.config.equals("HARDWARE") ? "ARGB_8888" : other.config;
      density = other.density;
      alpha = other.alpha;
      premultiplied = other.premultiplied;
      space = other.space;
      patch = other.patch;
      return this;
    }
  }

  // Android's little-endian RGBA_F16 layout, including a full half for alpha.
  private static long rgba(float r, float g, float b, float a) {
    return Tones.half(r) | (long) Tones.half(g) << 16 | (long) Tones.half(b) << 32 | (long) Tones.half(a) << 48;
  }

  private static long rgba(Value value, float fade) {
    float[] c = value.c();
    float a = c[3] * fade;
    return rgba(c[0] * a, c[1] * a, c[2] * a, a);
  }

  private static long rgba(int v) {
    return rgba((v >> 16 & 255) / 255f, (v >> 8 & 255) / 255f, (v & 255) / 255f, (v >>> 24) / 255f);
  }

  private static float component(long v, int k) { return Tones.half((short) (v >>> (16 * k))); }

  private static int projection(long v) {
    int result = 0;
    for (int i = 0; i < 4; i++) {
      int channel = Math.max(0, Math.min(255, Math.round(component(v, i) * 255)));
      result |= channel << (i == 3 ? 24 : 16 - i * 8);
    }
    return result;
  }

  static int drawingSpace(BufferedImage image) { return image instanceof Pixels p ? p.drawingSpace() : 0; }

  static int recolor(int premultiplied, int from, int to) {
    if (from == to || premultiplied == 0) return premultiplied;
    // For 8-bit components sRGB and its extended variant coincide, as do the linear pair.
    if (from <= 3 && to <= 3 && from % 2 == to % 2) return premultiplied;
    return Blend.premultiply(Tones.channels(Blend.straight(premultiplied), from).convert(to).channels());
  }

  /** What is left of a recycled bitmap: it still answers its size. */
  record Gone(int width, int height) {}

  static int[] pixels(BufferedImage image) {
    if (image instanceof GpuFrame.Layer layer) return layer.pixels();
    return ((DataBufferInt) image.getRaster().getDataBuffer()).getData();
  }

  static BufferedImage image(Object bitmap) {
    if (bitmap == null) throw new Vm.Thrown(new NullPointerException("bitmap"));
    Object data = ((Obj) bitmap).data;
    if (data instanceof BufferedImage image) return image;
    throw new Vm.Thrown(new RuntimeException("Canvas: trying to use a recycled bitmap " + bitmap));
  }

  /** Its pixels were written in place. */
  static void changed(BufferedImage image) { if (image instanceof Pixels p) p.generation++; }
  static boolean mutable(BufferedImage image) { return !(image instanceof Pixels p) || p.mutable; }
  static int density(BufferedImage image) { return image instanceof Pixels p ? p.density : 0; }
  static boolean alphaOnly(BufferedImage image) { return image instanceof Pixels p && p.config.equals("ALPHA_8"); }

  static Obj peer(Vm vm, BufferedImage image) {
    Obj bitmap = vm.allocate(TYPE);
    bitmap.data = image;
    return bitmap;
  }

  private static Pixels create(int w, int h, String config) {
    if (w <= 0 || h <= 0) throw illegal("width and height must be > 0");
    if ((long) w * h > 100_000_000) throw new Vm.Thrown(new OutOfMemoryError("Bitmap " + w + "x" + h));
    Pixels p = new Pixels(w, h);
    p.config = config;
    if (config.equals("RGB_565")) {
      p.alpha = false;
      Arrays.fill(pixels(p), 0xff000000);
    }
    return p;
  }

  private static String config(Object constant) {
    if (constant == null) throw new Vm.Thrown(new NullPointerException("config"));
    return (String) ((Obj) constant).data;
  }

  private static int bytes(String config) {
    return switch (config) {
      case "ALPHA_8" -> 1;
      case "RGB_565", "ARGB_4444" -> 2;
      case "RGBA_F16" -> 8;
      default -> 4;
    };
  }

  /** What this config can hold of a premultiplied color. */
  private static int fit(Pixels p, int argb) {
    return switch (p.config) {
      case "ALPHA_8" -> argb & 0xff000000;
      case "RGB_565" -> {
        int r = argb >> 16 & 248, g = argb >> 8 & 252, b = argb & 248;
        yield 0xff000000 | (r | r >> 5) << 16 | (g | g >> 6) << 8 | b | b >> 5;
      }
      default -> p.alpha ? argb : argb | 0xff000000;
    };
  }

  static Pixels convert(BufferedImage from, String config, boolean mutable) {
    Pixels out = new Pixels(from.getWidth(), from.getHeight());
    if (from instanceof Pixels p) out.like(p);
    out.config = config;
    if (config.equals("RGB_565")) out.alpha = false;
    if (config.equals("ALPHA_8")) out.space = null;
    out.mutable = mutable;
    int[] src = pixels(from), dst = pixels(out);
    if (config.equals("ALPHA_8") || config.equals("RGB_565")) for (int i = 0; i < src.length; i++) dst[i] = fit(out, src[i]);
    else System.arraycopy(src, 0, dst, 0, src.length);
    if (config.equals("RGBA_F16") && from instanceof Pixels p && p.halves != null) out.halves = p.halves.clone();
    return out;
  }

  static Pixels crop(BufferedImage src, int x, int y, int w, int h) {
    Pixels out = new Pixels(w, h);
    if (src instanceof Pixels p) out.like(p);
    out.patch = null;
    int[] from = pixels(src), to = pixels(out);
    for (int row = 0; row < h; row++) System.arraycopy(from, (y + row) * src.getWidth() + x, to, row * w, w);
    if (src instanceof Pixels p && p.halves != null) {
      out.halves = new long[w * h];
      for (int row = 0; row < h; row++) System.arraycopy(p.halves, (y + row) * src.getWidth() + x, out.halves, row * w, w);
    }
    return out;
  }

  /** Bilinear when enlarging, area average when reducing by more than two. */
  static Pixels scaled(BufferedImage src, int w, int h, boolean filter) {
    if (src.getWidth() == w && src.getHeight() == h) return crop(src, 0, 0, w, h);
    int sx = src.getWidth() / w, sy = src.getHeight() / h;
    if (filter && (sx > 1 || sy > 1)) src = average(src, Math.max(1, sx), Math.max(1, sy));
    Pixels out = new Pixels(w, h);
    if (src instanceof Pixels p) out.like(p);
    out.patch = null;
    Shading.Image from = new Shading.Image(src, "CLAMP", "CLAMP");
    from.filter = filter;
    int[] to = pixels(out);
    double dx = (double) src.getWidth() / w, dy = (double) src.getHeight() / h;
    if (!filter && src instanceof Pixels p && p.halves != null) {
      int[] view = pixels(src);
      out.halves = new long[w * h];
      for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int at = (int) ((y + .5) * dy) * src.getWidth() + (int) ((x + .5) * dx);
        out.halves[y * w + x] = p.halves[at];
        to[y * w + x] = view[at];
      }
    } else for (int y = 0; y < h; y++) for (int x = 0; x < w; x++)
      to[y * w + x] = fit(out, from.at((x + .5) * dx, (y + .5) * dy));
    return out;
  }

  private static Pixels average(BufferedImage src, int sx, int sy) {
    int w = Math.max(1, src.getWidth() / sx), h = Math.max(1, src.getHeight() / sy);
    Pixels out = new Pixels(w, h);
    if (src instanceof Pixels p) out.like(p);
    out.patch = null;
    int[] from = pixels(src), to = pixels(out);
    int stride = src.getWidth();
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
      int a = 0, r = 0, g = 0, b = 0, n = 0;
      for (int j = y * sy; j < Math.min(src.getHeight(), (y + 1) * sy); j++)
        for (int i = x * sx; i < Math.min(stride, (x + 1) * sx); i++, n++) {
          int c = from[j * stride + i];
          a += c >>> 24;
          r += c >> 16 & 255;
          g += c >> 8 & 255;
          b += c & 255;
        }
      to[y * w + x] = (a + n / 2) / n << 24 | (r + n / 2) / n << 16 | (g + n / 2) / n << 8 | (b + n / 2) / n;
    }
    return out;
  }

  private static Pixels transformed(BufferedImage src, int x, int y, int w, int h, Mat m, boolean filter) {
    if (x < 0 || y < 0) throw illegal("x and y must be >= 0");
    if (w <= 0 || h <= 0) throw illegal("width and height must be > 0");
    if (x + w > src.getWidth()) throw illegal("x + width must be <= bitmap.width()");
    if (y + h > src.getHeight()) throw illegal("y + height must be <= bitmap.height()");
    if (m == null || m.isIdentity()) return crop(src, x, y, w, h);
    Rectangle2D area = m.bounds(new Rectangle(0, 0, w, h));
    boolean straight = m.getShearX() == 0 && m.getShearY() == 0 && !m.perspective();
    int nw = Math.max(1, Math.round((float) area.getWidth())), nh = Math.max(1, Math.round((float) area.getHeight()));
    if (straight && m.getScaleX() > 0 && m.getScaleY() > 0) return scaled(crop(src, x, y, w, h), nw, nh, filter);
    Pixels out = new Pixels(nw, nh);
    if (src instanceof Pixels p) out.like(p);
    out.patch = null;
    if (!straight) out.alpha = true;
    try (GuestCanvas c = new GuestCanvas(GuestCanvas.graphics(out), nw, nh, null)) {
      c.concat(AffineTransform.getTranslateInstance(-area.getX(), -area.getY()));
      c.concat(m);
      GuestCanvas.Ink ink = new GuestCanvas.Ink();
      ink.flag(GuestCanvas.Ink.FILTER, filter ? 1 : 0);
      ink.aa = !straight;
      c.image(crop(src, x, y, w, h), new Rectangle(0, 0, w, h), new Rectangle(0, 0, w, h), ink);
    }
    return out;
  }

  // ---- android.graphics.Bitmap ----

  static Object invoke(Vm vm, String owner, Obj self, String name, String method, Object[] a) {
    switch (owner) {
      case "Landroid/graphics/BitmapFactory;" -> { return factory(vm, name, method, a); }
      case OPTIONS -> {
        if (name.equals("requestCancelDecode")) return null; // decoding has always finished by now
        if (method.equals("<init>()V")) {
          Beans.set(self, "inPreferredConfig", vm.framework.graphics.constant(CONFIG, "ARGB_8888"));
          return null;
        }
        return Platform.MISSING;
      }
      case "Landroid/graphics/NinePatch;" -> { return patch(vm, self, name, method, a); }
      case "Landroid/graphics/BitmapRegionDecoder;" -> { return regions(vm, self, name, method, a); }
      default -> {}
    }
    if (self == null) return made(vm, name, method, a);
    if (self.data instanceof Gone gone) {
      switch (name) {
        case "isRecycled" -> { return 1; }
        case "recycle" -> { return null; }
        case "getWidth" -> { return gone.width; }
        case "getHeight" -> { return gone.height; }
        case "getConfig" -> { return null; }
        case "getAllocationByteCount", "getByteCount", "getGenerationId" -> { return 0; }
        default -> throw new Vm.Thrown(new IllegalStateException("Can't call " + name + "() on a recycled bitmap"));
      }
    }
    BufferedImage image = (BufferedImage) self.data;
    Pixels p = image instanceof Pixels own ? own : convert(image, "ARGB_8888", true);
    if (p != image) self.data = image = p;
    int w = p.getWidth(), h = p.getHeight();
    switch (name) {
      case "isRecycled" -> { return 0; }
      case "recycle" -> { self.data = new Gone(w, h); image.flush(); }
      case "getWidth" -> { return w; }
      case "getHeight" -> { return h; }
      case "getScaledWidth" -> { return scale(w, p.density, a[0]); }
      case "getScaledHeight" -> { return scale(h, p.density, a[0]); }
      case "getHardwareBuffer" -> { return HardwareBuffers.fromBitmap(p); }
      case "getConfig" -> { return vm.framework.graphics.constant(CONFIG, p.config); }
      case "getDensity" -> { return p.density; }
      case "setDensity" -> p.density = (int) a[0];
      case "getGenerationId" -> { return p.generation; }
      case "notifyPixelsChanged" -> p.generation++;
      case "isMutable" -> { return p.mutable ? 1 : 0; }
      case "hasAlpha" -> { return p.alpha ? 1 : 0; }
      case "setHasAlpha" -> { if (!p.config.equals("RGB_565")) p.alpha = (int) a[0] != 0; }
      case "isPremultiplied" -> { return p.premultiplied && p.alpha ? 1 : 0; }
      case "setPremultiplied" -> p.premultiplied = (int) a[0] != 0;
      case "hasMipMap" -> { return p.mipmap ? 1 : 0; }
      case "setHasMipMap" -> p.mipmap = (int) a[0] != 0;
      case "hasGainmap" -> { return 0; }
      case "getGainmap" -> { return null; }
      case "getColorSpace" -> { return alphaOnly(p) ? null : Tones.space(vm, p.spaceId()); }
      case "setColorSpace" -> p.space = a[0];
      case "getRowBytes" -> { return w * bytes(p.config); }
      case "getByteCount", "getAllocationByteCount" -> { return w * h * bytes(p.config); }
      case "prepareToDraw", "writeToParcel" -> {
        if (name.equals("writeToParcel")) throw new UnsupportedOperationException(owner + "." + method);
      }
      case "describeContents" -> { return 0; }
      case "getNinePatchChunk" -> { return p.patch == null ? null : p.patch.chunk().clone(); }
      case "eraseColor" -> {
        writable(p);
        p.erase(a[0] instanceof Long l ? Tones.value(l) : Tones.value((int) a[0]));
        p.generation++;
      }
      case "getPixel" -> {
        check(p, (int) a[0], (int) a[1]);
        return p.pixel((int) a[1] * w + (int) a[0]);
      }
      case "getColor" -> {
        check(p, (int) a[0], (int) a[1]);
        return Tones.peer(vm, p.color((int) a[1] * w + (int) a[0]));
      }
      case "setPixel" -> {
        writable(p);
        check(p, (int) a[0], (int) a[1]);
        p.set((int) a[1] * w + (int) a[0], (int) a[2]);
        p.generation++;
      }
      case "getPixels", "setPixels" -> {
        int[] list = (int[]) a[0];
        int at = (int) a[1], stride = (int) a[2], x = (int) a[3], y = (int) a[4], cw = (int) a[5], ch = (int) a[6];
        boolean set = name.startsWith("set");
        if (set) writable(p);
        if (cw == 0 || ch == 0) return null;
        if (x < 0 || y < 0) throw illegal(x < 0 ? "x must be >= 0" : "y must be >= 0");
        if (cw < 0 || ch < 0) throw illegal(cw < 0 ? "width must be >= 0" : "height must be >= 0");
        if (x + cw > w) throw illegal("x + width must be <= bitmap.width()");
        if (y + ch > h) throw illegal("y + height must be <= bitmap.height()");
        if (Math.abs(stride) < cw) throw illegal("abs(stride) must be >= width");
        int last = at + (ch - 1) * stride;
        if (at < 0 || at + cw > list.length || last < 0 || last + cw > list.length) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException());
        int[] own = p.spaceId() == 0 ? pixels(p) : null;
        for (int j = 0; j < ch; j++) for (int i = 0; i < cw; i++) {
          int from = at + j * stride + i, to = (y + j) * w + x + i;
          if (set) {
            if (own == null) p.set(to, list[from]);
            else own[to] = fit(p, Blend.premultiply(list[from]));
          } else list[from] = own == null ? p.pixel(to) : Blend.straight(own[to]);
        }
        if (set) p.generation++;
      }
      case "copyPixelsToBuffer", "copyPixelsFromBuffer" -> buffer(p, a[0], name.contains("To"));
      case "copy" -> {
        String config = config(a[0]);
        if (config.equals("HARDWARE") && (int) a[1] != 0) throw illegal("Hardware bitmaps are always immutable");
        return peer(vm, convert(p, config, (int) a[1] != 0));
      }
      case "asShared" -> {
        if (!p.mutable) return self;
        return peer(vm, convert(p, p.config, false));
      }
      case "reconfigure" -> {
        Pixels next = create((int) a[0], (int) a[1], config(a[2]));
        if ((long) next.getWidth() * next.getHeight() * bytes(next.config) > (long) w * h * bytes(p.config))
          throw illegal("Bitmap not large enough to support new configuration");
        next.density = p.density;
        next.generation = p.generation + 1;
        self.data = next;
      }
      case "setWidth" -> { return invoke(vm, owner, self, "reconfigure", method, new Object[]{a[0], h, vm.framework.graphics.constant(CONFIG, p.config)}); }
      case "setHeight" -> { return invoke(vm, owner, self, "reconfigure", method, new Object[]{w, a[0], vm.framework.graphics.constant(CONFIG, p.config)}); }
      case "setConfig" -> { return invoke(vm, owner, self, "reconfigure", method, new Object[]{w, h, a[0]}); }
      case "extractAlpha" -> { return peer(vm, alpha(p, a)); }
      case "sameAs" -> {
        return a[0] instanceof Obj o && o.data instanceof Pixels q && q.getWidth() == w && q.getHeight() == h
            && q.config.equals(p.config) && (p.config.equals("RGBA_F16") ? Arrays.equals(p.halves(), q.halves())
                : Arrays.equals(pixels(p), pixels(q))) ? 1 : 0;
      }
      case "compress" -> {
        int quality = (int) a[1];
        if (a[2] == null) throw new Vm.Thrown(new NullPointerException());
        if (quality < 0 || quality > 100) throw illegal("quality must be 0..100");
        byte[] out = Images.encode(p, config(a[0]), quality);
        vm.call(a[2], "write", "([BII)V", out, 0, out.length);
        return 1;
      }
      default -> throw new UnsupportedOperationException(owner + "." + method);
    }
    return null;
  }

  private static void writable(Pixels p) { if (!p.mutable) throw new Vm.Thrown(new IllegalStateException()); }

  private static void check(Pixels p, int x, int y) {
    if (x < 0 || y < 0) throw illegal(x < 0 ? "x must be >= 0" : "y must be >= 0");
    if (x >= p.getWidth()) throw illegal("x must be < bitmap.width()");
    if (y >= p.getHeight()) throw illegal("y must be < bitmap.height()");
  }

  private static int scale(int size, int from, Object to) {
    int target = to instanceof Integer n ? n : to instanceof Obj o && o.data instanceof GuestCanvas c ? c.density() : DENSITY;
    return from == 0 || target == 0 || from == target ? size : (int) ((size * (long) target + (from >> 1)) / from);
  }

  /** The alpha channel, blurred and grown by the paint's mask filter when there is one. */
  private static Pixels alpha(Pixels p, Object[] a) {
    int w = p.getWidth(), h = p.getHeight(), margin = 0;
    GuestCanvas.Ink ink = a.length > 0 && a[0] != null ? GuestCanvas.ink(a[0]) : null;
    if (ink != null && ink.mask != null) margin = (int) Math.ceil(((Effects.Blur) ink.mask.data).radius());
    Pixels out = new Pixels(w + 2 * margin, h + 2 * margin);
    out.config = "ALPHA_8";
    out.density = p.density;
    int[] from = pixels(p), to = pixels(out);
    int stride = out.getWidth();
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) to[(y + margin) * stride + x + margin] = from[y * w + x] >>> 24;
    if (margin > 0) {
      int r = Math.max(1, Math.round(margin * .57735f / 1.7f));
      int[] sharp = to.clone();
      Effects.blur(to, stride, out.getHeight(), r, r);
      String style = ((Effects.Blur) ink.mask.data).style();
      if (!style.equals("NORMAL")) for (int i = 0; i < to.length; i++) to[i] = Effects.masked(style, to[i], sharp[i]);
    }
    for (int i = 0; i < to.length; i++) to[i] <<= 24;
    if (a.length > 1 && a[1] instanceof int[] offset) offset[0] = offset[1] = -margin;
    return out;
  }

  /** Copies in the memory layout Android documents for each config: RGBA bytes, or little-endian shorts. */
  private static void buffer(Pixels p, Object buffer, boolean out) {
    if (!out) writable(p);
    int[] own = pixels(p);
    int size = bytes(p.config);
    java.nio.Buffer b = (java.nio.Buffer) (buffer instanceof Obj o ? o.data : buffer);
    int unit = b instanceof ByteBuffer ? 1 : b instanceof java.nio.ShortBuffer ? 2 : b instanceof java.nio.IntBuffer ? 4 : 0;
    if (unit == 0) throw new Vm.Thrown(new RuntimeException("unsupported Buffer subclass"));
    if ((long) b.remaining() * unit < (long) own.length * size)
      throw new Vm.Thrown(new RuntimeException(out ? "Buffer not large enough for pixels" : "Buffer not large enough for pixels"));
    ByteBuffer bytes = ByteBuffer.allocate(own.length * size).order(ByteOrder.LITTLE_ENDIAN);
    if (!out) {
      if (b instanceof ByteBuffer from) from.get(bytes.array());
      else if (b instanceof java.nio.ShortBuffer from) { short[] s = new short[bytes.capacity() / 2]; from.get(s); bytes.asShortBuffer().put(s); }
      else { int[] s = new int[bytes.capacity() / 4]; ((java.nio.IntBuffer) b).get(s); bytes.asIntBuffer().put(s); }
    }
    for (int i = 0; i < own.length; i++) {
      int c = own[i], r = c >> 16 & 255, g = c >> 8 & 255, bl = c & 255, al = c >>> 24;
      switch (p.config) {
        case "ALPHA_8" -> { if (out) bytes.put(i, (byte) al); else own[i] = bytes.get(i) << 24; }
        case "RGB_565" -> {
          if (out) bytes.putShort(i * 2, (short) (r >> 3 << 11 | g >> 2 << 5 | bl >> 3));
          else { int v = bytes.getShort(i * 2); own[i] = fit(p, (v >> 11 & 31) << 19 | (v >> 5 & 63) << 10 | (v & 31) << 3); }
        }
        case "ARGB_4444" -> {
          if (out) bytes.putShort(i * 2, (short) (r >> 4 << 12 | g >> 4 << 8 | bl >> 4 << 4 | al >> 4));
          else { int v = bytes.getShort(i * 2); own[i] = (v & 15) * 17 << 24 | (v >> 12 & 15) * 17 << 16 | (v >> 8 & 15) * 17 << 8 | (v >> 4 & 15) * 17; }
        }
        case "RGBA_F16" -> {
          if (out) bytes.putLong(i * 8, p.halves()[i]);
          else p.putHalf(i, bytes.getLong(i * 8));
        }
        default -> {
          if (out) bytes.putInt(i * 4, al << 24 | bl << 16 | g << 8 | r);
          else { int v = bytes.getInt(i * 4); own[i] = fit(p, v & 0xff00ff00 | (v & 255) << 16 | v >> 16 & 255); }
        }
      }
    }
    if (out) {
      if (b instanceof ByteBuffer to) to.put(bytes.array());
      else if (b instanceof java.nio.ShortBuffer to) to.put(bytes.asShortBuffer());
      else ((java.nio.IntBuffer) b).put(bytes.asIntBuffer());
    } else p.generation++;
  }

  /** The static factories of Bitmap. */
  private static Object made(Vm vm, String name, String method, Object[] a) {
    switch (name) {
      case "wrapHardwareBuffer" -> { return HardwareBuffers.bitmap(vm, (Obj) a[0], a[1]); }
      case "createScaledBitmap" -> {
        BufferedImage src = image(a[0]);
        int w = (int) a[1], h = (int) a[2];
        if (w <= 0 || h <= 0) throw illegal("width and height must be > 0");
        if (src.getWidth() == w && src.getHeight() == h && !mutable(src)) return a[0];
        return peer(vm, scaled(src, w, h, (int) a[3] != 0));
      }
      case "createBitmap" -> {
        int i = 0;
        int density = DENSITY;
        if (a[0] instanceof Obj first && !first.type.equals(TYPE)) {
          if (vm.isInstance(first, RenderNodes.PICTURE)) {
            int w = a.length > 1 ? (int) a[1] : (int) vm.call(first, "getWidth", "()I"), h = a.length > 1 ? (int) a[2] : (int) vm.call(first, "getHeight", "()I");
            Pixels p = (Pixels) RenderNodes.render(vm, first, w, h);
            p.mutable = false;
            if (a.length > 3 && !config(a[3]).equals("HARDWARE")) p.config = config(a[3]);
            return peer(vm, p);
          }
          i = 1; // DisplayMetrics
        } else if (a[0] == null) i = 1;
        else if (a[0] instanceof Obj) {
          BufferedImage src = image(a[0]);
          if (a.length == 1) return mutable(src) ? peer(vm, convert(src, src instanceof Pixels p ? p.config : "ARGB_8888", false)) : a[0];
          int x = (int) a[1], y = (int) a[2], w = (int) a[3], h = (int) a[4];
          Mat m = a.length > 5 ? (Mat) data(a[5]) : null;
          if (!mutable(src) && x == 0 && y == 0 && w == src.getWidth() && h == src.getHeight() && (m == null || m.isIdentity())) return a[0];
          return peer(vm, transformed(src, x, y, w, h, m, a.length > 6 && (int) a[6] != 0));
        }
        if (a[i] instanceof int[] colors) {
          i++;
          int count = 0;
          while (a[i + count] instanceof Integer) count++;
          int offset = count == 4 ? (int) a[i] : 0, stride = count == 4 ? (int) a[i + 1] : (int) a[i];
          int w = (int) a[i + count - 2], h = (int) a[i + count - 1];
          if (Math.abs(stride) < w) throw illegal("abs(stride) must be >= width");
          Pixels p = create(w, h, config(a[i + count]));
          int[] own = pixels(p);
          if (offset < 0 || offset + (h - 1) * stride + w > colors.length || offset + (h - 1) * stride < 0) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException());
          for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) own[y * w + x] = fit(p, Blend.premultiply(colors[offset + y * stride + x]));
          p.mutable = false;
          p.density = density;
          return peer(vm, p);
        }
        String config = config(a[i + 2]);
        if (config.equals("HARDWARE")) throw illegal("can't create mutable bitmap with Config.HARDWARE");
        Pixels p = create((int) a[i], (int) a[i + 1], config);
        p.density = density;
        if (a.length > i + 3 && (int) a[i + 3] == 0) {
          p.alpha = false;
          Arrays.fill(pixels(p), 0xff000000);
        }
        if (a.length > i + 4) p.space = a[i + 4];
        return peer(vm, p);
      }
      default -> throw new UnsupportedOperationException(TYPE + "." + method);
    }
  }

  // ---- BitmapFactory ----

  /** A host view of the app's stream, read only as far as the decoder needs. */
  static InputStream stream(Vm vm, Object peer) {
    if (peer instanceof InputStream in) return in;
    if (peer instanceof Obj o && o.data instanceof InputStream in && o.type.startsWith("Ljava/")) return in;
    return new InputStream() {
      @Override public int read() throws IOException {
        byte[] one = new byte[1];
        return read(one, 0, 1) < 0 ? -1 : one[0] & 255;
      }
      @Override public int read(byte[] b, int off, int len) throws IOException {
        if (len == 0) return 0;
        byte[] part = new byte[Math.min(len, 65536)];
        int n = (int) vm.call(peer, "read", "([BII)I", part, 0, part.length);
        if (n > 0) System.arraycopy(part, 0, b, off, n);
        return n;
      }
    };
  }

  private static Object option(Obj options, String key, Object fallback) {
    if (options == null) return fallback;
    Object value = Beans.value(options, key, fallback instanceof Integer ? "I" : "Ljava/lang/Object;");
    return value == null ? fallback : value;
  }

  private static Object factory(Vm vm, String name, String method, Object[] a) {
    Obj options = a[a.length - 1] instanceof Obj o && o.type.equals(OPTIONS) ? (Obj) a[a.length - 1] : null;
    if (options == null && method.contains(OPTIONS) && a[a.length - 1] instanceof Obj o && vm.isInstance(o, OPTIONS)) options = o;
    switch (name) {
      case "setDefaultConfig" -> { return null; }
      case "decodeByteArray" -> {
        byte[] bytes = (byte[]) a[0];
        int at = (int) a[1], length = (int) a[2];
        if ((at | length) < 0 || bytes.length < at + length) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException());
        return decode(vm, new java.io.ByteArrayInputStream(bytes, at, length), options, DENSITY, null);
      }
      case "decodeStream" -> {
        Obj out = decode(vm, a[0] == null ? null : stream(vm, a[0]), options, 0, null);
        if (a.length == 3) padding(a[1], out);
        return out;
      }
      case "decodeFile" -> {
        Object stream;
        try { stream = Gfx.make(vm, "Ljava/io/FileInputStream;", "(Ljava/lang/String;)V", a[0]); }
        catch (Vm.Thrown missing) { return null; } // BitmapFactory logs and answers null for an unreadable file
        try (InputStream in = stream(vm, stream)) { return decode(vm, in, options, 0, null); }
        catch (IOException e) { return null; }
      }
      case "decodeFileDescriptor" -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException());
        Object stream = Gfx.make(vm, "Ljava/io/FileInputStream;", "(Ljava/io/FileDescriptor;)V", a[0]);
        Obj out = decode(vm, stream(vm, stream), options, 0, null);
        if (a.length == 3) padding(a[1], out);
        return out;
      }
      case "decodeResource", "decodeResourceStream" -> {
        if (name.equals("decodeResourceStream")) return decode(vm, stream(vm, a[2]), options, 0, null);
        Resources.Value value = vm.resources.resolve((int) a[1], 0);
        if (value == null || value.type() != 3) return null;
        String path = vm.resources.string(value.data());
        InputStream in = path.endsWith(".xml") ? null : vm.resources.content(value.data());
        return decode(vm, in, options, vm.resources.density((int) a[1]), null);
      }
      default -> throw new UnsupportedOperationException("Landroid/graphics/BitmapFactory;." + method);
    }
  }

  private static void padding(Object rect, Obj bitmap) {
    if (rect == null) return;
    Patch patch = bitmap != null && bitmap.data instanceof Pixels p ? p.patch : null;
    if (patch == null) Geometry.set((Obj) rect, -1, -1, -1, -1);
    else Geometry.set((Obj) rect, patch.pad[0], patch.pad[1], patch.pad[2], patch.pad[3]);
  }

  /** Decode as BitmapFactory: a density to scale from, an integer reduction, and the results in the options. */
  private static Obj decode(Vm vm, InputStream in, Obj options, int resourceDensity, Rectangle region) {
    return decode(vm, in, options, resourceDensity, region, false);
  }

  /** With whole patches, a nine-patch for a lower density keeps its pixels: it is enlarged when it is drawn. */
  private static Obj decode(Vm vm, InputStream in, Obj options, int resourceDensity, Rectangle region, boolean wholePatches) {
    if (options != null) {
      Beans.set(options, "outWidth", -1);
      Beans.set(options, "outHeight", -1);
      Beans.set(options, "outMimeType", null);
    }
    if (in == null) return null;
    try {
      if (options != null && (int) option(options, "inJustDecodeBounds", 0) != 0) {
        Images.Info info = Images.info(in);
        if (info != null) describe(vm, options, info, info.width(), info.height());
        return null;
      }
      Images.Decoded image = Images.decode(in.readAllBytes());
      if (image == null) return null;
      Pixels p = image.pixels();
      int sample = Math.max(1, (int) option(options, "inSampleSize", 1));
      if (sample > 1) p = average(p, sample, sample);
      int from = (int) option(options, "inDensity", 0), to = (int) option(options, "inTargetDensity", 0);
      if (from == 0 && resourceDensity > 0) from = resourceDensity;
      if (to == 0 && resourceDensity > 0) to = Resources.units().dpi();
      if (options != null && resourceDensity > 0) {
        Beans.set(options, "inDensity", from);
        Beans.set(options, "inTargetDensity", to);
      }
      if (from > 0) p.density = from;
      if (from > 0 && to > 0 && from != to && (int) option(options, "inScaled", 1) != 0 && !(wholePatches && p.patch != null && to > from)) {
        float k = (float) to / from;
        Patch patch = p.patch;
        p = scaled(p, Math.max(1, (int) (p.getWidth() * k + .5f)), Math.max(1, (int) (p.getHeight() * k + .5f)), true);
        if (patch != null) p.patch = patch.scaled(k);
        p.density = to;
      }
      if (resourceDensity < 0) p.density = 0; // drawable-nodpi
      p.decodedSpace(option(options, "inPreferredColorSpace", null));
      String config = option(options, "inPreferredConfig", null) instanceof Obj c ? (String) c.data : "ARGB_8888";
      if (config.equals("RGB_565") && !p.alpha || config.equals("RGBA_F16") || config.equals("HARDWARE")) p = convert(p, config, false);
      p.mutable = (int) option(options, "inMutable", 0) != 0;
      p.premultiplied = (int) option(options, "inPremultiplied", 1) != 0;
      if (options != null) {
        describe(vm, options, new Images.Info(image.mime(), p.getWidth(), p.getHeight()), p.getWidth(), p.getHeight());
        Beans.set(options, "outColorSpace", Tones.space(vm, p.spaceId()));
        Beans.set(options, "outConfig", vm.framework.graphics.constant(CONFIG, p.config));
      }
      if (option(options, "inBitmap", null) instanceof Obj reuse) {
        if (!(reuse.data instanceof Pixels old) || !old.mutable) throw illegal("Problem decoding into existing bitmap");
        if ((long) old.getWidth() * old.getHeight() * bytes(old.config) < (long) p.getWidth() * p.getHeight() * bytes(p.config))
          throw illegal("Problem decoding into existing bitmap");
        p.mutable = true;
        p.generation = old.generation + 1;
        reuse.data = p;
        return reuse;
      }
      return peer(vm, p);
    } catch (IOException | Images.Bad e) {
      return null; // an unreadable image decodes to null, with the options left at -1
    }
  }

  /** An image file of the package, scaled to the display. Null when it is not one. */
  static Obj resource(Vm vm, byte[] bytes, int density) {
    return decode(vm, new java.io.ByteArrayInputStream(bytes), null, density, null, vm.framework.targetSdk() >= 28);
  }

  private static void describe(Vm vm, Obj options, Images.Info info, int w, int h) {
    int sample = Math.max(1, (int) option(options, "inSampleSize", 1));
    if ((int) option(options, "inJustDecodeBounds", 0) != 0 && sample > 1) { w = Math.max(1, w / sample); h = Math.max(1, h / sample); }
    Beans.set(options, "outWidth", w);
    Beans.set(options, "outHeight", h);
    Beans.set(options, "outMimeType", info.mime());
    Beans.set(options, "outConfig", vm.framework.graphics.constant(CONFIG, "ARGB_8888"));
    Beans.set(options, "outColorSpace", Tones.space(vm, 0));
  }

  private static Object regions(Vm vm, Obj self, String name, String method, Object[] a) {
    if (name.equals("newInstance")) {
      byte[] bytes;
      try {
        if (a[0] instanceof byte[] b) bytes = Arrays.copyOfRange(b, (int) a[1], (int) a[1] + (int) a[2]);
        else if (a[0] instanceof String path) try (InputStream in = stream(vm, Gfx.make(vm, "Ljava/io/FileInputStream;", "(Ljava/lang/String;)V", path))) { bytes = in.readAllBytes(); }
        else bytes = stream(vm, a[0]).readAllBytes();
        Images.Decoded image = Images.decode(bytes);
        if (image == null) throw new IOException("Image format not supported");
        Obj made = vm.allocate("Landroid/graphics/BitmapRegionDecoder;");
        made.data = image.pixels();
        return made;
      } catch (IOException | Images.Bad e) { throw new Vm.Thrown(new IOException("Image format not supported")); }
    }
    if (name.equals("isRecycled")) return self.data == null ? 1 : 0;
    if (name.equals("recycle")) { self.data = null; return null; }
    if (!(self.data instanceof Pixels p)) throw new Vm.Thrown(new IllegalStateException(name + " called on recycled region decoder"));
    switch (name) {
      case "getWidth" -> { return p.getWidth(); }
      case "getHeight" -> { return p.getHeight(); }
      case "decodeRegion" -> {
        Rectangle r = Geometry.bounds((Obj) a[0]).getBounds(), whole = new Rectangle(0, 0, p.getWidth(), p.getHeight());
        if (!r.intersects(whole)) throw illegal("rectangle is outside the image");
        Pixels out = new Pixels(r.width, r.height);
        Rectangle in = r.intersection(whole);
        int[] from = pixels(p), to = pixels(out);
        for (int y = in.y; y < in.y + in.height; y++)
          System.arraycopy(from, y * p.getWidth() + in.x, to, (y - r.y) * r.width + in.x - r.x, in.width);
        Obj options = (Obj) a[1];
        int sample = Math.max(1, (int) option(options, "inSampleSize", 1));
        if (sample > 1) out = average(out, sample, sample);
        out.alpha = p.alpha;
        out.mutable = (int) option(options, "inMutable", 0) != 0;
        return peer(vm, out);
      }
      default -> throw new UnsupportedOperationException("Landroid/graphics/BitmapRegionDecoder;." + method);
    }
  }

  // ---- nine patches ----

  /** The stretchable spans of an image, from the npTc chunk aapt compiles a .9.png into. */
  record Patch(int[] x, int[] y, int[] pad, int[] colors) {
    /** From a serialized Res_png_9patch, in either byte order. Null when it is not one. */
    static Patch of(byte[] chunk) {
      if (chunk == null || chunk.length < 32) return null;
      // PNG stores it big-endian. Bitmap.getNinePatchChunk answers the device's order.
      for (ByteOrder order : new ByteOrder[]{ByteOrder.LITTLE_ENDIAN, ByteOrder.BIG_ENDIAN}) {
        ByteBuffer b = ByteBuffer.wrap(chunk).order(order);
        int nx = chunk[1] & 255, ny = chunk[2] & 255, nc = chunk[3] & 255;
        if (nx < 2 || ny < 2 || (nx & 1) != 0 || (ny & 1) != 0 || chunk.length < 32 + 4 * (nx + ny + nc)) return null;
        int[] pad = {b.getInt(12), b.getInt(16), b.getInt(20), b.getInt(24)}, x = new int[nx], y = new int[ny], colors = new int[nc];
        b.position(32);
        b.asIntBuffer().get(x).get(y).get(colors);
        boolean sane = true;
        for (int i = 1; i < nx; i++) sane &= x[i] >= x[i - 1];
        for (int i = 1; i < ny; i++) sane &= y[i] >= y[i - 1];
        if (sane && x[nx - 1] >= 0 && x[nx - 1] < 65536 && y[ny - 1] >= 0 && y[ny - 1] < 65536)
          return new Patch(x, y, new int[]{pad[0], pad[2], pad[1], pad[3]}, colors);
      }
      return null;
    }

    byte[] chunk() {
      ByteBuffer b = ByteBuffer.allocate(32 + 4 * (x.length + y.length + colors.length)).order(ByteOrder.LITTLE_ENDIAN);
      b.put((byte) 1).put((byte) x.length).put((byte) y.length).put((byte) colors.length).putInt(32).putInt(32 + 4 * x.length);
      b.putInt(pad[0]).putInt(pad[2]).putInt(pad[1]).putInt(pad[3]).putInt(32 + 4 * (x.length + y.length));
      for (int[] list : new int[][]{x, y, colors}) for (int v : list) b.putInt(v);
      return b.array();
    }

    Patch scaled(float k) {
      int[] sx = new int[x.length], sy = new int[y.length], sp = new int[4];
      for (int i = 0; i < sx.length; i++) { sx[i] = (int) (x[i] * k + .5f); if (i > 0 && sx[i] <= sx[i - 1]) sx[i] = sx[i - 1] + (x[i] > x[i - 1] ? 1 : 0); }
      for (int i = 0; i < sy.length; i++) { sy[i] = (int) (y[i] * k + .5f); if (i > 0 && sy[i] <= sy[i - 1]) sy[i] = sy[i - 1] + (y[i] > y[i - 1] ? 1 : 0); }
      for (int i = 0; i < 4; i++) sp[i] = (int) (pad[i] * k + .5f);
      return new Patch(sx, sy, sp, colors);
    }

    /** Edges of the cells in the source, and where they land when the destination is this long. */
    private static double[][] cells(int[] divs, int size, double length, double unit) {
      int n = divs.length + 2;
      double[] from = new double[n], to = new double[n];
      for (int i = 0; i < divs.length; i++) from[i + 1] = Math.min(divs[i], size);
      from[n - 1] = size;
      double fixed = 0, stretch = 0;
      for (int i = 0; i + 1 < n; i++) if ((i & 1) == 0) fixed += (from[i + 1] - from[i]) * unit; else stretch += from[i + 1] - from[i];
      double squeeze = fixed > length ? length / fixed : 1, room = Math.max(0, length - fixed);
      for (int i = 0; i + 1 < n; i++)
        to[i + 1] = to[i] + ((i & 1) == 0 ? (from[i + 1] - from[i]) * unit * squeeze : stretch == 0 ? 0 : room * (from[i + 1] - from[i]) / stretch);
      return new double[][]{from, to};
    }
  }

  static void patch(GuestCanvas canvas, BufferedImage image, Patch patch, Rectangle2D into, GuestCanvas.Ink ink) {
    patch(canvas, image, patch, into, ink, density(image) > 0 && canvas.density() > 0 ? (double) canvas.density() / density(image) : 1);
  }

  /** The unit is how large a pixel of the parts that do not stretch becomes. */
  static void patch(GuestCanvas canvas, BufferedImage image, Patch patch, Rectangle2D into, GuestCanvas.Ink ink, double unit) {
    double[][] x = Patch.cells(patch.x, image.getWidth(), into.getWidth(), unit), y = Patch.cells(patch.y, image.getHeight(), into.getHeight(), unit);
    for (int j = 0; j + 1 < y[0].length; j++) for (int i = 0; i + 1 < x[0].length; i++) {
      double w = x[0][i + 1] - x[0][i], h = y[0][j + 1] - y[0][j], dw = x[1][i + 1] - x[1][i], dh = y[1][j + 1] - y[1][j];
      if (w <= 0 || h <= 0 || dw <= 0 || dh <= 0) continue;
      canvas.image(crop(image, (int) x[0][i], (int) y[0][j], (int) w, (int) h), new Rectangle(0, 0, (int) w, (int) h),
          new Rectangle2D.Double(into.getX() + x[1][i], into.getY() + y[1][j], dw, dh), ink);
    }
  }

  private record Nine(Obj bitmap, Patch patch, String source) {}

  private static Object patch(Vm vm, Obj self, String name, String method, Object[] a) {
    if (name.equals("isNinePatchChunk")) return Patch.of((byte[]) a[0]) == null ? 0 : 1;
    if (name.equals("<init>")) {
      if (a[0] instanceof Obj from && from.data instanceof Nine n) { self.data = n; return null; }
      Patch patch = Patch.of((byte[]) a[1]);
      if (patch == null) throw new Vm.Thrown(new RuntimeException("Error: ninepatch"));
      self.data = new Nine((Obj) a[0], patch, a.length > 2 ? (String) a[2] : null);
      return null;
    }
    Nine n = (Nine) self.data;
    switch (name) {
      case "getWidth" -> { return image(n.bitmap).getWidth(); }
      case "getHeight" -> { return image(n.bitmap).getHeight(); }
      case "getDensity" -> { return density(image(n.bitmap)); }
      case "getName" -> { return n.source; }
      case "getBitmap" -> { return n.bitmap; }
      case "hasAlpha" -> { return image(n.bitmap) instanceof Pixels p && p.alpha ? 1 : 0; }
      case "getPaint" -> { return self.fields == null ? null : self.fields.get("paint"); }
      case "setPaint" -> Beans.set(self, "paint", a[0]);
      case "draw" -> {
        Object paint = a.length > 2 ? a[2] : self.fields == null ? null : self.fields.get("paint");
        patch((GuestCanvas) data(a[0]), image(n.bitmap), n.patch, Geometry.bounds((Obj) a[1]), paint == null ? null : GuestCanvas.ink(paint));
      }
      default -> throw new UnsupportedOperationException("Landroid/graphics/NinePatch;." + method);
    }
    return null;
  }

  static Patch patch(Obj nine) { return ((Nine) nine.data).patch; }

  static void patch(GuestCanvas canvas, Obj nine, Rectangle2D into, GuestCanvas.Ink ink) {
    Nine n = (Nine) nine.data;
    patch(canvas, image(n.bitmap), n.patch, into, ink);
  }
}
