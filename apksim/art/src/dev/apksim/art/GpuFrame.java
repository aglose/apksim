package dev.apksim.art;

import java.awt.Rectangle;
import java.awt.geom.Rectangle2D;
import java.awt.image.BufferedImage;
import java.lang.ref.Cleaner;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * One picture being drawn on the GPU: a canvas's frame and its layers. GuestCanvas rasterizes coverage as always and
 * hands over each drawing here, which becomes a rectangle with a program from GpuCode. Each layer's commands stay in
 * a list of its own until it is composited, so every target is one render pass, in the order in which they are needed.
 *
 * A failure of the GPU never reaches the app's drawing code: nothing more is drawn, and finish reports it.
 */
final class GpuFrame {
  private static final int TARGET = 1, DRAW = 2, COMPUTE = 3; // native/artmetal.m
  private static final int FULL = 32 << 20; // words in use before what is drawn so far is submitted
  private static final int CHUNK = 1 << 18;

  /** Pixels on the GPU as an image. Whoever wants them in memory gets a copy. */
  static final class Layer extends BufferedImage {
    final GpuFrame frame;
    private final int width, height, stride;
    private Gpu.Memory memory;
    private int[] commands = new int[256], read;
    private int length;
    private boolean drawn;

    private Layer(GpuFrame frame, int width, int height) {
      super(1, 1, TYPE_INT_ARGB_PRE);
      this.frame = frame;
      this.width = width;
      this.height = height;
      int unit = frame.gpu.alignment();
      stride = (width + unit - 1) / unit * unit;
    }
    @Override public int getWidth() { return width; }
    @Override public int getHeight() { return height; }
    int[] pixels() { return frame.read(this); }

    private void add(int... words) {
      if (length + words.length > commands.length) commands = Arrays.copyOf(commands, 2 * (length + words.length));
      System.arraycopy(words, 0, commands, length, words.length);
      length += words.length;
    }
  }

  private final Gpu gpu;
  private final List<Layer> layers = new ArrayList<>();
  private final List<Gpu.Memory> uploads = new ArrayList<>();
  private Gpu.Memory upload;
  private int used, taken;
  private int[] ready = new int[1024];
  private int length;
  private int draws, fallbacks;
  private Gpu.Failed failure;
  private boolean open = true;
  final Layer root;

  GpuFrame(Gpu gpu, int width, int height) {
    this.gpu = gpu;
    synchronized (gpu) { gpu.open++; }
    root = layer(width, height);
  }

  /** A transparent layer. */
  Layer layer(int width, int height) {
    if (width <= 0 || height <= 0 || (long) width * height > 33_554_432)
      throw new Vm.Thrown(new IllegalArgumentException("bad canvas size " + width + "x" + height));
    Layer out = new Layer(this, width, height);
    if (failure == null) try {
      if (width > 16_384 || height > 16_384) throw new Gpu.Failed("a layer of " + width + "x" + height);
      out.memory = take(out.stride * height);
      layers.add(out);
    } catch (Gpu.Failed e) { failure = e; }
    return out;
  }

  int mark() { return layers.size(); }

  /** Layers made since the mark have been composited: their memory is free once the GPU has drawn what is there. */
  void done(int mark) {
    if (failure != null) return;
    while (layers.size() > mark) {
      Layer l = layers.remove(layers.size() - 1);
      end(l);
      spent.add(l);
    }
    if (taken > FULL) try { flush(); } catch (Gpu.Failed e) { failure = e; }
  }
  private final List<Layer> spent = new ArrayList<>();

  private Gpu.Memory take(int words) {
    Gpu.Memory m = gpu.take(words);
    taken += m.words;
    return m;
  }

  // ---- drawing ----

  /** GuestCanvas.lay: the pixels of a layer under a mask, or under all of the area without one. */
  void draw(Layer to, Rectangle area, int[] mask, Shading shading, Mat t, int paint, float alpha, Blend.Tone tone, Blend mode) {
    draw(to, area, mask, null, 0, 0, shading, t, paint, alpha, tone, mode);
  }

  /** Coverage that was drawn before, for {@link #draw}, or null. */
  Gpu.Cover cover(Object key, int width, int height, java.util.function.Supplier<int[]> draw) {
    if (failure != null || width <= 0 || height <= 0 || (long) width * height > Gpu.COVER) return null;
    try { return gpu.cover(key, width, height, draw); }
    catch (Gpu.Failed e) { failure = e; return null; }
  }

