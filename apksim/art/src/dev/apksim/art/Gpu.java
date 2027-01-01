package dev.apksim.art;

import java.awt.image.BufferedImage;
import java.nio.IntBuffer;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * The computer's GPU, for windows' canvases and AGSL: what GpuFrame needs of it. Metal implements this on Apple Silicon
 * Macs. Without one, or once it has failed, everything is drawn by the software canvas, which is also the reference
 * that GpuTest compares its pictures with.
 */
abstract class Gpu {
  /** What --renderer asked for. AUTO is decided by measurements: see {@link #canvas}. */
  enum Renderer { AUTO, METAL, SOFTWARE }

  /** The GPU could not do it. What it was drawing is drawn again in software. */
  static final class Failed extends RuntimeException {
    Failed(String why) { super(why); }
  }

  /** Memory that the GPU and the CPU share. */
  abstract static class Memory {
    final int id, words;
    final IntBuffer ints;
    Memory(int id, int words, IntBuffer ints) { this.id = id; this.words = words; this.ints = ints; }
    abstract void free();
    /** The same memory by bytes. */
    abstract java.nio.ByteBuffer bytes();
  }

  abstract String name();
  /** A pipeline's number for a fragment function "f" or a kernel "k". */
  abstract int compile(String source, boolean kernel, boolean fast);
  abstract Memory allocate(int words);
  /** Draws a command list (native/artmetal.m) and waits for it. Answers the GPU's milliseconds. */
  abstract double submit(int[] commands, int length);
  /** Words that a target's row is a multiple of. */
  abstract int alignment();

  // ---- which one ----

  private static volatile Renderer wanted = // until a launch chooses: software, so tests of the software canvas stay so
      Renderer.valueOf(System.getProperty("apksim.art.renderer", "SOFTWARE"));
  private static Gpu found;
  private static boolean looked;
  private static String why = "not asked for";

  static synchronized void choose(Renderer r) {
    wanted = r;
    looked = ready = false;
    slow = 0;
    found = null;
    why = "not asked for";
  }
  static Renderer chosen() { return wanted; }
  /** The same with the GPU and its pipelines as they are. */
  static void renderer(Renderer r) { wanted = r; }

  /** The GPU, or null. Looks for one the first time something is to be drawn with it. */
  static Gpu get() {
    if (wanted == Renderer.SOFTWARE) return null;
    synchronized (Gpu.class) {
      if (looked) return found;
      looked = true;
      try {
        found = (Gpu) Class.forName("dev.apksim.art.Metal").getDeclaredConstructor().newInstance();
        why = null;
        System.err.println("[apksim] art: drawing on " + found.name() + " (Metal)");
      } catch (ReflectiveOperationException | LinkageError e) {
        Throwable cause = e instanceof java.lang.reflect.InvocationTargetException && e.getCause() != null ? e.getCause() : e;
        why = cause instanceof ClassNotFoundException ? "built without a JDK 22 or newer" : String.valueOf(cause.getMessage());
        if (wanted == Renderer.METAL) System.err.println("[apksim] art: no Metal, drawing in software: " + why);
      }
      return found;
    }
  }

  /** The GPU for a window's canvas, or null to draw it in software. */
  static Gpu canvas() {
    if (wanted == Renderer.METAL) return get();
    return wanted == Renderer.AUTO && ready ? get() : null;
  }

  // In automatic mode a window starts in software: opening Metal and compiling the first programs would delay the first
  // frame, and most screens are drawn once and then stay. Once its frames are slow, Metal is made ready beside them.
  private static final double SLOW = 6; // milliseconds of a frame's 8.3 at 120 Hz
  private static final int OFTEN = 8;
  static volatile boolean live; // somebody watches the frames
  private static volatile boolean ready;
  private static int slow;

  /** How long a frame took in software. */
  static void took(double millis) {
    if (!live || ready || wanted != Renderer.AUTO) return;
    synchronized (Gpu.class) {
      slow = Math.max(0, slow + (millis > SLOW ? 1 : -1));
      if (slow < OFTEN || looked && found == null) return;
      slow = Integer.MIN_VALUE / 2; // once
    }
    Thread t = new Thread(() -> {
      Gpu gpu = get();
      if (gpu == null) return;
      try {
        // What nearly every screen needs: rectangles, shapes, text and pictures.
        GpuFrame f = new GpuFrame(gpu, 8, 8);
        java.awt.Rectangle all = new java.awt.Rectangle(8, 8);
        Mat t0 = new Mat();
        BufferedImage picture = new BufferedImage(8, 8, BufferedImage.TYPE_INT_ARGB_PRE);
        for (int[] mask : new int[][]{null, new int[64]}) {
          f.draw(f.root, all, mask, null, null, 0xff102030, 1, null, Blend.SRC_OVER);
          for (int k = 0; k < 2; k++) {
            Shading.Image s = new Shading.Image(picture, "CLAMP", "CLAMP");
            s.filter = k == 1;
            f.draw(f.root, all, mask, s, t0, 255, 1, null, Blend.SRC_OVER);
          }
        }
        f.finish(picture);
        ready = true;
      } catch (Failed e) { failed(e); }
    }, "apksim-art-metal");
    t.setDaemon(true);
    t.start();
  }

