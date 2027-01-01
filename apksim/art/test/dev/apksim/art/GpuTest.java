package dev.apksim.art;

import java.awt.Font;
import java.awt.Rectangle;
import java.awt.font.FontRenderContext;
import java.awt.geom.AffineTransform;
import java.awt.geom.Ellipse2D;
import java.awt.geom.Path2D;
import java.awt.geom.Rectangle2D;
import java.awt.geom.RoundRectangle2D;
import java.awt.image.BufferedImage;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.function.Consumer;

/**
 * The same drawing in software and on Metal, pixel by pixel. Software is the reference. Also what happens when the GPU
 * refuses: every step may fail, and the picture has to come out all the same. Without Metal only that part runs.
 */
public final class GpuTest {
  private static final int W = 320, H = 240;
  private static boolean strict = true;

  private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

  private static int[] picture(Gpu.Renderer how, Consumer<GuestCanvas> scene) {
    Gpu.choose(how);
    BufferedImage image = GuestCanvas.buffer(W, H);
    GuestCanvas.window(image, c -> {
      c.draw(new Rectangle(0, 0, W, H), new GuestCanvas.Ink(0xffe8e0f0));
      scene.accept(c);
    });
    return Bitmaps.pixels(image).clone();
  }

  private record Difference(int most, int over, double mean) {}

  private static Difference difference(int[] a, int[] b, int allowed) {
    int most = 0, over = 0;
    long sum = 0;
    for (int i = 0; i < a.length; i++) {
      int d = 0;
      for (int s = 0; s < 32; s += 8) d = Math.max(d, Math.abs((a[i] >>> s & 255) - (b[i] >>> s & 255)));
      most = Math.max(most, d);
      if (d > allowed) over++;
      sum += d;
    }
    return new Difference(most, over, sum / (double) a.length);
  }

  private static final Vm.Obj SHADER = new Vm.Obj("Landroid/graphics/Shader;");
  private static GuestCanvas.Ink ink(Shading s) {
    GuestCanvas.Ink ink = new GuestCanvas.Ink(0xff000000);
    ink.shader = new Vm.Obj(SHADER.type);
    ink.shader.data = s;
    return ink;
  }
  private static GuestCanvas.Ink filtered(GuestCanvas.Ink ink, Blend.Tone tone) {
    ink.colorFilter = new Vm.Obj("Landroid/graphics/ColorFilter;");
    ink.colorFilter.data = tone;
    return ink;
  }
  private static GuestCanvas.Ink mode(GuestCanvas.Ink ink, Blend mode) {
    ink.xfer = new Vm.Obj("Landroid/graphics/PorterDuffXfermode;");
    ink.xfer.data = mode;
    return ink;
  }

  /** Noise with transparent and half transparent parts. */
  private static BufferedImage bitmap(int w, int h, boolean mutable) {
    Bitmaps.Pixels p = (Bitmaps.Pixels) GuestCanvas.buffer(w, h);
    java.util.Random r = new java.util.Random(7);
    int[] to = Bitmaps.pixels(p);
    for (int i = 0; i < to.length; i++) to[i] = Blend.premultiply(r.nextInt(3) == 0 ? r.nextInt() : r.nextInt() | 0xff000000);
    p.mutable = mutable;
    return p;
  }

  private static final int[] RAINBOW = {0xffff0000, 0x80ffff00, 0xff00ff00, 0x2000ffff, 0xff0000ff};
  private static final float[] STOPS = {0, .2f, .2f, .7f, 1};