  /** With a mask, or kept coverage whose corner is at x, y. */
  void draw(Layer to, Rectangle area, int[] mask, Gpu.Cover kept, int x, int y, Shading shading, Mat t, int paint, float alpha, Blend.Tone tone, Blend mode) {
    if (failure != null) return;
    try {
      int fade = Math.round((shading == null ? 255 : paint) * alpha);
      Mat inverse = null;
      if (shading != null) {
        Mat device = shading.local == null ? t : new Mat(t).pre(shading.local);
        inverse = device.inverse();
        if (inverse == null) return;
      }
      int solid = shading == null ? Blend.scale(Blend.premultiply(paint), fade) : 0;
      if (mode == Blend.SRC_OVER && shading == null && solid == 0) return;
      if (taken > FULL) flush();
      int[] cover = kept != null ? new int[]{kept.memory.id, 0, x, y, kept.width, 1, kept.offset} : null;
      if (mask != null) {
        int[] at = put(mask, 0, area.width * area.height);
        cover = new int[]{at[0], at[1], area.x, area.y, area.width, 0, 0};
      }
      if (!program(to, area, cover, shading, inverse, solid, fade, tone, mode)) {
        // Colors worked out here, the rest there.
        fallbacks++;
        BufferedImage part = Scratch.image(area.width, area.height);
        colors(shading, inverse, area, Bitmaps.pixels(part));
        Shading.Image source = new Shading.Image(part, "CLAMP", "CLAMP");
        source.filter = false;
        Mat back = new Mat(java.awt.geom.AffineTransform.getTranslateInstance(-area.x, -area.y));
        if (!program(to, area, cover, source, back, 0, fade, tone, mode)) throw new Gpu.Failed("no program for an image");
        Scratch.done(part);
      }
    } catch (Gpu.Failed e) { failure = e; }
  }

  /** The colors of a paint alone, for a canvas in memory. Null when only the CPU can work them out. */
  static int[] colors(Gpu gpu, Shading shading, Mat inverse, Rectangle area) {
    GpuFrame f = new GpuFrame(gpu, area.width, area.height);
    try {
      Mat moved = new Mat(inverse).pre(java.awt.geom.AffineTransform.getTranslateInstance(area.x, area.y));
      if (f.failure == null && !f.program(f.root, new Rectangle(area.width, area.height), null, shading, moved, 0, 255, null, Blend.SRC)) return null;
      int[] out = f.failure == null ? f.read(f.root) : null;
      if (f.failure == null) return out;
      Gpu.failed(f.failure);
    } catch (Gpu.Failed e) { Gpu.failed(e); }
    finally { f.close(); }
    return null;
  }

  static void colors(Shading shading, Mat inverse, Rectangle area, int[] out) {
    int n = area.width;
    java.util.function.IntConsumer line = y -> {
      int[] row = new int[n];
      double px = area.x + .5, py = area.y + y + .5;
      if (!inverse.perspective()) shading.span(inverse.mapX(px, py), inverse.mapY(px, py), inverse.getScaleX(), inverse.getShearY(), n, row);
      else for (int x = 0; x < n; x++) row[x] = shading.at(inverse.mapX(px + x, py), inverse.mapY(px + x, py));
      System.arraycopy(row, 0, out, y * n, n);
    };
    if (shading.heavy()) Shader.rows(area.height, n, line);
    else for (int y = 0; y < area.height; y++) line.accept(y);
  }