  /** Software from here on. */
  static synchronized void failed(Failed e) {
    if (found == null) return;
    System.err.println("[apksim] art: Metal failed, drawing in software from here on: " + e.getMessage());
    why = e.getMessage();
    found = null;
    ready = false;
  }

  /** For the control command {@code renderer}: what draws, and how much of it. */
  static synchronized String status() {
    String canvas = found != null && (wanted == Renderer.METAL || ready) ? "metal" : "software";
    String shaders = found != null ? "metal" : wanted == Renderer.AUTO && !looked ? "auto" : "software";
    String out = "canvas=" + canvas + " agsl=" + shaders + " " + Gles.status() + " surfaceFrames=" + GuestSurface.POSTED.sum();
    if (found == null) return out + (why == null ? "" : " reason=" + why.replace(' ', '_'));
    return out + " device=" + found.name().replace(' ', '_') + " " + found.counters();
  }

  // ---- counters ----

  long frames, draws, fallbacks, compiled, bytes;
  double gpuMillis, compileMillis;

  private synchronized String counters() {
    return String.format(java.util.Locale.ROOT, "frames=%d draws=%d masksKept=%d masksDrawn=%d cpuSources=%d pipelines=%d compileMs=%.1f gpuMs=%.1f memoryKb=%d",
        frames, draws, kept, drawn, fallbacks, compiled, compileMillis, gpuMillis, bytes >> 10);
  }

  // ---- pipelines ----

  private final Map<String, Object> pipelines = new HashMap<>();

  /** The number of a program's pipeline. One that did not compile fails again without the compiler. */
  synchronized int pipeline(String source, boolean kernel, boolean fast) {
    Object known = pipelines.get(source);
    if (known == null) {
      long start = System.nanoTime();
      try {
        known = compile(kernel ? source : GpuCode.PRELUDE + source, kernel, fast);
        compiled++;
      } catch (Failed e) { known = e; }
      compileMillis += (System.nanoTime() - start) / 1e6;
      pipelines.put(source, known);
      if (known instanceof Failed e) System.err.println("[apksim] art: a shader does not compile for Metal, its colors come from the CPU: " + e.getMessage());
    }
    if (known instanceof Failed e) throw e;
    return (int) known;
  }

  private final java.util.Set<String> said = new java.util.HashSet<>();
  synchronized void unsupported(String what) {
    if (said.add(what)) System.err.println("[apksim] art: on the CPU, for Metal has no " + what);
  }

  // ---- memory ----

  private static final int KEPT = 12, IMAGES = 24 << 20; // free blocks, and words of bitmaps
  private final ArrayDeque<Memory> spare = new ArrayDeque<>();

  /** A block of at least this many words, with whatever its last user left in it. */
  synchronized Memory take(int words) {
    Memory best = null;
    for (Memory m : spare) if (m.words >= words && m.words <= 2L * words + 65_536 && (best == null || m.words < best.words)) best = m;
    if (best != null) { spare.remove(best); return best; }
    Memory made = allocate(words);
    bytes += 4L * made.words;
    return made;
  }

  synchronized void give(Memory m) {
    spare.addLast(m);
    if (spare.size() > KEPT) drop(spare.removeFirst());
  }

  private void drop(Memory m) {
    bytes -= 4L * m.words;
    m.free();
  }

  private record Copy(Memory memory, java.lang.ref.WeakReference<BufferedImage> of) {}
  /** Bitmaps that cannot change by identity hash, least recently used first. */
  private final LinkedHashMap<Integer, java.util.List<Copy>> images = new LinkedHashMap<>(16, .75f, true);
  private int imageWords;