  private static Map<String, Consumer<GuestCanvas>> scenes() {
    Map<String, Consumer<GuestCanvas>> all = new LinkedHashMap<>();
    all.put("solid", c -> {
      c.draw(new Rectangle(10, 10, 100, 50), new GuestCanvas.Ink(0xff3060a0));
      c.draw(new Rectangle(50, 30, 100, 50), new GuestCanvas.Ink(0x80f06020));
      c.draw(new Rectangle2D.Double(20.25, 90.5, 100.3, 40.7), new GuestCanvas.Ink(0xc0209040));
      c.draw(new Ellipse2D.Double(150, 20, 140, 90), new GuestCanvas.Ink(0xffd02050));
      c.draw(new RoundRectangle2D.Double(160, 120, 130, 80, 40, 40), new GuestCanvas.Ink(0x9010a0f0));
      GuestCanvas.Ink line = new GuestCanvas.Ink(0xff202020);
      line.style = 1;
      line.width = 3.5f;
      c.draw(new Ellipse2D.Double(30, 140, 90, 70), line);
    });
    all.put("clips", c -> {
      c.save();
      c.clip(new Ellipse2D.Double(20, 20, 200, 160), "INTERSECT");
      c.clip(new Ellipse2D.Double(90, 60, 60, 60), "DIFFERENCE");
      c.draw(new Rectangle(0, 0, W, H), new GuestCanvas.Ink(0xff207040));
      c.draw(new Rectangle(40, 90, 200, 30), new GuestCanvas.Ink(0x80ffffff));
      c.restore();
      c.draw(new Rectangle(280, 200, 100, 100), new GuestCanvas.Ink(0xff000000));
    });
    all.put("text", c -> {
      var glyphs = new Font(Font.SANS_SERIF, Font.PLAIN, 24).createGlyphVector(new FontRenderContext(null, true, true), "Metal draws 123 text");
      c.glyphs(glyphs, AffineTransform.getTranslateInstance(12.3, 60.6), new GuestCanvas.Ink(0xff202040));
      c.save();
      c.concat(AffineTransform.getRotateInstance(.3, 100, 100));
      c.glyphs(glyphs, AffineTransform.getTranslateInstance(20, 120), new GuestCanvas.Ink(0xa0a02040));
      c.restore();
    });
    all.put("images", c -> {
      BufferedImage fixed = bitmap(40, 30, false), changing = bitmap(25, 25, true);
      Rectangle a = new Rectangle(0, 0, 40, 30), b = new Rectangle(0, 0, 25, 25);
      c.image(fixed, a, new Rectangle(10, 10, 40, 30), null);
      c.image(fixed, a, new Rectangle2D.Double(60.4, 10.7, 120, 90), new GuestCanvas.Ink(0xff000000));
      c.image(changing, new Rectangle(5, 5, 10, 12), new Rectangle(200, 10, 100, 110), new GuestCanvas.Ink(0x90000000));
      GuestCanvas.Ink rough = new GuestCanvas.Ink(0xff000000);
      rough.flag(GuestCanvas.Ink.FILTER, 0);
      c.save();
      c.concat(AffineTransform.getRotateInstance(-.4, 80, 180));
      c.image(changing, b, new Rectangle(40, 140, 90, 80), rough);
      c.restore();
      c.image(fixed, a, new Rectangle(180, 140, 80, 60), filtered(new GuestCanvas.Ink(0xff000000), new Blend.Tint(0xc04080ff, Blend.SRC_ATOP)));
    });
    for (String tile : new String[]{"CLAMP", "REPEAT", "MIRROR", "DECAL"}) all.put("tiles " + tile, c -> {
      Shading.Image s = new Shading.Image(bitmap(23, 17, tile.equals("CLAMP")), tile, tile.equals("MIRROR") ? "REPEAT" : tile);
      Mat m = new Mat(AffineTransform.getTranslateInstance(80, 70));
      m.pre(AffineTransform.getRotateInstance(.2));
      m.pre(AffineTransform.getScaleInstance(2.3, 3.1));
      s.local(m);
      c.draw(new Rectangle(10, 10, 290, 210), ink(s));
    });
    for (String tile : new String[]{"CLAMP", "REPEAT", "MIRROR", "DECAL"}) all.put("gradients " + tile, c -> {
      c.draw(new Rectangle(0, 0, 150, 110), ink(Shading.linear(20, 10, 90, 70, RAINBOW, STOPS, tile)));
      c.draw(new Ellipse2D.Double(160, 0, 150, 110), ink(Shading.radial(230, 60, 40, RAINBOW, null, tile)));
      c.draw(new Rectangle(0, 120, 150, 110), ink(Shading.sweep(75, 175, RAINBOW, STOPS)));
      GuestCanvas.Ink two = ink(new Shading.Gradient(3, new double[]{210, 170, 5, 240, 180, 45}, RAINBOW, STOPS, tile));
      two.color = 0xa0000000;
      c.draw(new Rectangle(160, 120, 150, 110), two);
    });
    all.put("modes", c -> {
      Blend[] modes = Blend.values();
      for (int i = 0; i < modes.length; i++) {
        int x = 4 + i % 6 * 52, y = 4 + i / 6 * 46;
        c.saveLayer(new Rectangle(x, y, 48, 42), null, null);
        c.draw(new Rectangle(x, y, 48, 42), ink(Shading.linear(x, y, x + 48, y, new int[]{0xffc02080, 0x2020c040, 0xff2040f0}, null, "CLAMP")));
        c.draw(new Ellipse2D.Double(x + 4, y + 4, 40, 34), mode(ink(Shading.linear(x, y, x, y + 42, new int[]{0x10ffffff, 0xfff0a010, 0x80104060}, null, "CLAMP")), modes[i]));
        c.restore();
      }
    });
    all.put("filters", c -> {
      Shading paint = Shading.linear(0, 0, W, H, RAINBOW, null, "CLAMP");
      c.draw(new Rectangle(0, 0, 150, H), filtered(ink(paint), new Blend.Matrix(new float[]{.3f, .6f, .1f, 0, 10, .2f, .7f, .1f, 0, 0, 0, .5f, .5f, 0, -20, 0, 0, 0, .8f, 30})));
      c.draw(new Rectangle(160, 0, 150, H), filtered(ink(paint), new Blend.Tint(0x8030a0ff, Blend.OVERLAY)));
    });
    all.put("layers", c -> {
      c.saveLayer(null, new GuestCanvas.Ink(0x90000000), null);
      c.draw(new Rectangle(20, 20, 150, 150), new GuestCanvas.Ink(0xffff4020));
      c.saveLayer(new Rectangle(60, 60, 200, 100), filtered(new GuestCanvas.Ink(0xff000000), new Blend.Tint(0xff2060ff, Blend.SRC_IN)), null);
      c.draw(new Ellipse2D.Double(50, 50, 180, 120), new GuestCanvas.Ink(0xc0ffffff));
      c.restore();
      c.draw(new Rectangle(100, 150, 50, 50), new GuestCanvas.Ink(0xff20a020));
      c.restore();
      c.shadow(new RoundRectangle2D.Double(200, 160, 80, 50, 16, 16), 24, 0xff000000, 0xff000000, 1);
      c.draw(new RoundRectangle2D.Double(200, 160, 80, 50, 16, 16), new GuestCanvas.Ink(0xffffffff));
    });
    all.put("perspective", c -> {
      c.save();
      Mat m = new Mat();
      m.all(1, .1, 20, .05, 1, 10, .001, .0008, 1);
      c.concat(m);
      c.draw(new Rectangle(0, 0, 200, 160), ink(new Shading.Image(bitmap(32, 32, false), "REPEAT", "MIRROR")));
      c.restore();
    });
    all.put("composed", c -> {
      Shading image = new Shading.Image(bitmap(32, 32, false), "REPEAT", "REPEAT");
      image.local(new Mat(AffineTransform.getScaleInstance(3, 2)));
      c.draw(new Rectangle(0, 0, W, H), ink(new Shading.Compose(image, Shading.radial(160, 120, 120, RAINBOW, STOPS, "CLAMP"), Blend.SRC_IN)));
      // A paint that only the CPU knows.
      c.draw(new Ellipse2D.Double(60, 60, 200, 120), ink(new Shading() {
        @Override int at(double x, double y) { return Blend.premultiply((int) x << 24 | ((int) y & 255) << 8 | 0x40); }
      }));
    });
    all.put("host", c -> {
      c.save();
      c.clip(new Rectangle(20, 20, 150, 160), "INTERSECT"); // software clips the host's drawing without antialiasing
      c.host(g -> { g.setColor(new java.awt.Color(0x8020a0ff, true)); g.fillRect(30, 30, 160, 170); });
      c.restore();
    });
    return all;
  }

