package dev.apksim.art;

import dev.apksim.art.SoftwareEgl.Context;
import dev.apksim.art.SoftwareEgl.Surface;
import java.nio.ByteBuffer;
import java.util.HashMap;
import java.util.Map;

/** Offscreen color, depth and stencil attachments. Each sample keeps independent planes.
 * Resolving a buffer never consumes it: the next draw can still test against the same depth. */
final class GlFramebuffers {
  private static final int BOTH = 0x8d40, READ = 0x8ca8, DRAW = 0x8ca9, RENDERBUFFER = 0x8d41;
  private static final int COLOR = 0x8ce0, DEPTH = 0x8d00, STENCIL = 0x8d20, DEPTH_STENCIL = 0x821a, ARRAY = 0x8c1a;
  private static final int ENUM = 0x500, VALUE = 0x501, OPERATION = 0x502, INCOMPLETE = 0x506;
  private static final int COMPLETE = 0x8cd5;
  private static final double[][] FOUR = {{.375, .125}, {.875, .375}, {.125, .625}, {.625, .875}};
  private static final double[][] TWO = {{.25, .25}, {.75, .75}};

  private interface Attachment {
    Storage storage();
    default int texture() { return 0; }
  }

  private record Texture2D(int texture, Storage storage) implements Attachment {}

  // An attachment names a layer of the texture object, even across glTexImage3D.
  private static final class ArrayTexture {
    Storage[] layers;
  }

  private record Layer(int texture, ArrayTexture array, int index) implements Attachment {
    public Storage storage() { return index < array.layers.length ? array.layers[index] : null; }
  }

  static final class Storage implements Attachment {
    public Storage storage() { return this; }
    boolean renderable = true;
    int width, height, samples;
    Surface[] colors;
    float[][] depths;
    byte[][] stencils;
    void allocate(int w, int h, int n, int format) {
      boolean depth = format == 0x88f0 || format == 0x81a5 || format == 0x81a6;
      boolean stencil = format == 0x88f0 || format == 0x8d48;
      width = w;
      height = h;
      samples = n;
      int count = Math.max(1, n);
      depths = depth ? new float[count][w * h] : null;
      stencils = stencil ? new byte[count][w * h] : null;
      colors = depth || stencil ? null : new Surface[count];
      for (int i = 0; i < count; i++) {
        if (depth) {
          java.util.Arrays.fill(depths[i], 1f);
        } else if (!stencil) {
          Surface s = colors[i] = new Surface();
          s.resize(w, h);
          if (n > 1) {
            double[] position = n == 4 ? FOUR[i] : TWO[i];
            s.sampleX = position[0];
            s.sampleY = position[1];
          }
        }
      }
    }
  }

  private static final class Frame {
    Attachment color, depth, stencil;
    private static boolean matches(Attachment attachment, Storage image, ArrayTexture array) {
      return attachment instanceof Texture2D tex && tex.storage == image
          || attachment instanceof Layer layer && layer.array == array;
    }
    void detach(Storage image, ArrayTexture array) {
      if (matches(color, image, array)) color = null;
      if (matches(depth, image, array)) depth = null;
      if (matches(stencil, image, array)) stencil = null;
    }
    int status() {
      if (color == null) return depth == null && stencil == null ? 0x8cd7 : 0x8cdd;
      Storage rgba = color.storage();
      if (rgba == null || !rgba.renderable || rgba.colors == null || rgba.width == 0 || rgba.height == 0) return 0x8cd6;
      if (depth != null) {
        Storage z = depth.storage();
        if (z == null || z.depths == null) return 0x8cd6;
        if (z.samples != rgba.samples) return 0x8d56;
        if (z.width != rgba.width || z.height != rgba.height) return 0x8cd9;
      }
      if (stencil != null) {
        Storage mask = stencil.storage();
        if (mask == null || mask.stencils == null) return 0x8cd6;
        if (mask.samples != rgba.samples) return 0x8d56;
        if (mask.width != rgba.width || mask.height != rgba.height) return 0x8cd9;
      }
      return COMPLETE;
    }
  }

  int stencilBits() { return draw == 0 || frames.get(draw).stencil != null ? 8 : 0; }

  private final Map<Integer, Frame> frames = new HashMap<>();
  private final Map<Integer, Storage> buffers = new HashMap<>();
  private final Map<Integer, ArrayTexture> arrays = new HashMap<>();
  private final Map<Integer, Integer> textures = new HashMap<>();
  int read, draw, render;
  private int serial;
  private Frame target(int target) { return frames.get(target == READ ? read : draw); }
  private boolean valid(int target) { return target == BOTH || target == DRAW || target == READ; }
  int texture(Context c) { return textures.getOrDefault(c.triangles.activeTexture(), 0); }

