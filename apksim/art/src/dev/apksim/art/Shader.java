package dev.apksim.art;

import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;
import dev.apksim.art.ShaderCode.Value;
import java.awt.Graphics2D;
import java.awt.image.BufferedImage;
import java.util.ArrayDeque;
import java.util.Map;
import java.util.stream.IntStream;

/**
 * Software RuntimeShader. ShaderSyntax parses AGSL, ShaderCode turns it into operations and
 * ShaderProgram those into JVM code. Guest source never reaches a host compiler.
 */
final class Shader extends Shading {
  static final String TYPE = "Landroid/graphics/RuntimeShader;";
  final ShaderCode code;
  private final float[] values; // by register: literals and uniforms
  private final Object[] children;
  private final ArrayDeque<float[]> idle = new ArrayDeque<>(); // states ready for the values they were made from
  private float[] ready; // a state with what depends only on uniforms worked out, null after a change

  /** The programs used last: apps make a new RuntimeShader of the same source for a new size or screen. */
  private static final Map<String, ShaderCode> PROGRAMS = new java.util.LinkedHashMap<>(16, .75f, true) {
    @Override protected boolean removeEldestEntry(Map.Entry<String, ShaderCode> oldest) { return size() > 24; }
  };

  Shader(String source) {
    synchronized (PROGRAMS) {
      ShaderCode known = PROGRAMS.get(source);
      if (known == null || known.pixel == null && Gpu.chosen() != Gpu.Renderer.SOFTWARE) PROGRAMS.put(source, known = new ShaderCode(new ShaderSyntax(source)));
      code = known;
    }
    values = code.state.clone();
    children = new Object[code.children.size()];
  }

  // ---- android.graphics.RuntimeShader ----