  private static final Map<String, String> PROGRAMS = new LinkedHashMap<>();
  static {
    PROGRAMS.put("waves", """
        uniform float2 size; uniform float time; layout(color) uniform half4 tint;
        half4 main(float2 p) {
          float2 uv = p / size;
          float v = 0;
          for (int i = 1; i < 5; i++) { v += sin(uv.x * float(i) * 6.0 + time) * cos(uv.y * float(i) * 4.0 - time) / float(i); }
          half3 c = mix(half3(uv.x, uv.y, 0.5 + 0.5 * sin(time)), tint.rgb, clamp(v * 0.5 + 0.5, 0.0, 1.0));
          return half4(c, 1) * smoothstep(0.0, 0.2, uv.x);
        }""");
    PROGRAMS.put("branches", """
        uniform float2 size; uniform float time; layout(color) uniform half4 tint;
        float hash(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43.5453); }
        half4 main(float2 p) {
          float2 cell = floor(p / 16.0);
          if (mod(cell.x + cell.y, 2.0) < 1.0) { return half4(0.2, 0.4, 0.6, 1); }
          float d = 0;
          int i = 0;
          while (d < 1.0 && i < 40) { d += 0.05 + 0.1 * fract(p.x * 0.01); i++; if (i == 17) break; }
          float h = hash(cell);
          return i > 9 ? half4(h, d * 0.5, 0, 1) * 0.5 : half4(tint.rgb * h, 1);
        }""");
    PROGRAMS.put("child", """
        uniform float2 size; uniform float time; layout(color) uniform half4 tint;
        uniform shader image;
        uniform shader back;
        half4 main(float2 p) {
          float2 q = p + 6.0 * sin(p.yx * 0.05 + time);
          half4 a = image.eval(q), b = back.eval(p);
          return a * 0.7 + b * (1.0 - a.a * 0.7);
        }""");
  }