  /** False when the paint has no program. */
  private boolean program(Layer to, Rectangle area, int[] mask, Shading shading, Mat inverse, int solid, int fade, Blend.Tone tone, Blend mode) {
    GpuCode code = new GpuCode((image, seen) -> place(to, image, seen));
    if (mask != null) {
      code.mask(mask[0], mask[1]);
      System.arraycopy(mask, 2, code.uniforms, 0, 3);
      System.arraycopy(mask, 5, code.uniforms, 14, 2);
    }
    code.uniforms[3] = solid;
    code.uniforms[4] = fade;
    boolean bent = false;
    Rectangle2D seen = null;
    if (inverse != null) {
      GpuCode.matrix(code.uniforms, 5, inverse);
      bent = inverse.perspective();
      if (!bent) seen = inverse.bounds(area);
    }
    int pipeline;
    try {
      String program = code.program(mask != null, shading, bent, shading != null && fade != 255, tone, mode, seen);
      pipeline = gpu.pipeline(program, false, code.heavy());
    } catch (GpuCode.Unsupported e) {
      gpu.unsupported(e.getMessage());
      return false;
    } catch (Gpu.Failed e) {
      if (shading == null || shading instanceof Shading.Image) throw e; // our own program: nothing would work
      return false;
    }
    begin(to);
    int[] u = put(code.uniforms, 0, code.count);
    int[] command = new int[9 + 2 * code.buffers.size()];
    command[0] = DRAW;
    command[1] = pipeline;
    command[2] = area.x;
    command[3] = area.y;
    command[4] = area.x + area.width;
    command[5] = area.y + area.height;
    command[6] = 1 + code.buffers.size();
    command[7] = u[0];
    command[8] = 4 * u[1];
    for (int i = 0; i < code.buffers.size(); i++) {
      command[9 + 2 * i] = code.buffers.get(i)[0];
      command[10 + 2 * i] = 4 * code.buffers.get(i)[1];
    }
    to.add(command);
    to.read = null;
    draws++;
    return true;
  }

  private void begin(Layer to) {
    if (to.length > 0) return;
    to.add(TARGET, to.memory.id, to.width, to.height, 4 * to.stride, to.drawn ? 0 : 1);
    to.drawn = true;
  }

  /** What was drawn on a layer comes before whatever is submitted from here on. */
  private void end(Layer l) {
    if (!l.drawn) begin(l);
    if (length + l.length > ready.length) ready = Arrays.copyOf(ready, 2 * (length + l.length));
    System.arraycopy(l.commands, 0, ready, length, l.length);
    length += l.length;
    l.length = 0;
  }

  // ---- memory ----

  /** A copy that the GPU can read: {memory, first word}. */
  private int[] put(int[] from, int at, int count) {
    room(count);
    upload.ints.put(used, from, at, count);
    int start = used;
    used += count + 7 & ~7;
    return new int[]{upload.id, start};
  }
  private void room(int count) {
    if (upload != null && used + count <= upload.words) return;
    upload = take(Math.max(CHUNK, count));
    uploads.add(upload);
    used = 0;
  }

  private int[] place(Layer to, Shading.Image s, Rectangle2D seen) {
    if (s.image instanceof Layer l && l.frame == this && l.memory != null) {
      if (l == to) throw new Gpu.Failed("a layer drawn on itself");
      end(l);
      return new int[]{l.memory.id, 0, s.offset / s.stride * l.stride + s.offset % s.stride, l.stride}; // rows are padded
    }
    if (s.image != null && !(s.image instanceof Layer)) {
      Gpu.Memory kept = gpu.image(s.image);
      if (kept != null) return new int[]{kept.id, 0, s.offset, s.stride};
    }
    int x = 0, y = 0, w = s.width, h = s.height;
    if (seen != null) {
      // Only the part that can be seen, with a margin for filtering.
      if (!s.tileX.equals("REPEAT") && !s.tileX.equals("MIRROR")) {
        x = (int) Math.max(0, Math.min(w - 1, Math.floor(seen.getMinX()) - 2));
        w = (int) Math.max(x + 1, Math.min(w, Math.ceil(seen.getMaxX()) + 2)) - x;
      }
      if (!s.tileY.equals("REPEAT") && !s.tileY.equals("MIRROR")) {
        y = (int) Math.max(0, Math.min(h - 1, Math.floor(seen.getMinY()) - 2));
        h = (int) Math.max(y + 1, Math.min(h, Math.ceil(seen.getMaxY()) + 2)) - y;
      }
    }
    int[] pixels = s.pixels();
    room(w * h);
    int start = used;
    for (int row = 0; row < h; row++) upload.ints.put(start + row * w, pixels, s.offset + (y + row) * s.stride + x, w);
    used += w * h + 7 & ~7;
    return new int[]{upload.id, 0, start - y * w - x, w};
  }

  // ---- effects ----