  static Object invoke(Vm.Obj self, String method, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    if (name.equals("<init>")) {
      if (a[0] == null) throw new Vm.Thrown(new NullPointerException("RuntimeShader requires a non-null AGSL string"));
      self.data = new Shader((String) a[0]);
      return null;
    }
    Shader shader = (Shader) self.data;
    switch (name) {
      case "setFloatUniform", "setIntUniform" -> {
        boolean ints = name.equals("setIntUniform");
        float[] value;
        if (a[1] instanceof float[] array) value = array;
        else if (a[1] instanceof int[] array) {
          value = new float[array.length];
          for (int i = 0; i < value.length; i++) value[i] = array[i];
        } else {
          value = new float[a.length - 1];
          for (int i = 0; i < value.length; i++) value[i] = ints ? (int) a[i + 1] : f(a[i + 1]);
        }
        shader.uniform((String) a[0], ints, value);
      }
      case "setColorUniform" -> {
        String key = (String) a[0];
        if (shader.code.uniforms.containsKey(key) && !shader.code.colors.contains(key))
          throw new Vm.Thrown(new IllegalArgumentException("Uniform " + key + " is not a color. Use layout(color)"));
        int argb = a[1] instanceof Integer i ? i : a[1] instanceof Long l ? Tones.argb(l) : Tones.argb((Vm.Obj) a[1]);
        shader.uniform(key, false, (argb >> 16 & 255) / 255f, (argb >> 8 & 255) / 255f, (argb & 255) / 255f, (argb >>> 24) / 255f);
      }
      case "setInputShader", "setInputBuffer" -> {
        if (a[1] == null) throw new Vm.Thrown(new NullPointerException("The shader parameter must not be null"));
        Shading child = Shading.of(a[1]);
        shader.child((String) a[0], name.equals("setInputBuffer") ? Shading.raw(child) : child);
      }
      case "setInputColorFilter" -> shader.child((String) a[0], Blend.tone((Vm.Obj) a[1]));
      case "setInputXfermode" -> shader.child((String) a[0], data(a[1]));
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  void uniform(String name, float... value) { uniform(name, false, value); }

  private synchronized void uniform(String name, boolean ints, float... value) {
    Value to = code.uniforms.get(name);
    if (to == null) throw new Vm.Thrown(new IllegalArgumentException("unable to find uniform named " + name));
    if (to.regs().length != value.length || (to.type().base() == 'i') != ints)
      throw new Vm.Thrown(new IllegalArgumentException("mismatch in byte size for uniform [expected: "
          + to.regs().length * 4 + " actual: " + value.length * 4 + "]"));
    for (int i = 0; i < value.length; i++) values[to.regs()[i]] = value[i];
    ready = null;
    idle.clear();
  }

  /** A Shading, a color filter or a blend mode that the program calls by name. */
  synchronized Object child(String name, Object child) {
    int i = code.children.indexOf(name);
    if (i < 0) throw new Vm.Thrown(new IllegalArgumentException("unable to find shader named " + name));
    Object before = children[i];
    children[i] = child;
    return before;
  }

  // ---- execution ----

  private synchronized float[] state() {
    float[] state = idle.poll();
    if (state != null) return state;
    if (ready == null) {
      ready = values.clone();
      if (code.once != null) code.once.run(ready, children);
    }
    return ready.clone();
  }

  /** The registers' values that every pixel starts from, and the children, for the GPU. */
  synchronized float[] snapshot() { return state(); }
  synchronized Object[] inputs() { return children.clone(); }

  /** Puts a state back for the next row, unless a uniform changed since {@code from} was made ready. */
  private synchronized void done(float[] state, float[] from) { if (from == ready && idle.size() < 16) idle.add(state); }

  private static int byteValue(float v) { return v > 0 ? v < 1 ? (int) (v * 255 + .5f) : 255 : 0; }

  @Override int at(double x, double y) {
    int[] out = new int[1];
    span(x, y, 0, 0, 1, out);
    return out[0];
  }

  @Override void span(double x, double y, double dx, double dy, int count, int[] pixels) {
    if (code.in.length != 2) throw new UnsupportedOperationException("AGSL main without coordinates used as a shader");
    float[] state, from;
    synchronized (this) {
      state = state();
      from = ready;
    }
    ShaderProgram program = code.each;
    int px = code.in[0], py = code.in[1], r = code.out[0], g = code.out[1], b = code.out[2], a = code.out[3];
    for (int i = 0; i < count; i++) {
      state[px] = (float) (x + i * dx);
      state[py] = (float) (y + i * dy);
      program.run(state, children);
      pixels[i] = byteValue(state[a]) << 24 | byteValue(state[r]) << 16 | byteValue(state[g]) << 8 | byteValue(state[b]);
    }
    done(state, from);
  }

  @Override boolean heavy() { return true; }

  /** child.eval(...), called by compiled programs: coordinates, a color, or two colors. */
  static int sample(Object source, float a, float b, float c, float d, float e, float f, float g, float h, int count) {
    if (source == null) return count == 2 ? 0 : color(a, b, c, d); // unset: transparent, or the color itself
    if (source instanceof Shading s) return s.sample(a, b);
    if (source instanceof Blend.Tone tone) return tone.apply(color(a, b, c, d));
    return ((Blend) source).mix(color(a, b, c, d), color(e, f, g, h));
  }

  private static int color(float r, float g, float b, float a) {
    return byteValue(a) << 24 | byteValue(r) << 16 | byteValue(g) << 8 | byteValue(b);
  }

  /** Fill a rectangle of a host Graphics2D, with coordinates from its corner. */
  void paint(Graphics2D g, int left, int top, int width, int height) {
    if (width <= 0 || height <= 0) return;
    int band = Math.max(1, Math.min(height, 65_536 / width));
    BufferedImage part = new BufferedImage(width, band, BufferedImage.TYPE_INT_ARGB_PRE);
    int[] pixels = Bitmaps.pixels(part);
    try {
      for (int from = 0; from < height; from += band) {
        int first = from, rows = Math.min(band, height - from);
        rows(rows, width, y -> {
          int[] row = new int[width];
          span(.5, first + y + .5, 1, 0, width, row);
          System.arraycopy(row, 0, pixels, y * width, width);
        });
        Graphics2D clipped = (Graphics2D) g.create();
        clipped.clipRect(left, top + from, width, rows);
        clipped.drawImage(part, left, top + from, null);
        clipped.dispose();
      }
    } finally { part.flush(); }
  }

  /** Rows of a costly shader are independent, so they may share the processors. */
  static void rows(int count, int width, java.util.function.IntConsumer row) {
    if ((long) count * width < 4096 || count == 1) for (int y = 0; y < count; y++) row.accept(y);
    else IntStream.range(0, count).parallel().forEach(row);
  }
}