  private static Shader program(String name) {
    Shader s = new Shader(PROGRAMS.get(name));
    s.uniform("size", W, H);
    s.uniform("time", 1.3f);
    s.uniform("tint", .9f, .3f, .2f, 1);
    if (name.equals("child")) {
      Shading image = new Shading.Image(bitmap(16, 16, false), "MIRROR", "REPEAT");
      image.local(new Mat(AffineTransform.getScaleInstance(7, 7)));
      s.child("image", image);
      s.child("back", Shading.linear(0, 0, W, 0, RAINBOW, null, "CLAMP"));
    }
    return s;
  }

  private static void compare(String name, Consumer<GuestCanvas> scene, int allowed, double share) {
    int[] want = picture(Gpu.Renderer.SOFTWARE, scene), got = picture(Gpu.Renderer.METAL, scene);
    check(Gpu.get() != null, name + ": Metal failed: " + Gpu.status());
    Difference d = difference(want, got, allowed);
    System.out.printf("%-20s most %3d, %6.3f%% over %d, mean %.4f%n", name, d.most, 100. * d.over / want.length, allowed, d.mean);
    if (Boolean.getBoolean("gpu.save")) save(name, want, got);
    if (d.over > share * want.length) { strict = false; System.out.println("  FAILED"); }
  }

  private static void save(String name, int[]... pictures) {
    BufferedImage out = new BufferedImage(W * pictures.length, H, BufferedImage.TYPE_INT_ARGB_PRE);
    for (int i = 0; i < pictures.length; i++) out.setRGB(0, 0, 1, 1, new int[1], 0, 1);
    for (int i = 0; i < pictures.length; i++) for (int y = 0; y < H; y++) System.arraycopy(pictures[i], y * W, Bitmaps.pixels(out), y * out.getWidth() + i * W, W);
    try { javax.imageio.ImageIO.write(out, "png", new java.io.File(System.getProperty("java.io.tmpdir"), "gpu-" + name.replace(' ', '-') + ".png")); }
    catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
  }

  /** Memory and no drawing: for what becomes of a frame, which needs no Metal. */
  private static final class Idle extends Gpu {
    String name() { return "idle"; }
    int compile(String source, boolean kernel, boolean fast) { return 1; }
    Memory allocate(int words) {
      return new Memory(1, words, java.nio.IntBuffer.allocate(words)) {
        void free() {}
        java.nio.ByteBuffer bytes() { throw new UnsupportedOperationException(); }
      };
    }
    double submit(int[] commands, int length) { return 0; }
    int alignment() { return 1; }
  }

