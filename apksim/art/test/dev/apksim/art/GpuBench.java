package dev.apksim.art;

import java.awt.Font;
import java.awt.Rectangle;
import java.awt.font.FontRenderContext;
import java.awt.geom.AffineTransform;
import java.awt.geom.RoundRectangle2D;
import java.awt.image.BufferedImage;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.function.Consumer;
import java.util.function.Supplier;

/** Frame times of the software canvas and Metal, one frame each in turn. Run by hand. Arguments: SECONDS for each scene, then APKs. */
public final class GpuBench {
  private static final int W = 822, H = 1782;
  private static final java.lang.management.ThreadMXBean CPU = java.lang.management.ManagementFactory.getThreadMXBean();
  private static double seconds;

  private static void compare(String name, Supplier<BufferedImage> frame) {
    double[][] times = {new double[20_000], new double[20_000]};
    double[] first = new double[2], busy = new double[2];
    BufferedImage[] last = new BufferedImage[2];
    Gpu.Renderer[] how = {Gpu.Renderer.SOFTWARE, Gpu.Renderer.METAL};
    long until = System.nanoTime() + (long) (seconds * 1e9);
    int n = 0;
    Gpu.choose(Gpu.Renderer.METAL);
    Gpu gpu = Gpu.get();
    if (gpu == null) throw new IllegalStateException("no Metal: " + Gpu.status());
    while (n < 12 || System.nanoTime() < until && n < 20_000) {
      for (int k = 0; k < 2; k++) {
        Gpu.renderer(how[k]);
        long start = System.nanoTime(), mine = CPU.getCurrentThreadCpuTime();
        if (last[k] != null) Scratch.done(last[k]);
        last[k] = frame.get();
        times[k][n] = (System.nanoTime() - start) / 1e6;
        if (n >= 5) busy[k] += (CPU.getCurrentThreadCpuTime() - mine) / 1e6;
        if (n == 0) first[k] = times[k][0];
      }
      n++;
    }
    int from = n / 3; // the JIT compiler has seen the scene by then
    double[] cpu = Arrays.copyOfRange(times[0], from, n), metal = Arrays.copyOfRange(times[1], from, n);
    Arrays.sort(cpu);
    Arrays.sort(metal);
    int[] a = Bitmaps.pixels(last[0]), b = Bitmaps.pixels(last[1]);
    int over = 0;
    for (int i = 0; i < a.length; i++) for (int s = 0; s < 32; s += 8) if (Math.abs((a[i] >>> s & 255) - (b[i] >>> s & 255)) > 3) { over++; break; }
    System.out.printf("%-22s cpu: median %7.2f min %7.2f thread %7.2f first %6.1f | metal: median %7.2f min %7.2f thread %7.2f gpu %5.2f first %6.1f | differ %.3f%% %s%n", name,
        cpu[cpu.length / 2], cpu[0], busy[0] / (n - 5), first[0], metal[metal.length / 2], metal[0], busy[1] / (n - 5), gpu.gpuMillis / Math.max(1, gpu.frames), first[1], 100. * over / a.length,
        Gpu.status().replaceAll(".*(draws=\\d+ cpuSources=\\d+ pipelines=\\d+ compileMs=[0-9.]+).*(memoryKb=\\d+).*", "$1 $2") + " frames=" + n);
  }

  private static Supplier<BufferedImage> scene(Consumer<GuestCanvas> draw) {
    return () -> {
      BufferedImage image = Scratch.image(W, H);
      GuestCanvas.window(image, c -> {
        c.draw(new Rectangle(0, 0, W, H), new GuestCanvas.Ink(0xffffffff));
        draw.accept(c);
      });
      return image;
    };
  }

  private static GuestCanvas.Ink ink(Shading s) {
    GuestCanvas.Ink ink = new GuestCanvas.Ink(0xff000000);
    ink.shader = new Vm.Obj("Landroid/graphics/Shader;");
    ink.shader.data = s;
    return ink;
  }