  /** The pixels of an immutable bitmap on the GPU, or null for one that may change. */
  synchronized Memory image(BufferedImage image) {
    if (!(image instanceof Bitmaps.Pixels p) || p.mutable) return null;
    int[] pixels = Bitmaps.pixels(image);
    if (pixels.length > IMAGES / 4) return null;
    var same = images.computeIfAbsent(System.identityHashCode(image), k -> new java.util.ArrayList<>(1));
    for (Copy c : same) if (c.of.get() == image) return c.memory;
    Memory m = allocate(pixels.length);
    m.ints.put(0, pixels);
    bytes += 4L * m.words;
    imageWords += m.words;
    same.add(new Copy(m, new java.lang.ref.WeakReference<>(image)));
    return m;
  }

  /** Between frames only: a command list names its buffers by number. */
  synchronized void tidy() {
    turn(PAGES);
    if (imageWords <= IMAGES && !gone()) return;
    for (Iterator<java.util.List<Copy>> i = images.values().iterator(); i.hasNext();) {
      var same = i.next();
      boolean full = imageWords > IMAGES;
      same.removeIf(c -> {
        if (!full && c.of.get() != null) return false;
        imageWords -= c.memory.words;
        drop(c.memory);
        return true;
      });
      if (same.isEmpty()) i.remove();
    }
  }
  private boolean gone() {
    for (var same : images.values()) for (Copy c : same) if (c.of.get() == null) return true;
    return false;
  }

  // ---- coverage that comes again ----

  /** One byte for each pixel of a shape: where its row 0 starts, and its size. */
  static final class Cover {
    final Memory memory;
    final int offset, width, height;
    Cover(Memory memory, int offset, int width, int height) { this.memory = memory; this.offset = offset; this.width = width; this.height = height; }
  }
  private static final class Page {
    final Memory memory;
    final java.util.List<Object> keys = new java.util.ArrayList<>();
    int used;
    Page(Memory memory) { this.memory = memory; }
  }
  private static final int PAGE = 1 << 20, PAGES = 4, SEEN = 1024; // words, pages between frames, keys
  static final int COVER = 1 << 20; // pixels, more are not kept
  private final Map<Object, Cover> covers = new HashMap<>();
  private final ArrayDeque<Page> pages = new ArrayDeque<>();
  private final LinkedHashMap<Object, Boolean> seen = new LinkedHashMap<>();
  long kept, drawn;

  /**
   * The coverage of a shape that was drawn before, kept from its second time on: an animation's shapes come once.
   * Null the first time, or when there is no room. The key says all that the pixels depend on.
   */
  synchronized Cover cover(Object key, int width, int height, java.util.function.Supplier<int[]> draw) {
    Cover c = covers.get(key);
    if (c != null) { kept++; return c; }
    drawn++;
    int bytes = width * height + 3 & ~3;
    if (bytes > COVER) return null;
    if (seen.remove(key) == null) {
      seen.put(key, true);
      if (seen.size() > SEEN) { var i = seen.keySet().iterator(); i.next(); i.remove(); }
      return null;
    }
    Page page = pages.peekLast();
    if (page == null || page.used + bytes > 4 * PAGE) {
      if (pages.size() >= 2 * PAGES) return null; // a frame that uses them is still open
      pages.add(page = new Page(allocate(PAGE)));
      this.bytes += 4L * PAGE;
    }
    int[] mask = draw.get();
    byte[] row = new byte[width];
    java.nio.ByteBuffer to = page.memory.bytes();
    for (int y = 0; y < height; y++) {
      for (int x = 0, at = y * width; x < width; x++) row[x] = (byte) mask[at + x];
      to.put(page.used + y * width, row, 0, width);
    }
    Scratch.give(mask);
    covers.put(key, c = new Cover(page.memory, page.used, width, height));
    page.keys.add(key);
    page.used += bytes;
    return c;
  }

  /** The oldest go, but only when no frame is open. */
  private void turn(int pagesLeft) {
    while (pages.size() > pagesLeft) {
      Page p = pages.removeFirst();
      covers.keySet().removeAll(new java.util.HashSet<>(p.keys));
      drop(p.memory);
    }
  }

  int open; // frames being drawn

  /** A quiet app keeps no buffers. The compiled pipelines stay. */
  static void idle() {
    Gpu g;
    synchronized (Gpu.class) { g = found; }
    if (g != null) synchronized (g) {
      if (g.open > 0) return;
      while (!g.spare.isEmpty()) g.drop(g.spare.removeFirst());
      for (var same : g.images.values()) for (Copy c : same) g.drop(c.memory);
      g.images.clear();
      g.imageWords = 0;
      g.turn(0);
      g.seen.clear();
    }
  }
}