  /** A hardware canvas whose Surface is released while it is locked: its frame ends with the unlock, or with the canvas. */
  private static void released() throws ReflectiveOperationException, InterruptedException {
    Vm vm = new Vm(java.util.List.of(), "gpu");
    Gpu.choose(Gpu.Renderer.METAL);
    Gpu idle = new Idle();
    for (var e : Map.of("looked", true, "found", idle).entrySet()) {
      var field = Gpu.class.getDeclaredField(e.getKey());
      field.setAccessible(true);
      field.set(null, e.getValue());
    }
    Vm.Obj texture = vm.construct(Textures.TYPE, "(Z)V", 0);
    vm.call(texture, "setDefaultBufferSize", "(II)V", 4, 3);
    locked(vm, texture, idle, true);
    check(idle.open == 0, "the unlock leaves the frame open");
    locked(vm, texture, idle, false);
    for (int i = 0; i < 100 && idle.open > 0; i++) { System.gc(); Thread.sleep(20); }
    check(idle.open == 0, "the frame of a canvas that is garbage stays open");
  }
  private static void locked(Vm vm, Vm.Obj texture, Gpu idle, boolean unlock) {
    Vm.Obj surface = vm.construct(GuestSurface.SURFACE, "(" + Textures.TYPE + ")V", texture);
    Object canvas = vm.call(surface, "lockHardwareCanvas", "()Landroid/graphics/Canvas;");
    vm.call(surface, "release", "()V");
    check(idle.open == 1, "the release ended the frame that is drawn");
    vm.call(canvas, "drawColor", "(I)V", -1);
    if (unlock) try {
      vm.call(surface, "unlockCanvasAndPost", "(Landroid/graphics/Canvas;)V", canvas);
      throw new AssertionError("a canvas was posted after the release");
    } catch (Vm.Thrown expected) {}
  }

  public static void main(String[] args) throws ReflectiveOperationException, InterruptedException {
    released();
    Consumer<GuestCanvas> some = scenes().get("layers");
    int[] plain = picture(Gpu.Renderer.SOFTWARE, some);
    for (String step : new String[]{"open", "memory", "compile", "submit"}) {
      System.setProperty("apksim.art.gpuFail", step);
      check(difference(plain, picture(Gpu.Renderer.METAL, some), 0).most == 0, "the picture after a failure in " + step);
      check(Gpu.get() == null && Gpu.status().startsWith("canvas=software") && Gpu.status().contains("reason="), step + ": " + Gpu.status());
      Shader s = program("waves");
      check(difference(picture(Gpu.Renderer.SOFTWARE, c -> c.draw(new Rectangle(0, 0, W, H), ink(s))),
          picture(Gpu.Renderer.AUTO, c -> c.draw(new Rectangle(0, 0, W, H), ink(program("waves")))), 0).most == 0, "AGSL after a failure in " + step);
    }
    System.clearProperty("apksim.art.gpuFail");
    String library = System.getProperty("apksim.art.metal");
    System.setProperty("apksim.art.metal", "/nowhere/libartmetal.dylib");
    check(difference(plain, picture(Gpu.Renderer.METAL, some), 0).most == 0 && Gpu.get() == null, "without the library");
    if (library == null) System.clearProperty("apksim.art.metal"); else System.setProperty("apksim.art.metal", library);

    Gpu.choose(Gpu.Renderer.METAL);
    if (Gpu.get() == null) {
      check(!Boolean.getBoolean("gpu.required"), "Metal is required here: " + Gpu.status());
      System.out.println("GpuTest OK (fallbacks only, no Metal here: " + Gpu.status() + ")");
      return;
    }
    for (var e : scenes().entrySet()) compare(e.getKey(), e.getValue(), 3, .001);
    for (String name : PROGRAMS.keySet()) {
      compare("agsl " + name, c -> c.draw(new Rectangle(0, 0, W, H), ink(program(name))), 3, .002);
      check(Gpu.status().contains("cpuSources=0 "), "AGSL " + name + " ran on the CPU: " + Gpu.status());
      // The software canvas gets the colors of a shader from the GPU too.
      int[] want = picture(Gpu.Renderer.SOFTWARE, c -> c.draw(new Rectangle(10, 10, 290, 200), ink(program(name))));
      int[] got = picture(Gpu.Renderer.AUTO, c -> c.draw(new Rectangle(10, 10, 290, 200), ink(program(name))));
      check(Gpu.status().contains("agsl=metal") && !Gpu.status().contains("draws=0 "), "AGSL in automatic mode: " + Gpu.status());
      check(difference(want, got, 3).over < want.length / 500, "AGSL " + name + " in automatic mode");
    }
    effects();
    Gpu.choose(Gpu.Renderer.METAL);
    // A window that is slow in software moves to the GPU, one that nobody sees does not.
    Gpu.choose(Gpu.Renderer.AUTO);
    for (int i = 0; i < 50; i++) Gpu.took(20);
    check(Gpu.canvas() == null, "unwatched frames moved to the GPU");
    Gpu.live = true;
    for (int i = 0; i < 50; i++) Gpu.took(i % 4 == 0 ? 20 : 2);
    check(Gpu.canvas() == null && Gpu.status().startsWith("canvas=software"), "a few slow frames moved the window to the GPU");
    for (int i = 0; i < 50; i++) Gpu.took(20);
    for (int i = 0; i < 1000 && Gpu.canvas() == null; i++) try { Thread.sleep(10); } catch (InterruptedException e) { throw new AssertionError(e); }
    check(Gpu.canvas() != null && Gpu.status().startsWith("canvas=metal"), "slow frames stayed in software");
    Gpu.live = false;
    Gpu.choose(Gpu.Renderer.METAL);
    // Memory comes back, and layers do not pile up in a long frame.
    for (int i = 0; i < 40; i++) picture(Gpu.Renderer.METAL, scenes().get("layers"));
    Gpu.choose(Gpu.Renderer.METAL);
    Consumer<GuestCanvas> deep = c -> { for (int i = 0; i < 600; i++) { c.saveLayer(null, null, null); c.draw(new Rectangle(i % 300, 0, 9, 200), new GuestCanvas.Ink(0x40000000 | i * 7919)); c.restore(); } };
    compare("many layers", deep, 3, .001);
    Gpu.idle();
    check(Gpu.status().contains("memoryKb=0"), "memory after idling: " + Gpu.status());
    check(strict, "pictures differ");
    System.out.println("GpuTest OK (" + Gpu.status() + ")");
  }