  /** Effects.blur: the same three boxes for each axis. */
  Layer blur(Layer in, int rx, int ry) {
    Layer out = layer(in.width, in.height);
    if (failure != null) return out;
    try {
      int pipeline = gpu.pipeline(GpuCode.BLUR, true, false);
      Gpu.Memory turned = take(in.width * in.height), again = take(out.stride * in.height);
      loose.add(turned);
      loose.add(again);
      end(in);
      int from = in.memory.id, stride = in.stride;
      for (int pass = 0; pass < 3; pass++) {
        // Rows into columns, twice. The last pass lands in the new layer.
        box(pipeline, in.width, in.height, rx, from, stride, turned.id, in.height);
        from = pass == 1 ? again.id : out.memory.id;
        stride = out.stride;
        box(pipeline, in.height, in.width, ry, turned.id, in.height, from, stride);
      }
      out.drawn = true;
    } catch (Gpu.Failed e) { failure = e; }
    return out;
  }
  private final List<Gpu.Memory> loose = new ArrayList<>();

  private void box(int pipeline, int w, int h, int r, int from, int stride, int to, int column) {
    int[] u = put(new int[]{w, stride, column, r}, 0, 4);
    if (length + 11 > ready.length) ready = Arrays.copyOf(ready, 2 * ready.length);
    for (int word : new int[]{COMPUTE, pipeline, h, 1, 3, u[0], 4 * u[1], from, 0, to, 0}) ready[length++] = word;
    draws++;
  }

  // ---- results ----

  private void submit() {
    if (length == 0) return;
    int count = length;
    length = 0;
    double millis = gpu.submit(ready, count);
    synchronized (gpu) { gpu.gpuMillis += millis; }
  }

  /** Draw all there is, so that spent memory can be used again. */
  private void flush() {
    for (Layer l : layers) if (l.length > 0) end(l);
    submit();
    release();
  }

  private void release() {
    for (Layer l : spent) free(l);
    spent.clear();
    for (Gpu.Memory m : uploads) give(m);
    uploads.clear();
    upload = null;
    for (Gpu.Memory m : loose) give(m);
    loose.clear();
  }
  private void free(Layer l) {
    if (l.memory != null) give(l.memory);
    l.memory = null;
  }
  private void give(Gpu.Memory m) {
    taken -= m.words;
    gpu.give(m);
  }

  private synchronized int[] read(Layer l) {
    if (l.read != null) return l.read;
    int[] out = Scratch.take(l.width * l.height);
    if (failure != null || l.memory == null) return out;
    try {
      end(l);
      submit();
      copy(l, out);
      l.read = out;
    } catch (Gpu.Failed e) { failure = e; }
    return out;
  }

  private static void copy(Layer l, int[] out) {
    if (l.stride == l.width) l.memory.ints.get(0, out, 0, l.width * l.height);
    else for (int y = 0; y < l.height; y++) l.memory.ints.get(y * l.stride, out, y * l.width, l.width);
  }

  /** The frame as it is so far, for something that enlarges a part of it. */
  void copy(BufferedImage to) {
    int[] now = read(root);
    System.arraycopy(now, 0, Bitmaps.pixels(to), 0, root.width * root.height);
  }

  /** Draws what is left and puts the frame into an image of its size. */
  void finish(BufferedImage to) {
    try {
      if (failure == null) {
        end(root);
        submit();
        copy(root, Bitmaps.pixels(to));
      }
    } catch (Gpu.Failed e) { failure = e; }
    finally { close(); }
    if (failure != null) throw failure;
  }

  private static final class Cleaners {
    static final Cleaner ALL = Cleaner.create(r -> {
      Thread t = new Thread(null, r, "apksim-art-gpu-frames", 0, false);
      t.setDaemon(true);
      return t;
    });
  }
  /** Closes this at the latest when nothing has the canvas any more, which nothing here refers to. */
  void endWith(GuestCanvas canvas) { Cleaners.ALL.register(canvas, this::close); }

  synchronized void close() {
    if (!open) return;
    open = false;
    for (Layer l : layers) free(l);
    layers.clear();
    release();
    synchronized (gpu) {
      gpu.open--;
      gpu.frames++;
      gpu.draws += draws;
      gpu.fallbacks += fallbacks;
      if (gpu.open == 0) gpu.tidy();
    }
  }
}