  private void delete(int id, boolean framebuffer) {
    if (framebuffer) {
      frames.remove(id);
      if (id == read) read = 0;
      if (id == draw) draw = 0;
    } else {
      Storage old = buffers.remove(id);
      if (render == id) render = 0;
      if (old != null) for (Frame f : frames.values()) {
        if (f.color == old) f.color = null;
        if (f.depth == old) f.depth = null;
        if (f.stencil == old) f.stencil = null;
      }
    }
  }

  Object command(Context c, Surface src, Surface dst, String name, Object[] a) {
    int t = (int) a[0];
    switch (name) {
      case "glGenFramebuffers", "glGenRenderbuffers", "glDeleteFramebuffers", "glDeleteRenderbuffers" -> {
        if (t < 0 || t > 1 << 20) { c.error(VALUE); break; }
        if (name.startsWith("glGen")) {
          int[] ids = new int[t];
          for (int i = 0; i < t; i++) ids[i] = ++serial;
          SoftwareTriangles.writeIds(a, t, ids);
        } else for (int id : SoftwareTriangles.readIds(a, t)) delete(id, name.equals("glDeleteFramebuffers"));
      }
      case "glIsFramebuffer" -> { return frames.containsKey(t) ? 1 : 0; }
      case "glIsRenderbuffer" -> { return buffers.containsKey(t) ? 1 : 0; }
      case "glBindFramebuffer" -> {
        if (!valid(t)) { c.error(ENUM); break; }
        int id = (int) a[1];
        if (id != 0) frames.computeIfAbsent(id, k -> new Frame());
        if (t != READ) draw = id;
        if (t != DRAW) read = id;
      }
      case "glBindRenderbuffer" -> {
        if (t != RENDERBUFFER) { c.error(ENUM); break; }
        render = (int) a[1];
        if (render != 0) buffers.computeIfAbsent(render, k -> new Storage());
      }
      case "glRenderbufferStorage", "glRenderbufferStorageMultisample" -> {
        if (t != RENDERBUFFER) { c.error(ENUM); break; }
        if (render == 0) { c.error(OPERATION); break; }
        int off = a.length - 3, n = off == 1 ? 0 : (int) a[1];
        int format = (int) a[off], w = (int) a[off+1], h = (int) a[off+2];
        if (n < 0 || n > 4 || w < 0 || h < 0 || w > 4096 || h > 4096) { c.error(VALUE); break; }
        if (n == 3) n = 4;
        if ((long) w * h * n > (1 << 24)) { c.error(0x505); break; }
        if (format != 0x8058 && format != 0x8d48 && format != 0x88f0 && format != 0x81a5 && format != 0x81a6) return Platform.MISSING;
        buffers.get(render).allocate(w, h, n, format);
      }
      case "glGetFramebufferAttachmentParameteriv" -> {
        if (!valid(t)) { c.error(ENUM); break; }
        Frame f = target(t);
        if (f == null) return Platform.MISSING;
        int attachment = (int) a[1];
        if (attachment != COLOR && attachment != DEPTH && attachment != STENCIL) { c.error(ENUM); break; }
        Attachment object = attachment == COLOR ? f.color : attachment == DEPTH ? f.depth : f.stencil;
        int value;
        if ((int) a[2] == 0x8cd0) value = object == null ? 0 : object.texture() != 0 ? 0x1702 : RENDERBUFFER;
        else if ((int) a[2] == 0x8cd1) {
          if (object == null) { c.error(OPERATION); break; }
          value = object.texture() != 0 ? object.texture() : renderbufferName(object.storage());
        } else { c.error(ENUM); break; }
        SoftwareTriangles.writeIds(java.util.Arrays.copyOfRange(a, 2, a.length), 1, new int[]{value});
      }
      case "glFramebufferRenderbuffer", "glFramebufferTexture2D", "glFramebufferTextureLayer" -> {
        if (!valid(t)) { c.error(ENUM); break; }
        Frame f = target(t);
        if (f == null) { c.error(OPERATION); break; }
        Attachment attachment;
        if (name.equals("glFramebufferTexture2D")) {
          if ((int) a[2] != 0xde1) { c.error(ENUM); break; }
          if ((int) a[4] != 0) return Platform.MISSING;
          int id = (int) a[3];
          Storage storage = id == 0 ? null : c.triangles.attachment(id);
          if (id != 0 && storage == null) { c.error(OPERATION); break; }
          attachment = id == 0 ? null : new Texture2D(id, storage);
        } else if (name.equals("glFramebufferTextureLayer")) {
          int id = (int) a[2];
          ArrayTexture texture = arrays.get(id);
          int layer = (int) a[4];
          if (id == 0) attachment = null;
          else if (texture == null || (int) a[3] != 0 || layer < 0 || layer >= texture.layers.length) { c.error(VALUE); break; }
          else attachment = new Layer(id, texture, layer);
        } else {
          if ((int) a[2] != RENDERBUFFER) { c.error(ENUM); break; }
          attachment = buffers.get((int) a[3]);
          if (attachment == null && (int) a[3] != 0) { c.error(OPERATION); break; }
        }
        switch ((int) a[1]) {
          case COLOR -> f.color = attachment;
          case DEPTH -> f.depth = attachment;
          case STENCIL -> f.stencil = attachment;
          case DEPTH_STENCIL -> f.stencil = f.depth = attachment;
          default -> c.error(ENUM);
        }
      }
      case "glCheckFramebufferStatus" -> {
        if (!valid(t)) { c.error(ENUM); return 0; }
        return target(t) == null ? COMPLETE : target(t).status();
      }
      case "glInvalidateFramebuffer", "glInvalidateSubFramebuffer" -> { // Invalidation is a hint.
        if (!valid(t)) { c.error(ENUM); break; }
        int count = (int) a[1];
        if (count < 0 || count > SoftwareTriangles.MAX_IDS || name.equals("glInvalidateSubFramebuffer")
            && ((int) a[a.length - 2] < 0 || (int) a[a.length - 1] < 0)) { c.error(VALUE); break; }
        if (count == 0) break;
        boolean window = target(t) == null;
        for (int attachment : SoftwareTriangles.readIds(java.util.Arrays.copyOfRange(a, 1, a.length), count)) {
          if (window ? attachment < 0x1800 || attachment > 0x1802
              : attachment != COLOR && attachment != DEPTH && attachment != STENCIL) c.error(ENUM);
        }
      }
      case "glBlitFramebuffer" -> {
        if ((int) a[8] != 0x4000 || (int) a[9] != 0x2600) return Platform.MISSING;
        blit(c, src, dst, a);
      }
      case "glBindTexture" -> textures.put(c.triangles.activeTexture(), (int) a[1]);
      case "glTexParameteri" -> {
        // Only level-zero framebuffer access is implemented for array textures.
        if (texture(c) == 0) c.error(OPERATION);
      }
      case "glTexImage3D", "glTexSubImage3D" -> { return upload(c, a); }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private Object upload(Context c, Object[] a) {
    int id = texture(c);
    if ((int) a[0] != ARRAY || (int) a[1] != 0) return Platform.MISSING;
    if (id == 0) { c.error(OPERATION); return null; }
    boolean allocate = a.length == 10;
    int x = allocate ? 0 : (int) a[2], y = allocate ? 0 : (int) a[3], z = allocate ? 0 : (int) a[4];
    int off = allocate ? 3 : 5;
    int w = (int) a[off], h = (int) a[off+1], n = (int) a[off+2];
    if ((int) a[a.length-3] != 0x1908 || (int) a[a.length-2] != 0x1401) return Platform.MISSING;
    if (w < 0 || h < 0 || n < 0 || w > 4096 || h > 4096 || n > 256 || (long) w*h*n > (1 << 24)) {
      c.error(VALUE);
      return null;
    }
    Storage[] layers;
    if (allocate) {
      if ((int) a[6] != 0 || ((int) a[2] != 0x8058 && (int) a[2] != 0x1908)) return Platform.MISSING;
      layers = new Storage[n];
      for (int i = 0; i < n; i++) {
        layers[i] = new Storage();
        layers[i].allocate(w, h, 0, 0x8058);
      }
      arrays.computeIfAbsent(id, k -> new ArrayTexture()).layers = layers;
      if (a[9] == null) return null;
    } else {
      ArrayTexture texture = arrays.get(id);
      layers = texture == null ? null : texture.layers;
    }
    if (layers == null || x < 0 || y < 0 || z < 0 || z > layers.length - n ||
        n > 0 && (x > layers[z].width - w || y > layers[z].height - h)) { c.error(VALUE); return null; }
    Object data = a[a.length-1];
    ByteBuffer bytes;
    if (data instanceof byte[] raw) bytes = ByteBuffer.wrap(raw);
    else if (data instanceof ByteBuffer b) bytes = b.slice();
    else return Platform.MISSING;
    int stride = (4*w + c.unpackAlignment - 1) / c.unpackAlignment * c.unpackAlignment;
    if ((long) stride * (h*n - 1) + 4*w > bytes.remaining())
      throw new Vm.Thrown(new IllegalArgumentException("short texture array"));
    for (int k = 0; k < n; k++) {
      Surface s = layers[z+k].colors[0];
      for (int j = 0; j < h; j++) {
        int base = (s.height - 1 - y - j) * s.width + x;
        for (int i = 0; i < w; i++)
          s.pixels[base+i] = Integer.rotateRight(bytes.getInt((k*h+j)*stride + i*4), 8);
      }
    }
    return null;
  }

  private int renderbufferName(Storage storage) {
    for (var entry : buffers.entrySet()) if (entry.getValue() == storage) return entry.getKey();
    return 0;
  }

  void forgetTextures(Context c, Object[] a) {
    int count = (int) a[0];
    if (arrays.isEmpty() && textures.isEmpty() && frames.isEmpty() || count < 0 || count > SoftwareTriangles.MAX_IDS) return;
    for (int id : SoftwareTriangles.readIds(a, count)) {
      if (id == 0) continue;
      ArrayTexture array = arrays.remove(id);
      // Unbound framebuffers keep the old object even if a new texture reuses its name.
      if (read != 0 || draw != 0) {
        Storage image = c.triangles.attachment(id);
        if (read != 0) frames.get(read).detach(image, array);
        if (draw != 0 && draw != read) frames.get(draw).detach(image, array);
      }
      textures.values().removeIf(v -> v == id);
    }
  }

  Surface read(Context c) {
    Frame f = frames.get(read);
    if (f.status() != COMPLETE) { c.error(INCOMPLETE); return null; }
    Storage color = f.color.storage();
    if (color.samples != 0) { c.error(OPERATION); return null; }
    return color.colors[0];
  }

  Object draw(Context c, String name, Object[] a) {
    Frame f = frames.get(draw);
    if (f.status() != COMPLETE) { c.error(INCOMPLETE); return null; }
    Storage rgba = f.color.storage(), depth = f.depth == null ? null : f.depth.storage();
    Storage stencil = f.stencil == null ? null : f.stencil.storage();
    for (int i = 0; i < rgba.colors.length; i++) {
      // A texture may be attached to multiple framebuffers. Only the color plane belongs to the texture.
      Surface color = rgba.colors[i], s = new Surface();
      s.width = color.width;
      s.height = color.height;
      s.pixels = color.pixels;
      s.sampleX = color.sampleX;
      s.sampleY = color.sampleY;
      s.depth = depth == null ? null : depth.depths[i];
      s.hasDepth = depth != null;
      s.stencil = stencil == null ? null : stencil.stencils[i];
      s.hasStencil = stencil != null;
      Object result = SoftwareEgl.draw(c, s, name, a);
      if (result != null) return result;
    }
    return null;
  }

  private void blit(Context c, Surface src, Surface dst, Object[] a) {
    Frame from = frames.get(read), to = frames.get(draw);
    if (from != null && from.status() != COMPLETE || to != null && to.status() != COMPLETE) {
      c.error(INCOMPLETE);
      return;
    }
    if (to != null) {
      Storage color = to.color.storage();
      if (color.samples != 0) { c.error(OPERATION); return; }
      dst = color.colors[0];
    }
    Surface[] samples = from == null ? new Surface[]{src} : from.color.storage().colors;
    src = samples[0];
    int x0 = (int) a[0], y0 = (int) a[1], x1 = (int) a[2], y1 = (int) a[3];
    int u0 = (int) a[4], v0 = (int) a[5], u1 = (int) a[6], v1 = (int) a[7];
    if (src == dst || samples.length > 1 && (x0 != u0 || y0 != v0 || x1 != u1 || y1 != v1)) {
      c.error(OPERATION);
      return;
    }
    if (x0 == x1 || y0 == y1 || u0 == u1 || v0 == v1) return;
    double dx = ((double) x1-x0) / ((double) u1-u0), dy = ((double) y1-y0) / ((double) v1-v0);
    for (int v = Math.max(0, Math.min(v0,v1)); v < Math.min(dst.height, Math.max(v0,v1)); v++) {
      int y = (int) Math.floor(y0 + (v+0.5-v0)*dy);
      if (y < 0 || y >= src.height || c.scissor && (v < c.y || v >= (long)c.y+c.h)) continue;
      for (int u = Math.max(0, Math.min(u0,u1)); u < Math.min(dst.width, Math.max(u0,u1)); u++) {
        int x = (int) Math.floor(x0 + (u+0.5-u0)*dx);
        if (x < 0 || x >= src.width || c.scissor && (u < c.x || u >= (long)c.x+c.w)) continue;
        int index = (src.height-1-y)*src.width+x;
        int color = src.pixels[index];
        if (samples.length > 1) {
          color = 0;
          for (int shift = 0; shift < 32; shift += 8) {
            int sum = samples.length / 2;
            for (Surface sample : samples) sum += sample.pixels[index] >>> shift & 255;
            color |= (sum / samples.length) << shift;
          }
        }
        dst.pixels[(dst.height-1-v)*dst.width+u] = color;
      }
    }
  }
}