  private static void effects() {
    Vm vm = new Vm(java.util.List.of(), "gpu");
    java.util.function.BiFunction<String, Object[], Vm.Obj> make = (name, a) -> (Vm.Obj) Effects.invoke(vm, null, name, name, a);
    Vm.Obj blur = make.apply("createBlurEffect", new Object[]{bits(8), bits(14), tile("DECAL")});
    Vm.Obj offset = make.apply("createOffsetEffect", new Object[]{bits(12), bits(-7)});
    Vm.Obj filter = filtered(new GuestCanvas.Ink(0), new Blend.Matrix(new float[]{0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, .7f, 0})).colorFilter;
    Vm.Obj lens = new Vm.Obj(Shader.TYPE);
    Map<String, Vm.Obj> all = new LinkedHashMap<>();
    all.put("blur decal", blur);
    all.put("blur clamp", make.apply("createBlurEffect", new Object[]{bits(12), bits(5), tile("CLAMP")}));
    all.put("blur mirror", make.apply("createBlurEffect", new Object[]{bits(5), bits(9), tile("MIRROR")}));
    all.put("blur one way", make.apply("createBlurEffect", new Object[]{bits(0), bits(9), tile("DECAL")}));
    all.put("offset", offset);
    all.put("color filter", make.apply("createColorFilterEffect", new Object[]{filter}));
    all.put("blended", make.apply("createBlendModeEffect", new Object[]{blur, offset, screen()}));
    all.put("chained", make.apply("createChainEffect", new Object[]{blur, make.apply("createColorFilterEffect", new Object[]{filter})}));
    all.put("runtime shader", make.apply("createRuntimeShaderEffect", new Object[]{lens, "content"}));
    for (var e : all.entrySet()) {
      compare(e.getKey(), c -> {
        lens.data = new Shader("""
            uniform shader content;
            half4 main(float2 p) { return content.eval(p + 5.0 * sin(p.yx * 0.1)).bgra; }""");
        c.saveLayer(new Rectangle(40, 30, 200, 160), null, Effects.effect(e.getValue()));
        c.draw(new Rectangle(40, 30, 200, 160), ink(new Shading.Image(bitmap(20, 20, false), "REPEAT", "REPEAT")));
        c.draw(new Ellipse2D.Double(80, 60, 90, 70), new GuestCanvas.Ink(0xff102030));
        c.restore();
      }, 3, .001);
    }
  }
  private static int bits(float v) { return Float.floatToRawIntBits(v); }
  private static Vm.Obj screen() {
    Vm.Obj o = new Vm.Obj("Landroid/graphics/BlendMode;");
    o.data = "SCREEN";
    return o;
  }
  private static Vm.Obj tile(String name) {
    Vm.Obj o = new Vm.Obj("Landroid/graphics/Shader$TileMode;");
    o.data = name;
    return o;
  }
}