  private static void list(GuestCanvas c, int scroll) {
    var glyphs = new java.awt.font.GlyphVector[2];
    for (int i = 0; i < 2; i++) glyphs[i] = LINES[i];
    for (int y = -(scroll % 150); y < H; y += 150) {
      RoundRectangle2D card = new RoundRectangle2D.Double(20, y, W - 40, 130, 32, 32);
      c.shadow(card, 6, 0xff000000, 0xff000000, 1);
      c.draw(card, new GuestCanvas.Ink(0xfff4eff8));
      c.image(PICTURE, new Rectangle(0, 0, 96, 96), new Rectangle(40, y + 17, 96, 96), new GuestCanvas.Ink(0xff000000));
      for (int i = 0; i < 2; i++) c.glyphs(glyphs[i], AffineTransform.getTranslateInstance(160, y + 50 + 40 * i), new GuestCanvas.Ink(0xff202030));
    }
  }
  private static final java.awt.font.GlyphVector[] LINES = {line("A title of some length", 28), line("and a second line with more words in it", 22)};
  private static java.awt.font.GlyphVector line(String s, int size) { return new Font(Font.SANS_SERIF, Font.PLAIN, size).createGlyphVector(new FontRenderContext(null, true, true), s); }
  private static final BufferedImage PICTURE = picture(96, 96);
  private static BufferedImage picture(int w, int h) {
    Bitmaps.Pixels p = (Bitmaps.Pixels) GuestCanvas.buffer(w, h);
    int[] to = Bitmaps.pixels(p);
    for (int i = 0; i < to.length; i++) to[i] = 0xff000000 | i * 2654435 & 0xffffff;
    p.mutable = false;
    return p;
  }

  private static int frame;

  public static void main(String[] args) throws Exception {
    seconds = Double.parseDouble(args[0]);
    compare("solid rectangles", scene(c -> { for (int i = 0; i < 40; i++) c.draw(new Rectangle(i * 15, i * 40, 400, 300), new GuestCanvas.Ink(0x60000000 | i * 654321)); }));
    compare("scrolling list", scene(c -> list(c, frame++ / 2 * 7)));
    compare("list in a faded layer", scene(c -> { c.saveLayer(null, new GuestCanvas.Ink(0xc0000000), null); list(c, 0); c.restore(); }));
    BufferedImage photo = picture(1200, 1600);
    compare("scaled photo", scene(c -> { GuestCanvas.Ink ink = new GuestCanvas.Ink(0xff000000); c.image(photo, new Rectangle(0, 0, 1200, 1600), new java.awt.geom.Rectangle2D.Double(0, 0, W, 1096.5), ink); }));
    int[] colors = {0xffff4080, 0xff4080ff, 0xff20c080};
    compare("full-screen gradient", scene(c -> c.draw(new Rectangle(0, 0, W, H), ink(Shading.radial(400, 900, 900, colors, null, "CLAMP")))));
    Vm vm = new Vm(java.util.List.of(), "gpu");
    Vm.Obj tile = new Vm.Obj("Landroid/graphics/Shader$TileMode;");
    tile.data = "CLAMP";
    int r = Float.floatToRawIntBits(24);
    Effects.Effect blur = Effects.effect((Vm.Obj) Effects.invoke(vm, null, "createBlurEffect", "createBlurEffect", new Object[]{r, r, tile}));
    compare("blurred list", scene(c -> { c.saveLayer(null, null, blur); list(c, 0); c.restore(); }));
    Shader plasma = new Shader("""
        uniform float2 size; uniform float time;
        half4 main(float2 p) {
          float2 uv = p / size * 6.0;
          float v = 0;
          for (int i = 1; i < 6; i++) { v += sin(uv.x * float(i) + time) * cos(uv.y * float(i) - time); uv = uv.yx + 0.3 * v; }
          return half4(0.5 + 0.5 * sin(v), 0.5 + 0.5 * cos(v * 1.3), 0.5 + 0.5 * sin(v + time), 1);
        }""");
    plasma.uniform("size", W, H);
    compare("full-screen AGSL", scene(c -> { plasma.uniform("time", frame++ / 2 / 60f); c.draw(new Rectangle(0, 0, W, H), ink(plasma)); }));
    for (int i = 1; i < args.length; i++) {
      Path file = Path.of(args[i]);
      var apk = Apk.read(file);
      var manifest = apk.manifest();
      Vm app = new Vm(apk.files(), manifest.packageName());
      app.resources.configure(file, "en-US");
      Framework fw = app.framework;
      fw.manifest = manifest;
      fw.application(manifest.application());
      fw.launch(manifest.activity(null));
      for (long end = System.nanoTime() + 1_500_000_000L; System.nanoTime() < end;) { app.threads.checkFailure(); if (fw.nextDelay() <= 0) fw.tick(); else Thread.sleep(1); }
      compare(file.getFileName().toString().replace(".apk", ""), fw::render);
    }
    System.exit(0);
  }
}
