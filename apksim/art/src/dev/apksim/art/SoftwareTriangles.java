package dev.apksim.art;

import java.nio.Buffer;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.nio.IntBuffer;
import java.nio.ShortBuffer;
import java.util.Arrays;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Software ES 2.0/3.0 rasterizer: client arrays, VBOs/EBOs/VAOs, matrix/vec/sampler uniforms,
 * depth and stencil testing, blending, backface culling, and 2D or external texture sampling.
 * Contexts in an EGL share group share shaders, programs, buffers and textures, but keep bindings and VAOs private.
 */
final class SoftwareTriangles implements Gles.Target {
  // Bound guest-controlled transfers before allocating host arrays (also checked by the ARM bridge).
  static final int MAX_IDS = 65536, MAX_BUFFER = 64 << 20, MAX_VERTICES = 4 << 20;
  private static final int INVALID_ENUM = 0x500, INVALID_VALUE = 0x501, INVALID_OPERATION = 0x502;
  private static final int VERTEX = 0x8b31, FRAGMENT = 0x8b30, ATTRIBUTES = 16, TEXTURE_UNITS = 16;
  private static final int ARRAY_BUFFER = 0x8892, ELEMENT_ARRAY_BUFFER = 0x8893, TEXTURE_2D = 0xde1, TEXTURE_EXTERNAL = 0x8d65;

  /** Native guest client pointer (when VBO is unbound in ARM64 GL). */
  record NativeClient(ArmMemory mem, long address) {}

  private static final class Shader {
    final int id, type;
    String source = "", log = "";
    SimpleShader.Vertex vertex;
    SimpleShader.Fragment fragment;
    int references;
    boolean deleted;
    Shader(int id, int type) { this.id = id; this.type = type; }
    boolean compiled() { return vertex != null || fragment != null; }
    void compile() {
      vertex = null;
      fragment = null;
      log = "";
      try {
        SimpleShader shader = new SimpleShader(source);
        if (type == VERTEX) vertex = shader.vertex();
        else fragment = shader.fragment();
      } catch (IllegalArgumentException e) { log = e.getMessage(); }
    }
  }

  private static final class Uniform {
    final int location;
    final String type; // mat4, vec4 or a sampler
    final float[] mat;
    final float[] vec;
    int intVal, remaining = 1;
    int glType() {
      return switch (type) {
        case "mat4" -> 0x8b5c;
        case "vec4" -> 0x8b52;
        case "samplerExternalOES" -> 0x8d66;
        case "sampler2D" -> 0x8b5e;
        default -> throw new AssertionError(type);
      };
    }
    int argb;
    Uniform(int location, String type) {
      this.location = location;
      this.type = type;
      mat = "mat4".equals(type) ? new float[16] : null;
      vec = "vec4".equals(type) ? new float[4] : null;
    }
  }

  private static final class Executable {
    final SimpleShader.Vertex vertex;
    final SimpleShader.Fragment fragment;
    final Map<String, Integer> attribs = new LinkedHashMap<>();
    final SimpleShader.Attr[] attributes; // active indices are independent of bound locations
    final Map<String, Uniform> uniformsByName = new LinkedHashMap<>();
    final Uniform[] uniforms;
    final int posLoc, uvLoc, colorLoc;
    final Uniform[] matUniforms;
    final Uniform colorUniform, uvMatrix;
    final Uniform[] samplers;
    final java.util.List<String> active = new java.util.ArrayList<>();

    Executable(SimpleShader.Vertex vertex, SimpleShader.Fragment fragment, Map<String, Integer> bindings) {
      this.vertex = vertex;
      this.fragment = fragment;
      attributes = vertex.inputs().values().toArray(SimpleShader.Attr[]::new);
      boolean[] used = new boolean[ATTRIBUTES];
      for (SimpleShader.Attr a : attributes) {
        int loc = a.location() >= 0 ? a.location() : bindings.getOrDefault(a.name(), -1);
        if (loc >= ATTRIBUTES || loc >= 0 && used[loc]) throw new IllegalArgumentException("Invalid or duplicate attribute location");
        if (loc >= 0) { attribs.put(a.name(), loc); used[loc] = true; }
      }
      for (SimpleShader.Attr a : attributes) {
        if (attribs.containsKey(a.name())) continue;
        int free = 0;
        while (free < ATTRIBUTES && used[free]) free++;
        if (free >= ATTRIBUTES) throw new IllegalArgumentException("Too many vertex attributes");
        attribs.put(a.name(), free);
        used[free] = true;
      }
      posLoc = attribs.get(vertex.attribute());
      uvLoc = vertex.uvAttr() == null ? -1 : attribs.get(vertex.uvAttr().name());
      colorLoc = vertex.colorAttr() == null ? -1 : attribs.get(vertex.colorAttr().name());

      int nextLoc = 0;
      for (String name : vertex.uniforms()) {
        Uniform u = new Uniform(nextLoc++, "mat4");
        uniformsByName.put(name, u);
      }
      for (var entry : fragment.uniforms().entrySet()) {
        if (uniformsByName.containsKey(entry.getKey())) throw new IllegalArgumentException("Incompatible uniform " + entry.getKey());
        Uniform u = new Uniform(nextLoc++, entry.getValue());
        uniformsByName.put(entry.getKey(), u);
      }
      uniforms = uniformsByName.values().toArray(Uniform[]::new);
      // Array elements have consecutive locations but glGetActiveUniform describes the array once.
      for (String name : uniformsByName.keySet()) {
        int bracket = name.indexOf('[');
        if (bracket < 0) {
          if (uniformsByName.containsKey(name + "[0]")) throw new IllegalArgumentException("Incompatible uniform " + name);
          active.add(name);
        } else if (name.endsWith("[0]")) {
          active.add(name);
          String base = name.substring(0, bracket);
          int count = 1;
          while (uniformsByName.containsKey(base + "[" + count + "]")) count++;
          int start = uniformsByName.get(name).location;
          for (int i = 0; i < count; i++) uniforms[start + i].remaining = count - i;
        }
      }
      matUniforms = new Uniform[vertex.matrices().size()];
      for (int i = 0; i < matUniforms.length; i++) matUniforms[i] = uniformsByName.get(vertex.matrices().get(i));
      uvMatrix = vertex.uvTransform() == null ? null : uniformsByName.get(vertex.uvTransform().matrix());
      colorUniform = fragment.colorUniform() == null ? null : uniformsByName.get(fragment.colorUniform());
      samplers = fragment.uvVarying() == null ? null : new Uniform[fragment.terms().size()];
      for (int i = 0; i < fragment.terms().size(); i++) {
        var term = fragment.terms().get(i);
        if (term.kind() == SimpleShader.Term.Kind.TEXTURE) {
          if (!term.varying().equals(vertex.uvVarying())) throw new IllegalArgumentException("Missing UV varying " + term.varying());
          samplers[i] = uniformsByName.get(term.name());
        } else if (term.kind() == SimpleShader.Term.Kind.VARYING_COLOR && !term.name().equals(vertex.colorVarying()))
          throw new IllegalArgumentException("Missing color varying " + term.name());
      }
    }
  }

  private static final class Program {
    final int id;
    Shader vertex, fragment;
    final Map<String, Integer> bindings = new HashMap<>();
    Executable linked;
    String log = "";
    boolean deleted;
    int users;
    Program(int id) { this.id = id; }
    void link() {
      if (vertex == null || fragment == null || !vertex.compiled() || !fragment.compiled()) {
        log = "A compiled vertex shader and fragment shader are required";
        linked = null;
        return;
      }
      String fragUv = fragment.fragment.uvVarying();
      if (fragUv != null && !fragUv.equals(vertex.vertex.uvVarying())) {
        log = "Fragment varying " + fragUv + " is not written by vertex shader";
        linked = null;
        return;
      }
      String fragCol = fragment.fragment.colorVarying();
      if (fragCol != null && (!fragCol.equals(vertex.vertex.colorVarying()) || fragment.fragment.inputs().get(fragCol) != vertex.vertex.colorVaryingComponents())) {
        log = "Fragment varying " + fragCol + " is not written by vertex shader";
        linked = null;
        return;
      }
      try {
        linked = new Executable(vertex.vertex, fragment.fragment, bindings);
        log = "";
      } catch (IllegalArgumentException e) {
        log = e.getMessage();
        linked = null;
      }
    }
  }

  private static final class BufferObj {
    final int id;
    byte[] data = new byte[0];
    int mappedSize, access;
    ArmMemory memory;
    long base;
    BufferObj(int id) { this.id = id; }

    void unmap() {
      if (memory != null) memory.releaseShared(base);
      memory = null;
      mappedSize = 0;
    }

    // Map the actual store. A GL name can be rebound, even in another sharing context,
    // between map and unmap, so the mapping belongs to the buffer itself.
    Object map(SoftwareEgl.Context c, Object[] a) {
      long off = ((Number) a[1]).longValue(), size = ((Number) a[2]).longValue();
      int flags = (int) a[3];
      if (off < 0 || size < 0 || off > data.length - size || (flags & ~0x3f) != 0) return error(c, INVALID_VALUE);
      if (mappedSize != 0 || size == 0 || (flags & 3) == 0
          || (flags & 1) != 0 && (flags & 0x2c) != 0 // read with invalidate or unsynchronized
          || (flags & 2) == 0 && (flags & 0x10) != 0) return error(c, INVALID_OPERATION);
      if (a.length > 4) {
        ArmMemory mem = (ArmMemory) a[4];
        try { base = mem.allocateShared(data); }
        catch (IllegalArgumentException exhausted) { return error(c, 0x505); }
        memory = mem;
      }
      mappedSize = (int) size;
      access = flags;
      return memory == null ? ByteBuffer.wrap(data, (int) off, (int) size).slice().order(ByteOrder.nativeOrder()) : base + off;
    }
  }

  private static final class TextureObj {
    final int id;
    int target, width, height;
    int[] pixels; // ARGB. 2D textures share a top-down surface with framebuffer attachments.
    final GlFramebuffers.Storage storage = new GlFramebuffers.Storage();
    boolean immutable;

    void allocate(int w, int h, int format) {
      width = w;
      height = h;
      storage.allocate(w, h, 0, 0x8058);
      storage.renderable = format == 0x1908 || format == 0x8058;
      pixels = storage.colors[0].pixels;
    }
    int row(int y) { return target == TEXTURE_2D ? height - 1 - y : y; }
    int minFilter = 0x2703; // GL_NEAREST_MIPMAP_LINEAR
    int magFilter = 0x2601; // GL_LINEAR
    int wrapS = 0x2901; // GL_REPEAT
    int wrapT = 0x2901; // GL_REPEAT
    TextureObj(int id) { this.id = id; }

    private static int wrap(int mode, double coord, int size) {
      if (size <= 1) return 0;
      if (mode == 0x812f) { // GL_CLAMP_TO_EDGE
        int i = (int) Math.floor(coord);
        return Math.max(0, Math.min(size - 1, i));
      }
      if (mode == 0x8370) { // GL_MIRRORED_REPEAT
        int period = size * 2;
        int m = Math.floorMod((int) Math.floor(coord), period);
        return m < size ? m : period - 1 - m;
      }
      return Math.floorMod((int) Math.floor(coord), size); // GL_REPEAT
    }

    int sample(double u, double v) {
      if (pixels == null || width <= 0 || height <= 0) return 0xff000000;
      boolean linear = magFilter == 0x2601 || magFilter == 0x2701 || magFilter == 0x2703;
      if (!linear) {
        int x = wrap(wrapS, u * width, width);
        int y = wrap(wrapT, v * height, height);
        return pixels[row(y) * width + x];
      }
      double sx = u * width - 0.5, sy = v * height - 0.5;
      int x0 = (int) Math.floor(sx), y0 = (int) Math.floor(sy);
      double fx = sx - x0, fy = sy - y0;
      int ix0 = wrap(wrapS, x0, width), ix1 = wrap(wrapS, x0 + 1, width);
      int iy0 = wrap(wrapT, y0, height), iy1 = wrap(wrapT, y0 + 1, height);
      iy0 = row(iy0); iy1 = row(iy1);
      int c00 = pixels[iy0 * width + ix0], c10 = pixels[iy0 * width + ix1];
      int c01 = pixels[iy1 * width + ix0], c11 = pixels[iy1 * width + ix1];
      int out = 0;
      for (int shift = 24; shift >= 0; shift -= 8) {
        double top = ((c00 >>> shift) & 255) * (1 - fx) + ((c10 >>> shift) & 255) * fx;
        double bot = ((c01 >>> shift) & 255) * (1 - fx) + ((c11 >>> shift) & 255) * fx;
        int val = (int) Math.round(top * (1 - fy) + bot * fy);
        out |= Math.max(0, Math.min(255, val)) << shift;
      }
      return out;
    }
  }

  private static final java.util.concurrent.atomic.AtomicLong nextFence = new java.util.concurrent.atomic.AtomicLong();

  private static final class Objects {
    final java.util.Set<Long> fences = new java.util.HashSet<>();
    int serial, contexts;
    final Map<Integer, Shader> shaders = new HashMap<>();
    final Map<Integer, Program> programs = new HashMap<>();
    final Map<Integer, BufferObj> buffers = new HashMap<>();
    final Map<Integer, TextureObj> textures = new HashMap<>();

    void release(Shader s) {
      if (s != null && --s.references == 0 && s.deleted) shaders.remove(s.id);
    }

    void collect(Program p) {
      if (p.deleted && p.users == 0) {
        programs.remove(p.id);
        release(p.vertex);
        release(p.fragment);
      }
    }
  }

  private static final class Array {
    final FloatBuffer client;
    final BufferObj vbo;
    final NativeClient nativeClient;
    final int size, type, byteOffset, byteStride;
    final boolean normalized;

    Array(FloatBuffer values, int size, int floatStride) {
      this.client = values;
      this.vbo = null;
      this.nativeClient = null;
      this.size = size;
      this.type = 0x1406;
      this.byteOffset = 0;
      this.byteStride = floatStride * 4;
      this.normalized = false;
    }

    Array(BufferObj vbo, NativeClient nativeClient, int size, int type, boolean normalized, int byteStride, int byteOffset) {
      this.client = null;
      this.vbo = vbo;
      this.nativeClient = nativeClient;
      this.size = size;
      this.type = type;
      this.normalized = normalized;
      int elemBytes = type == 0x1401 ? 1 : 4;
      this.byteStride = byteStride == 0 ? size * elemBytes : byteStride;
      this.byteOffset = byteOffset;
    }

    boolean covers(long index) {
      if (index < 0) return false;
      if (client != null) return index * (byteStride / 4) + size <= client.remaining();
      int elemBytes = type == 0x1401 ? 1 : 4;
      long end = byteOffset + index * byteStride + (long) size * elemBytes;
      if (vbo != null) return vbo.mappedSize == 0 && end <= vbo.data.length;
      return nativeClient != null && nativeClient.address != 0 && end <= Integer.MAX_VALUE;
    }

    double value(int index, int component) {
      if (component >= size) return component == 3 ? 1 : 0;
      if (client != null) return client.get(client.position() + index * (byteStride / 4) + component);
      int elemBytes = type == 0x1401 ? 1 : 4;
      int at = byteOffset + index * byteStride + component * elemBytes;
      if (vbo != null) {
        if (type == 0x1401) {
          int b = vbo.data[at] & 255;
          return normalized ? b / 255.0 : b;
        }
        int bits = (vbo.data[at] & 255) | (vbo.data[at + 1] & 255) << 8
            | (vbo.data[at + 2] & 255) << 16 | (vbo.data[at + 3] & 255) << 24;
        return Float.intBitsToFloat(bits);
      }
      long addr = nativeClient.address + at;
      if (type == 0x1401) {
        int b = (int) nativeClient.mem.read(addr, 1) & 255;
        return normalized ? b / 255.0 : b;
      }
      return Float.intBitsToFloat((int) nativeClient.mem.read(addr, 4));
    }
  }

  private static final class Vao {
    final Array[] arrays = new Array[ATTRIBUTES];
    final boolean[] enabled = new boolean[ATTRIBUTES];
    int elementArrayBuffer;
  }

  private final Objects objects;
  private final Vao defaultVao = new Vao();
  private final Map<Integer, Vao> vaos = new HashMap<>();
  private int vaoSerial;
  private Vao currentVao = defaultVao;
  private int arrayBuffer;
  private int activeTexture;
  private final int[] boundTextures = new int[TEXTURE_UNITS];
  private final int[] boundExternal = new int[TEXTURE_UNITS];
  private Program program;
  private Executable executable;

  SoftwareTriangles(SoftwareTriangles other) {
    objects = other == null ? new Objects() : other.objects;
    synchronized (objects) { objects.contexts++; }
  }

  void release() {
    synchronized (objects) {
      use(null);
      if (--objects.contexts == 0) for (BufferObj buffer : objects.buffers.values()) buffer.unmap();
    }
  }

  int current() { return program == null ? 0 : program.id; }
  int arrayBuffer() { return arrayBuffer; }
  int elementArrayBuffer() { return currentVao.elementArrayBuffer; }
  int activeTexture() { return activeTexture; }
  int boundTexture() { return boundTextures[activeTexture]; }
  int boundExternalTexture() { return boundExternal[activeTexture]; }

  private void use(Program next) {
    if (program != next) {
      if (program != null) { program.users--; objects.collect(program); }
      if (next != null) next.users++;
      program = next;
    }
    executable = next == null ? null : next.linked;
  }

  private static void status(Object[] a, int value) { status(a, 2, value); }
  private static void status(Object[] a, int index, int value) {
    if (a[index] instanceof IntBuffer buffer && buffer.hasRemaining()) buffer.put(buffer.position(), value);
    else if (a[index] instanceof int[] out && (int) a[index+1] >= 0 && (int) a[index+1] < out.length) out[(int) a[index+1]] = value;
    else throw new Vm.Thrown(new IllegalArgumentException("short GL status buffer"));
  }

  static void writeIds(Object[] a, int n, int[] ids) {
    if (a[1] instanceof IntBuffer buf) {
      if (buf.remaining() < n) throw new Vm.Thrown(new IllegalArgumentException("short GL id buffer"));
      for (int i = 0; i < n; i++) buf.put(buf.position() + i, ids[i]);
    } else if (a[1] instanceof int[] out) {
      int off = (int) a[2];
      if (off < 0 || off > out.length - n) throw new Vm.Thrown(new IllegalArgumentException("short GL id array"));
      System.arraycopy(ids, 0, out, off, n);
    } else throw new Vm.Thrown(new IllegalArgumentException("invalid GL id destination"));
  }

  static int[] readIds(Object[] a, int n) {
    int[] ids = new int[n];
    if (a[1] instanceof IntBuffer buf) {
      if (buf.remaining() < n) throw new Vm.Thrown(new IllegalArgumentException("short GL id buffer"));
      for (int i = 0; i < n; i++) ids[i] = buf.get(buf.position() + i);
    } else if (a[1] instanceof int[] in) {
      int off = (int) a[2];
      if (off < 0 || off > in.length - n) throw new Vm.Thrown(new IllegalArgumentException("short GL id array"));
      System.arraycopy(in, off, ids, 0, n);
    } else throw new Vm.Thrown(new IllegalArgumentException("invalid GL id source"));
    return ids;
  }

  private static byte[] copyBytes(Object bufferObj, int size) {
    byte[] out = new byte[size];
    if (bufferObj == null || size == 0) return out;
    if (bufferObj instanceof byte[] raw) {
      System.arraycopy(raw, 0, out, 0, Math.min(size, raw.length));
      return out;
    }
    if (bufferObj instanceof ByteBuffer bb) {
      ByteBuffer dup = bb.duplicate();
      dup.get(out, 0, Math.min(size, dup.remaining()));
      return out;
    }
    ByteBuffer dst = ByteBuffer.wrap(out).order(ByteOrder.nativeOrder());
    if (bufferObj instanceof FloatBuffer fb) {
      FloatBuffer dup = fb.duplicate();
      int count = Math.min(size / 4, dup.remaining());
      for (int i = 0; i < count; i++) dst.putFloat(dup.get());
      return out;
    }
    if (bufferObj instanceof ShortBuffer sb) {
      ShortBuffer dup = sb.duplicate();
      int count = Math.min(size / 2, dup.remaining());
      for (int i = 0; i < count; i++) dst.putShort(dup.get());
      return out;
    }
    if (bufferObj instanceof IntBuffer ib) {
      IntBuffer dup = ib.duplicate();
      int count = Math.min(size / 4, dup.remaining());
      for (int i = 0; i < count; i++) dst.putInt(dup.get());
      return out;
    }
    throw new IllegalArgumentException("unsupported GL buffer type " + bufferObj.getClass().getName());
  }

  private static int length(String text) { return text.isEmpty() ? 0 : text.length() + 1; }
  private static Object error(SoftwareEgl.Context c, int code) { c.error(code); return null; }

  private BufferObj boundBuffer(int target) {
    int id = target == ARRAY_BUFFER ? arrayBuffer : target == ELEMENT_ARRAY_BUFFER ? currentVao.elementArrayBuffer : -1;
    return id <= 0 ? null : objects.buffers.get(id);
  }

  private boolean bindTexture(int target, int id) {
    if (id != 0) {
      TextureObj tex = objects.textures.computeIfAbsent(id, TextureObj::new);
      if (tex.target != 0 && tex.target != target) return false;
      if (tex.target == 0 && target == TEXTURE_EXTERNAL) {
        tex.wrapS = tex.wrapT = 0x812f; // GL_CLAMP_TO_EDGE
        tex.minFilter = 0x2601;
      }
      tex.target = target;
    }
    (target == TEXTURE_EXTERNAL ? boundExternal : boundTextures)[activeTexture] = id;
    return true;
  }

  /** SurfaceTexture binds to the active unit, independently of its 2D binding. */
  @Override public boolean external(int id, Textures.Frame frame) {
    synchronized (objects) {
      if (id == 0 || !bindTexture(TEXTURE_EXTERNAL, id)) return false;
      if (frame != null) {
        TextureObj tex = objects.textures.get(id);
        tex.width = frame.width();
        tex.height = frame.height();
        tex.pixels = frame.pixels();
      }
      return true;
    }
  }

  @Override public boolean image(int target, Textures.Frame frame) {
    synchronized (objects) {
      if (target == TEXTURE_EXTERNAL) return external(boundExternalTexture(), frame);
      TextureObj texture = currentTexture();
      if (texture == null || texture.immutable) return false;
      int w = frame.width(), h = frame.height();
      texture.allocate(w, h, 0x8058);
      for (int y = 0; y < h; y++) System.arraycopy(frame.pixels(), y * w, texture.pixels, texture.row(y) * w, w);
      return true;
    }
  }

  @Override public void deleteTexture(int id) {
    synchronized (objects) {
      objects.textures.remove(id);
      for (int u = 0; u < TEXTURE_UNITS; u++) {
        if (boundTextures[u] == id) boundTextures[u] = 0;
        if (boundExternal[u] == id) boundExternal[u] = 0;
      }
    }
  }

  GlFramebuffers.Storage attachment(int id) {
    synchronized (objects) {
      TextureObj texture = objects.textures.get(id);
      return texture == null || texture.target != TEXTURE_2D ? null : texture.storage;
    }
  }

  private TextureObj currentTexture() {
    int id = boundTextures[activeTexture];
    return id <= 0 ? null : objects.textures.get(id);
  }

  Object gl(SoftwareEgl.Context c, SoftwareEgl.Surface surface, String name, Object[] a) {
    synchronized (objects) {
      switch (name) {
        case "glCreateShader" -> {
          int type = (int) a[0];
          if (type != VERTEX && type != FRAGMENT) { c.error(INVALID_ENUM); return 0; }
          int id = ++objects.serial;
          objects.shaders.put(id, new Shader(id, type));
          return id;
        }
        case "glCreateProgram" -> {
          int id = ++objects.serial;
          objects.programs.put(id, new Program(id));
          return id;
        }
        case "glIsShader" -> { return objects.shaders.containsKey((int) a[0]) ? 1 : 0; }
        case "glIsProgram" -> { return objects.programs.containsKey((int) a[0]) ? 1 : 0; }
        case "glShaderSource", "glCompileShader", "glGetShaderInfoLog", "glGetShaderiv", "glDeleteShader" -> {
          int id = (int) a[0];
          if (id == 0 && name.equals("glDeleteShader")) return null;
          Shader s = objects.shaders.get(id);
          if (s == null) return error(c, objects.programs.containsKey(id) ? INVALID_OPERATION : INVALID_VALUE);
          switch (name) {
            case "glShaderSource" -> s.source = (String) java.util.Objects.requireNonNull(a[1]);
            case "glCompileShader" -> s.compile();
            case "glGetShaderInfoLog" -> { return s.log; }
            case "glGetShaderiv" -> {
              int value = switch ((int) a[1]) {
                case 0x8b4f -> s.type;
                case 0x8b80 -> s.deleted ? 1 : 0;
                case 0x8b81 -> s.compiled() ? 1 : 0;
                case 0x8b84 -> length(s.log);
                case 0x8b88 -> length(s.source);
                default -> -1;
              };
              if (value < 0) c.error(INVALID_ENUM); else status(a, value);
            }
            case "glDeleteShader" -> {
              s.deleted = true;
              if (s.references == 0) objects.shaders.remove(id);
            }
          }
        }
        case "glAttachShader", "glDetachShader", "glLinkProgram", "glUseProgram", "glDeleteProgram", "glBindAttribLocation",
            "glGetProgramiv", "glGetProgramInfoLog", "glGetActiveAttrib", "glGetActiveUniform", "glGetAttribLocation", "glGetUniformLocation" -> {
          int id = (int) a[0];
          if (id == 0 && name.equals("glUseProgram")) { use(null); return null; }
          if (id == 0 && name.equals("glDeleteProgram")) return null;
          Program p = objects.programs.get(id);
          if (p == null) {
            c.error(objects.shaders.containsKey(id) ? INVALID_OPERATION : INVALID_VALUE);
            return name.endsWith("Location") && !name.startsWith("glBind") ? -1 : null;
          }
          switch (name) {
            case "glAttachShader", "glDetachShader" -> {
              Shader s = objects.shaders.get((int) a[1]);
              if (s == null) return error(c, INVALID_VALUE);
              Shader old = s.type == VERTEX ? p.vertex : p.fragment;
              boolean attach = name.equals("glAttachShader");
              if (attach ? old != null : old != s) return error(c, INVALID_OPERATION);
              if (attach) s.references++; else objects.release(s);
              if (s.type == VERTEX) p.vertex = attach ? s : null;
              else p.fragment = attach ? s : null;
            }
            case "glBindAttribLocation" -> {
              int index = (int) a[1];
              String attribute = (String) a[2];
              if (index < 0 || index >= ATTRIBUTES) c.error(INVALID_VALUE);
              else if (attribute.startsWith("gl_")) c.error(INVALID_OPERATION);
              else p.bindings.put(attribute, index);
            }
            case "glLinkProgram" -> {
              p.link();
              if (program == p && p.linked != null) executable = p.linked;
            }
            case "glGetProgramInfoLog" -> { return p.log; }
            case "glGetActiveAttrib", "glGetActiveUniform" -> {
              int index = (int) a[1];
              if (p.linked == null || index < 0) return error(c, INVALID_VALUE);
              String variable;
              int size, type;
              if (name.equals("glGetActiveAttrib")) {
                if (index >= p.linked.attributes.length) return error(c, INVALID_VALUE);
                SimpleShader.Attr attr = p.linked.attributes[index];
                variable = attr.name();
                size = 1;
                type = 0x8b50 + attr.components() - 2; // GL_FLOAT_VEC2 through GL_FLOAT_VEC4
              } else {
                if (index >= p.linked.active.size()) return error(c, INVALID_VALUE);
                variable = p.linked.active.get(index);
                Uniform u = p.linked.uniformsByName.get(variable);
                size = u.remaining;
                type = u.glType();
              }
              if (a.length == 11) {
                int capacity = (int) a[2], start = (int) a[10];
                byte[] bytes = (byte[]) a[9];
                if (capacity < 0) return error(c, INVALID_VALUE);
                if (start < 0 || start > bytes.length - capacity) throw new Vm.Thrown(new IllegalArgumentException("short variable name buffer"));
                int written = Math.min(variable.length(), Math.max(0, capacity - 1));
                for (int i = 0; i < written; i++) bytes[start + i] = (byte) variable.charAt(i);
                if (capacity > 0) bytes[start + written] = 0;
                if (a[3] != null) status(a, 3, written);
                status(a, 5, size);
                status(a, 7, type);
                return null;
              }
              status(a, 2, size);
              status(a, a.length == 4 ? 3 : 4, type);
              return variable;
            }
            case "glGetProgramiv" -> {
              int value = switch ((int) a[1]) {
                case 0x8b80 -> p.deleted ? 1 : 0;
                case 0x8b82 -> p.linked != null ? 1 : 0;
                case 0x8b84 -> length(p.log);
                case 0x8b85 -> (p.vertex != null ? 1 : 0) + (p.fragment != null ? 1 : 0);
                case 0x8b86 -> p.linked != null ? p.linked.active.size() : 0;
                case 0x8741 -> 0; // no program binary formats
                case 0x8b89 -> p.linked != null ? p.linked.attribs.size() : 0;
                case 0x8b8a -> p.linked == null ? 0 : p.linked.attribs.keySet().stream().mapToInt(SoftwareTriangles::length).max().orElse(0);
                case 0x8b87 -> p.linked == null ? 0 : p.linked.active.stream().mapToInt(SoftwareTriangles::length).max().orElse(0);
                default -> -1;
              };
              if (value < 0) c.error(INVALID_ENUM); else status(a, value);
            }
            case "glGetAttribLocation", "glGetUniformLocation" -> {
              if (p.linked == null) { c.error(INVALID_OPERATION); return -1; }
              if (name.equals("glGetAttribLocation")) return p.linked.attribs.getOrDefault(a[1], -1);
              Uniform u = p.linked.uniformsByName.get(a[1]);
              if (u == null) u = p.linked.uniformsByName.get(a[1] + "[0]");
              return u == null ? -1 : u.location;
            }
            case "glUseProgram" -> {
              if (p.linked == null) return error(c, INVALID_OPERATION);
              use(p);
            }
            case "glDeleteProgram" -> { p.deleted = true; objects.collect(p); }
          }
        }
        case "glUniform1i", "glUniform1iv" -> {
          int location = (int) a[0];
          if (executable == null) return error(c, INVALID_OPERATION);
          if (location == -1) return null;
          if (location < 0 || location >= executable.uniforms.length) return error(c, INVALID_OPERATION);
          Uniform u = executable.uniforms[location];
          if (!"sampler2D".equals(u.type) && !"samplerExternalOES".equals(u.type)) return error(c, INVALID_OPERATION);
          if (name.equals("glUniform1i")) {
            int val = (int) a[1];
            if (val < 0 || val >= TEXTURE_UNITS) return error(c, INVALID_VALUE);
            u.intVal = val;
          } else {
            int count = (int) a[1];
            if (count == 0) return null;
            if (count < 0 || count > u.remaining) return error(c, count < 0 ? INVALID_VALUE : INVALID_OPERATION);
            int[] values = readIds(java.util.Arrays.copyOfRange(a, 1, a.length), count);
            for (int val : values) if (val < 0 || val >= TEXTURE_UNITS) return error(c, INVALID_VALUE);
            for (int i = 0; i < count; i++) executable.uniforms[location + i].intVal = values[i];
          }
        }
        case "glUniform4f", "glUniform4fv" -> {
          int location = (int) a[0];
          if (executable == null) return error(c, INVALID_OPERATION);
          if (location == -1) return null;
          if (location < 0 || location >= executable.uniforms.length) return error(c, INVALID_OPERATION);
          Uniform u = executable.uniforms[location];
          if (!"vec4".equals(u.type)) return error(c, INVALID_OPERATION);
          float r, g, b, al;
          if (name.equals("glUniform4f")) {
            r = Gfx.f(a[1]); g = Gfx.f(a[2]); b = Gfx.f(a[3]); al = Gfx.f(a[4]);
          } else {
            int count = (int) a[1];
            if (count == 0) return null;
            if (count != 1) return error(c, count < 0 ? INVALID_VALUE : INVALID_OPERATION);
            FloatBuffer values = a[2] instanceof FloatBuffer f ? f.duplicate() : FloatBuffer.wrap((float[]) a[2]).position((int) a[3]);
            if (values.remaining() < 4) throw new Vm.Thrown(new IllegalArgumentException("short color buffer"));
            r = values.get(); g = values.get(); b = values.get(); al = values.get();
          }
          u.vec[0] = r; u.vec[1] = g; u.vec[2] = b; u.vec[3] = al;
          u.argb = SimpleShader.color(r, g, b, al);
        }
        case "glUniformMatrix4fv" -> {
          int location = (int) a[0], count = (int) a[1];
          boolean transpose = (int) a[2] != 0;
          if (executable == null) return error(c, INVALID_OPERATION);
          if (location == -1) return null;
          if (count < 0) return error(c, INVALID_VALUE);
          if (count == 0) return null;
          if (count != 1 || location < 0 || location >= executable.uniforms.length) return error(c, INVALID_OPERATION);
          Uniform u = executable.uniforms[location];
          if (!"mat4".equals(u.type)) return error(c, INVALID_OPERATION);
          FloatBuffer values = a[3] instanceof FloatBuffer f ? f.duplicate()
              : FloatBuffer.wrap((float[]) a[3]).position(a.length > 4 ? (int) a[4] : 0);
          if (values.remaining() < 16) throw new Vm.Thrown(new IllegalArgumentException("short matrix buffer"));
          float[] tmp = new float[16];
          values.get(tmp);
          if (transpose) {
            for (int r = 0; r < 4; r++) for (int col = 0; col < 4; col++) u.mat[col * 4 + r] = tmp[r * 4 + col];
          } else System.arraycopy(tmp, 0, u.mat, 0, 16);
        }
        // ---- VBO / EBO ----
        case "glGenBuffers" -> {
          int n = (int) a[0];
          if (n < 0 || n > MAX_IDS) return error(c, INVALID_VALUE);
          int[] ids = new int[n];
          for (int i = 0; i < n; i++) {
            int id = ++objects.serial;
            // glBindBuffer can have created this name, with a mapping of its own.
            while (objects.buffers.containsKey(id)) id = ++objects.serial;
            objects.buffers.put(id, new BufferObj(id));
            ids[i] = id;
          }
          writeIds(a, n, ids);
        }
        case "glDeleteBuffers" -> {
          int n = (int) a[0];
          if (n < 0 || n > MAX_IDS) return error(c, INVALID_VALUE);
          for (int id : readIds(a, n)) {
            if (id <= 0) continue;
            BufferObj deleted = objects.buffers.remove(id);
            if (deleted != null) deleted.unmap();
            if (arrayBuffer == id) arrayBuffer = 0;
            if (currentVao.elementArrayBuffer == id) currentVao.elementArrayBuffer = 0;
          }
        }
        case "glIsBuffer" -> { return objects.buffers.containsKey((int) a[0]) ? 1 : 0; }
        case "glBindBuffer" -> {
          int target = (int) a[0], id = (int) a[1];
          if (target != ARRAY_BUFFER && target != ELEMENT_ARRAY_BUFFER) return error(c, INVALID_ENUM);
          if (id != 0 && !objects.buffers.containsKey(id)) objects.buffers.put(id, new BufferObj(id));
          if (target == ARRAY_BUFFER) arrayBuffer = id;
          else currentVao.elementArrayBuffer = id;
        }
        case "glBufferData" -> {
          int target = (int) a[0], size = (int) a[1];
          if (target != ARRAY_BUFFER && target != ELEMENT_ARRAY_BUFFER) return error(c, INVALID_ENUM);
          if (size < 0) return error(c, INVALID_VALUE);
          if (size > MAX_BUFFER) return error(c, 0x505);
          BufferObj buf = boundBuffer(target);
          if (buf == null) return error(c, INVALID_OPERATION);
          buf.unmap();
          buf.data = copyBytes(a[2], size);
        }
        case "glBufferSubData" -> {
          int target = (int) a[0], off = (int) a[1], size = (int) a[2];
          if (target != ARRAY_BUFFER && target != ELEMENT_ARRAY_BUFFER) return error(c, INVALID_ENUM);
          if (off < 0 || size < 0) return error(c, INVALID_VALUE);
          BufferObj buf = boundBuffer(target);
          if (buf == null) return error(c, INVALID_OPERATION);
          if (buf.mappedSize != 0) return error(c, INVALID_OPERATION);
          if ((long) off + size > buf.data.length) return error(c, INVALID_VALUE);
          byte[] src = copyBytes(a[3], size);
          System.arraycopy(src, 0, buf.data, off, size);
        }
        case "glMapBufferRange", "glUnmapBuffer", "glFlushMappedBufferRange" -> {
          int target = (int) a[0];
          BufferObj buf = boundBuffer(target);
          if (target != ARRAY_BUFFER && target != ELEMENT_ARRAY_BUFFER) c.error(INVALID_ENUM);
          else if (buf == null) c.error(INVALID_OPERATION);
          else if (name.equals("glMapBufferRange")) return buf.map(c, a);
          else if (buf.mappedSize == 0) c.error(INVALID_OPERATION);
          else if (name.equals("glUnmapBuffer")) { buf.unmap(); return 1; }
          else {
            // Explicit flush needs no copy: the software renderer already sees every write.
            long off = ((Number) a[1]).longValue(), size = ((Number) a[2]).longValue();
            if ((buf.access & 0x10) == 0) c.error(INVALID_OPERATION);
            else if (off < 0 || size < 0 || off > buf.mappedSize - size) c.error(INVALID_VALUE);
          }
          return name.equals("glUnmapBuffer") ? 0 : null;
        }
        // Rendering completes synchronously. Fences are signaled when created and
        // can only be waited on or deleted within the same share group.
        case "glFenceSync" -> {
          if ((int) a[0] != 0x9117) { c.error(INVALID_ENUM); return 0L; }
          if ((int) a[1] != 0) { c.error(INVALID_VALUE); return 0L; }
          long sync = nextFence.incrementAndGet();
          objects.fences.add(sync);
          return sync;
        }
        case "glIsSync" -> { return objects.fences.contains((long) a[0]) ? 1 : 0; }
        case "glDeleteSync" -> {
          if ((long) a[0] != 0 && !objects.fences.remove((long) a[0])) return error(c, INVALID_VALUE);
        }
        case "glClientWaitSync" -> {
          if (!objects.fences.contains((long) a[0]) || ((int) a[1] & ~1) != 0) {
            c.error(INVALID_VALUE);
            return 0x911d; // GL_WAIT_FAILED
          }
          return 0x911a; // GL_ALREADY_SIGNALED
        }
        // ---- VAO (ES 3.0) ----
        case "glGenVertexArrays" -> {
          int n = (int) a[0];
          if (n < 0 || n > MAX_IDS) return error(c, INVALID_VALUE);
          int[] ids = new int[n];
          for (int i = 0; i < n; i++) {
            int id = ++vaoSerial;
            vaos.put(id, new Vao());
            ids[i] = id;
          }
          writeIds(a, n, ids);
        }
        case "glDeleteVertexArrays" -> {
          int n = (int) a[0];
          if (n < 0 || n > MAX_IDS) return error(c, INVALID_VALUE);
          for (int id : readIds(a, n)) {
            if (id <= 0) continue;
            Vao removed = vaos.remove(id);
            if (removed == currentVao) currentVao = defaultVao;
          }
        }
        case "glBindVertexArray" -> {
          int id = (int) a[0];
          if (id == 0) currentVao = defaultVao;
          else {
            Vao v = vaos.get(id);
            if (v == null) return error(c, INVALID_OPERATION);
            currentVao = v;
          }
        }
        case "glIsVertexArray" -> { return vaos.containsKey((int) a[0]) ? 1 : 0; }
        // ---- Textures ----
        case "glGenTextures" -> {
          int n = (int) a[0];
          if (n < 0 || n > MAX_IDS) return error(c, INVALID_VALUE);
          int[] ids = new int[n];
          for (int i = 0; i < n; i++) {
            int id;
            do id = ++objects.serial; while (objects.textures.containsKey(id));
            objects.textures.put(id, new TextureObj(id));
            ids[i] = id;
          }
          writeIds(a, n, ids);
        }
        case "glDeleteTextures" -> {
          int n = (int) a[0];
          if (n < 0 || n > MAX_IDS) return error(c, INVALID_VALUE);
          for (int id : readIds(a, n)) {
            if (id <= 0) continue;
            deleteTexture(id);
          }
        }
        case "glIsTexture" -> { return objects.textures.containsKey((int) a[0]) ? 1 : 0; }
        case "glActiveTexture" -> {
          int unit = (int) a[0] - 0x84c0;
          if (unit < 0 || unit >= TEXTURE_UNITS) return error(c, INVALID_ENUM);
          activeTexture = unit;
        }
        case "glBindTexture" -> {
          int target = (int) a[0], id = (int) a[1];
          if (target != TEXTURE_2D && target != TEXTURE_EXTERNAL) return error(c, INVALID_ENUM);
          if (!bindTexture(target, id)) return error(c, INVALID_OPERATION);
        }
        case "glTexParameteri", "glTexParameterf" -> {
          int target = (int) a[0], pname = (int) a[1];
          int param = name.equals("glTexParameterf") ? Math.round(Gfx.f(a[2])) : (int) a[2];
          if (target != TEXTURE_2D && target != TEXTURE_EXTERNAL) return error(c, INVALID_ENUM);
          TextureObj tex = target == TEXTURE_2D ? currentTexture() : objects.textures.get(boundExternalTexture());
          if (tex == null) return null;
          if (target == TEXTURE_EXTERNAL) {
            if ((pname == 0x2800 || pname == 0x2801) && param != 0x2600 && param != 0x2601) return error(c, INVALID_ENUM);
            if ((pname == 0x2802 || pname == 0x2803) && param != 0x812f) return error(c, INVALID_ENUM);
          }
          switch (pname) {
            case 0x2801 -> tex.minFilter = param;
            case 0x2800 -> tex.magFilter = param;
            case 0x2802 -> tex.wrapS = param;
            case 0x2803 -> tex.wrapT = param;
            default -> c.error(INVALID_ENUM);
          }
        }
        case "glTexStorage2D" -> {
          if ((int) a[0] != TEXTURE_2D) return error(c, INVALID_ENUM);
          int levels = (int) a[1], format = (int) a[2], w = (int) a[3], h = (int) a[4];
          if (w < 1 || h < 1 || w > 4096 || h > 4096 || levels < 1) return error(c, INVALID_VALUE);
          if (levels != 1 || format != 0x8058) return Platform.MISSING;
          TextureObj tex = currentTexture();
          if (tex == null || tex.immutable) return error(c, INVALID_OPERATION);
          tex.allocate(w, h, format);
          tex.immutable = true;
        }
        case "glTexImage2D" -> {
          int target = (int) a[0], level = (int) a[1], internal = (int) a[2],
              w = (int) a[3], h = (int) a[4], border = (int) a[5],
              format = (int) a[6], type = (int) a[7];
          if (target != TEXTURE_2D) return error(c, INVALID_ENUM);
          if (level < 0 || w < 0 || h < 0 || w > 4096 || h > 4096 || border != 0) return error(c, INVALID_VALUE);
          if (type != 0x1401) return Platform.MISSING;
          if (format != 0x1908 && format != 0x1907 && format != 0x1906 && format != 0x1909 && format != 0x190a)
            return Platform.MISSING;
          if (internal != format && !(internal == 0x8058 && format == 0x1908) && !(internal == 0x8051 && format == 0x1907))
            return Platform.MISSING;
          TextureObj tex = currentTexture();
          if (tex == null || tex.immutable) return error(c, INVALID_OPERATION);
          if (level > 0) return null; // mip levels > 0 ignored in level-0 sampler
          tex.allocate(w, h, format);
          if (a[8] != null && w > 0 && h > 0) uploadTexture(tex, 0, 0, w, h, format, c.unpackAlignment, a[8]);
        }
        case "glTexSubImage2D" -> {
          int target = (int) a[0], level = (int) a[1], xoff = (int) a[2], yoff = (int) a[3],
              w = (int) a[4], h = (int) a[5], format = (int) a[6], type = (int) a[7];
          if (target != TEXTURE_2D) return error(c, INVALID_ENUM);
          if (level < 0 || xoff < 0 || yoff < 0 || w < 0 || h < 0) return error(c, INVALID_VALUE);
          if (type != 0x1401) return Platform.MISSING;
          TextureObj tex = currentTexture();
          if (tex == null || tex.pixels == null || xoff > tex.width - w || yoff > tex.height - h) return error(c, INVALID_VALUE);
          if (level == 0 && a[8] != null && w > 0 && h > 0) uploadTexture(tex, xoff, yoff, w, h, format, c.unpackAlignment, a[8]);
        }
        case "glGenerateMipmap" -> {
          if ((int) a[0] != TEXTURE_2D) return error(c, INVALID_ENUM);
        }
        // ---- Vertex arrays ----
        case "glEnableVertexAttribArray", "glDisableVertexAttribArray", "glVertexAttribPointer" -> {
          int index = (int) a[0];
          if (index < 0 || index >= ATTRIBUTES) return error(c, INVALID_VALUE);
          if (!name.equals("glVertexAttribPointer")) { currentVao.enabled[index] = name.startsWith("glEnable"); return null; }
          int size = (int) a[1], type = (int) a[2], stride = (int) a[4];
          boolean normalized = (int) a[3] != 0;
          if (size < 1 || size > 4 || stride < 0) return error(c, INVALID_VALUE);
          if (type != 0x1406 && type != 0x1401) return Platform.MISSING;
          BufferObj vbo = boundBuffer(ARRAY_BUFFER);
          if (vbo != null) {
            int offset = a[5] instanceof Integer off ? off : a[5] instanceof Long l ? (int) (long) l : 0;
            if (offset < 0) return error(c, INVALID_VALUE);
            currentVao.arrays[index] = new Array(vbo, null, size, type, normalized, stride, offset);
          } else if (a[5] instanceof NativeClient nc) {
            currentVao.arrays[index] = new Array(null, nc, size, type, normalized, stride, 0);
          } else {
            if (type != 0x1406 || stride % 4 != 0) return Platform.MISSING;
            FloatBuffer values;
            // Attribute pointers survive refills. Preserve the offset and the allocation's bounds.
            if (a[5] instanceof FloatBuffer f) values = f.duplicate().limit(f.capacity());
            else if (a[5] instanceof ByteBuffer b) values = b.duplicate().limit(b.capacity()).order(ByteOrder.nativeOrder()).asFloatBuffer();
            else return Platform.MISSING;
            currentVao.arrays[index] = new Array(values, size, stride == 0 ? size : stride / 4);
          }
        }
        case "glDrawArrays" -> {
          int mode = (int) a[0], first = (int) a[1], count = (int) a[2];
          if (first < 0 || count < 0 || count > MAX_VERTICES || first > Integer.MAX_VALUE - count) return error(c, INVALID_VALUE);
          if (mode != 4 && mode != 5 && mode != 6) return Platform.MISSING;
          if (!checkState(c)) return Platform.MISSING;
          if (executable == null) return error(c, INVALID_OPERATION);
          if (count < 3) return null;
          Array pos = currentVao.arrays[executable.posLoc];
          if (!currentVao.enabled[executable.posLoc] || pos == null) return Platform.MISSING;
          if (!covers(first + count - 1)) return error(c, INVALID_OPERATION);
          int[] indices = new int[count];
          for (int i = 0; i < count; i++) indices[i] = first + i;
          draw(c, surface, mode, indices);
        }
        case "glDrawElements" -> {
          int mode = (int) a[0], count = (int) a[1], type = (int) a[2];
          if (count < 0 || count > MAX_VERTICES) return error(c, INVALID_VALUE);
          if (mode != 4 && mode != 5 && mode != 6) return Platform.MISSING;
          if (type != 0x1401 && type != 0x1403 && type != 0x1405) return error(c, INVALID_ENUM);
          if (!checkState(c)) return Platform.MISSING;
          if (executable == null) return error(c, INVALID_OPERATION);
          if (count < 3) return null;
          Array pos = currentVao.arrays[executable.posLoc];
          if (!currentVao.enabled[executable.posLoc] || pos == null) return Platform.MISSING;
          int[] indices = readIndices(type, count, a[3]);
          if (indices == null) return error(c, INVALID_OPERATION);
          int max = 0;
          for (int idx : indices) {
            if (idx < 0) return error(c, INVALID_OPERATION);
            max = Math.max(max, idx);
          }
          if (!covers(max)) return error(c, INVALID_OPERATION);
          draw(c, surface, mode, indices);
        }
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  private boolean covers(int last) {
    for (int location : new int[]{executable.posLoc, executable.uvLoc, executable.colorLoc}) {
      if (location < 0 || !currentVao.enabled[location]) continue;
      Array array = currentVao.arrays[location];
      if (array == null || !array.covers(last)) return false;
    }
    return true;
  }

  private static boolean checkState(SoftwareEgl.Context c) {
    // Allow dithering (0xbd0), scissor (0xc11), depth (0xb71), stencil (0xb90), blending (0xbe2), backface culling (0xb44).
    for (int flag : c.enabled)
      if (flag != 0xbd0 && flag != 0xc11 && flag != 0xb71 && flag != 0xb90 && flag != 0xbe2 && flag != 0xb44) return false;
    return true;
  }

  private int[] readIndices(int type, int count, Object src) {
    int elemBytes = type == 0x1401 ? 1 : type == 0x1403 ? 2 : 4;
    BufferObj ebo = boundBuffer(ELEMENT_ARRAY_BUFFER);
    byte[] raw;
    int offset;
    if (ebo != null) {
      if (ebo.mappedSize != 0) return null;
      offset = src instanceof Integer i ? i : src instanceof Long l ? (int) (long) l : 0;
      if (offset < 0 || (long) offset + (long) count * elemBytes > ebo.data.length) return null;
      raw = ebo.data;
    } else if (src instanceof byte[] bytes) {
      if ((long) count * elemBytes > bytes.length) return null;
      raw = bytes;
      offset = 0;
    } else if (src instanceof Buffer buf) {
      int needed = count * elemBytes;
      int unit = buf instanceof ByteBuffer ? 1 : buf instanceof ShortBuffer ? 2 : 4;
      if ((long) buf.remaining() * unit < needed) return null;
      raw = copyBytes(buf, needed);
      offset = 0;
    } else return null;
    int[] out = new int[count];
    for (int i = 0; i < count; i++) {
      int at = offset + i * elemBytes;
      out[i] = switch (type) {
        case 0x1401 -> raw[at] & 255;
        case 0x1403 -> (raw[at] & 255) | (raw[at + 1] & 255) << 8;
        default -> (raw[at] & 255) | (raw[at + 1] & 255) << 8 | (raw[at + 2] & 255) << 16 | (raw[at + 3] & 255) << 24;
      };
    }
    return out;
  }

  private static void uploadTexture(TextureObj tex, int xoff, int yoff, int w, int h, int format, int align, Object src) {
    int bpp = switch (format) { case 0x1908 -> 4; case 0x1907 -> 3; case 0x190a -> 2; default -> 1; };
    int rowBytes = ((w * bpp + align - 1) / align) * align;
    byte[] raw = copyBytes(src, (h - 1) * rowBytes + w * bpp);
    for (int y = 0; y < h; y++) {
      int rowStart = y * rowBytes;
      int dstRow = tex.row(yoff + y) * tex.width + xoff;
      for (int x = 0; x < w; x++) {
        int p = rowStart + x * bpp;
        int r, g, b, a;
        switch (format) {
          case 0x1908 -> { r = raw[p] & 255; g = raw[p + 1] & 255; b = raw[p + 2] & 255; a = raw[p + 3] & 255; }
          case 0x1907 -> { r = raw[p] & 255; g = raw[p + 1] & 255; b = raw[p + 2] & 255; a = 255; }
          case 0x1906 -> { r = 0; g = 0; b = 0; a = raw[p] & 255; }
          case 0x190a -> { r = g = b = raw[p] & 255; a = raw[p + 1] & 255; }
          default -> { r = g = b = raw[p] & 255; a = 255; }
        }
        tex.pixels[dstRow + x] = a << 24 | r << 16 | g << 8 | b;
      }
    }
  }

  private record Vertex(double x, double y, double z, double w,
                        double u, double v, double r, double g, double b, double a) {
    double distance(int plane) {
      return switch (plane) {
        case 0 -> w + x;
        case 1 -> w - x;
        case 2 -> w + y;
        case 3 -> w - y;
        case 4 -> w + z;
        default -> w - z;
      };
    }
    Vertex interpolate(Vertex o, double t) {
      return new Vertex(
          x + (o.x - x) * t, y + (o.y - y) * t, z + (o.z - z) * t, w + (o.w - w) * t,
          u + (o.u - u) * t, v + (o.v - v) * t,
          r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t, a + (o.a - a) * t);
    }
    Projected project(int[] viewport, float near, float far) {
      double invW = 1.0 / w;
      double sx = viewport[0] + (x * invW + 1) * viewport[2] * 0.5;
      double sy = viewport[1] + (y * invW + 1) * viewport[3] * 0.5;
      double sz = near + (far - near) * (z * invW * 0.5 + 0.5);
      return new Projected(sx, sy, sz, invW, u * invW, v * invW, r * invW, g * invW, b * invW, a * invW);
    }
  }

  private record Projected(double x, double y, double z, double invW,
                           double uW, double vW, double rW, double gW, double bW, double aW) {}

  private Vertex vertex(int i) {
    SimpleShader.Vertex vs = executable.vertex;
    Array posArr = currentVao.arrays[executable.posLoc];
    double x = posArr.value(i, 0);
    double y = posArr.value(i, 1);
    double z = vs.components() > 2 ? posArr.value(i, 2) : vs.z();
    double w = vs.components() == 4 ? posArr.value(i, 3) : vs.w();
    // Apply matrices right-to-left (column-major).
    for (int m = executable.matUniforms.length - 1; m >= 0; m--) {
      float[] mat = executable.matUniforms[m].mat;
      double nx = mat[0] * x + mat[4] * y + mat[8] * z + mat[12] * w;
      double ny = mat[1] * x + mat[5] * y + mat[9] * z + mat[13] * w;
      double nz = mat[2] * x + mat[6] * y + mat[10] * z + mat[14] * w;
      double nw = mat[3] * x + mat[7] * y + mat[11] * z + mat[15] * w;
      x = nx; y = ny; z = nz; w = nw;
    }
    double u = 0, v = 0;
    if (executable.uvLoc >= 0 && currentVao.enabled[executable.uvLoc] && currentVao.arrays[executable.uvLoc] != null) {
      Array uvArr = currentVao.arrays[executable.uvLoc];
      u = uvArr.value(i, 0);
      v = uvArr.value(i, 1);
      var transform = vs.uvTransform();
      if (transform != null) {
        u = u * transform.scale() + transform.offset();
        v = v * transform.scale() + transform.offset();
        if (executable.uvMatrix != null) {
          float[] m = executable.uvMatrix.mat;
          double s = u, t = v;
          u = m[0] * s + m[4] * t + m[8] * transform.z() + m[12] * transform.w();
          v = m[1] * s + m[5] * t + m[9] * transform.z() + m[13] * transform.w();
        }
      }
    }
    double r = 1, g = 1, b = 1, al = 1;
    if (executable.colorLoc >= 0 && currentVao.enabled[executable.colorLoc] && currentVao.arrays[executable.colorLoc] != null) {
      Array colArr = currentVao.arrays[executable.colorLoc];
      r = colArr.value(i, 0);
      g = colArr.value(i, 1);
      b = colArr.value(i, 2);
      al = vs.colorAttr().components() == 4 ? colArr.value(i, 3) : vs.colorAlpha();
    }
    return new Vertex(x, y, z, w, u, v, r, g, b, al);
  }

  private void draw(SoftwareEgl.Context c, SoftwareEgl.Surface s, int mode, int[] indices) {
    int count = indices.length;
    boolean depthTest = s.hasDepth && c.enabled.contains(0xb71);
    boolean blend = c.enabled.contains(0xbe2);
    boolean cull = c.enabled.contains(0xb44);
    float[] depthBuf = depthTest ? s.depthBuffer() : null;
    Uniform[] samplers = executable.samplers;
    TextureObj[] textures = samplers == null ? null : new TextureObj[samplers.length];
    int external = 0, plain = 0;
    if (samplers != null) for (int i = 0; i < samplers.length; i++) {
      Uniform sampler = samplers[i];
      if (sampler == null) continue;
      boolean oes = sampler.type.equals("samplerExternalOES");
      int unit = sampler.intVal;
      if (oes) external |= 1 << unit; else plain |= 1 << unit;
      if ((external & plain) != 0) { c.error(INVALID_OPERATION); return; }
      textures[i] = objects.textures.get((oes ? boundExternal : boundTextures)[unit]);
    }

    Fragment fragment = new Fragment(executable, textures);
    Vertex[] polygon = new Vertex[10], scratch = new Vertex[10];
    int triIndex = 0;
    for (int i = 0; i <= count - 3; i += mode == 4 ? 3 : 1, triIndex++) {
      int i0 = mode == 6 ? indices[0] : indices[i];
      int i1 = indices[i + 1];
      int i2 = indices[i + 2];
      if (mode == 5 && (triIndex & 1) == 1) { int tmp = i1; i1 = i2; i2 = tmp; }
      polygon[0] = vertex(i0);
      polygon[1] = vertex(i1);
      polygon[2] = vertex(i2);
      int n = 3;
      for (int plane = 0; plane < 6 && n >= 3; plane++) {
        Vertex previous = polygon[n - 1];
        double before = previous.distance(plane);
        int size = 0;
        for (int j = 0; j < n; j++) {
          Vertex current = polygon[j];
          double after = current.distance(plane);
          if (before < 0 && after > 0 || before > 0 && after < 0)
            scratch[size++] = previous.interpolate(current, before / (before - after));
          if (after >= 0) scratch[size++] = current;
          previous = current;
          before = after;
        }
        Vertex[] swap = polygon;
        polygon = scratch;
        scratch = swap;
        n = size;
      }
      if (n < 3) continue;
      Projected a = polygon[0].project(c.viewport, c.depthNear, c.depthFar);
      for (int j = 2; j < n; j++)
        raster(c, s, depthBuf, fragment, depthTest, blend, cull, a,
            polygon[j - 1].project(c.viewport, c.depthNear, c.depthFar),
            polygon[j].project(c.viewport, c.depthNear, c.depthFar));
    }
  }

  private record Edge(double dx, double dy, double x, double y) {
    Edge(Projected a, Projected b) { this(b.x - a.x, b.y - a.y, a.x, a.y); }
    double side(double px, double py) { return dx * (py - y) - dy * (px - x); }
    /** Whether pixels exactly on this edge are the triangle's, and not its neighbour's. */
    boolean owns() { return dy < 0 || dy == 0 && dx < 0; }
  }

  private static boolean compare(int func, float z, float stored) {
    return switch (func) {
      case 0x200 -> false;           // GL_NEVER
      case 0x201 -> z < stored;      // GL_LESS
      case 0x202 -> z == stored;     // GL_EQUAL
      case 0x203 -> z <= stored;     // GL_LEQUAL
      case 0x204 -> z > stored;      // GL_GREATER
      case 0x205 -> z != stored;     // GL_NOTEQUAL
      case 0x206 -> z >= stored;     // GL_GEQUAL
      default -> true;               // GL_ALWAYS
    };
  }

  private static float blendFactor(int factor, float sr, float sg, float sb, float sa,
                                   float dr, float dg, float db, float da,
                                   float cr, float cg, float cb, float ca, int ch) {
    return switch (factor) {
      case 0 -> 0f;
      case 1 -> 1f;
      case 0x300 -> ch == 0 ? sr : ch == 1 ? sg : ch == 2 ? sb : sa;
      case 0x301 -> 1f - (ch == 0 ? sr : ch == 1 ? sg : ch == 2 ? sb : sa);
      case 0x302 -> sa;
      case 0x303 -> 1f - sa;
      case 0x304 -> da;
      case 0x305 -> 1f - da;
      case 0x306 -> ch == 0 ? dr : ch == 1 ? dg : ch == 2 ? db : da;
      case 0x307 -> 1f - (ch == 0 ? dr : ch == 1 ? dg : ch == 2 ? db : da);
      case 0x308 -> ch == 3 ? 1f : Math.min(sa, 1f - da);
      case 0x8001 -> ch == 0 ? cr : ch == 1 ? cg : ch == 2 ? cb : ca;
      case 0x8002 -> 1f - (ch == 0 ? cr : ch == 1 ? cg : ch == 2 ? cb : ca);
      case 0x8003 -> ca;
      case 0x8004 -> 1f - ca;
      default -> 1f;
    };
  }

  private static float combine(int eq, float s, float sf, float d, float df) {
    return switch (eq) {
      case 0x800a -> s * sf - d * df;
      case 0x800b -> d * df - s * sf;
      case 0x8007 -> Math.min(s, d);
      case 0x8008 -> Math.max(s, d);
      default -> s * sf + d * df;
    };
  }

  /** A channel's 0-255 as GL's 0-1. */
  private static final float[] UNIT = new float[256];
  static { for (int i = 0; i < 256; i++) UNIT[i] = i / 255f; }

  /** Blending that adds, with one factor for all four channels on each side, as nearly every app sets up. */
  private static boolean plain(SoftwareEgl.Context c) {
    return c.blendEqRgb == 0x8006 && c.blendEqAlpha == 0x8006 && c.blendSrcRgb == c.blendSrcAlpha && c.blendDstRgb == c.blendDstAlpha
        && uniform(c.blendSrcRgb) && uniform(c.blendDstRgb);
  }
  private static boolean uniform(int factor) { return factor == 0 || factor == 1 || factor >= 0x302 && factor <= 0x305; }
  private static float factor(int factor, float sa, float da) {
    return switch (factor) {
      case 0 -> 0f;
      case 1 -> 1f;
      case 0x302 -> sa;
      case 0x303 -> 1f - sa;
      case 0x304 -> da;
      default -> 1f - da;
    };
  }

  private static int blendPlain(int from, int to, int src, int dst) {
    float sa = UNIT[src >>> 24], da = UNIT[dst >>> 24], sf = factor(from, sa, da), df = factor(to, sa, da);
    return SimpleShader.color(UNIT[src >>> 16 & 255] * sf + UNIT[dst >>> 16 & 255] * df, UNIT[src >>> 8 & 255] * sf + UNIT[dst >>> 8 & 255] * df,
        UNIT[src & 255] * sf + UNIT[dst & 255] * df, sa * sf + da * df);
  }

  private static int blendPixel(SoftwareEgl.Context c, int src, int dst) {
    float sa = ((src >>> 24) & 255) / 255f, sr = ((src >>> 16) & 255) / 255f,
          sg = ((src >>> 8) & 255) / 255f, sb = (src & 255) / 255f;
    float da = ((dst >>> 24) & 255) / 255f, dr = ((dst >>> 16) & 255) / 255f,
          dg = ((dst >>> 8) & 255) / 255f, db = (dst & 255) / 255f;
    float r = combine(c.blendEqRgb, sr, blendFactor(c.blendSrcRgb, sr, sg, sb, sa, dr, dg, db, da, c.blendR, c.blendG, c.blendB, c.blendA, 0),
        dr, blendFactor(c.blendDstRgb, sr, sg, sb, sa, dr, dg, db, da, c.blendR, c.blendG, c.blendB, c.blendA, 0));
    float g = combine(c.blendEqRgb, sg, blendFactor(c.blendSrcRgb, sr, sg, sb, sa, dr, dg, db, da, c.blendR, c.blendG, c.blendB, c.blendA, 1),
        dg, blendFactor(c.blendDstRgb, sr, sg, sb, sa, dr, dg, db, da, c.blendR, c.blendG, c.blendB, c.blendA, 1));
    float b = combine(c.blendEqRgb, sb, blendFactor(c.blendSrcRgb, sr, sg, sb, sa, dr, dg, db, da, c.blendR, c.blendG, c.blendB, c.blendA, 2),
        db, blendFactor(c.blendDstRgb, sr, sg, sb, sa, dr, dg, db, da, c.blendR, c.blendG, c.blendB, c.blendA, 2));
    float a = combine(c.blendEqAlpha, sa, blendFactor(c.blendSrcAlpha, sr, sg, sb, sa, dr, dg, db, da, c.blendR, c.blendG, c.blendB, c.blendA, 3),
        da, blendFactor(c.blendDstAlpha, sr, sg, sb, sa, dr, dg, db, da, c.blendR, c.blendG, c.blendB, c.blendA, 3));
    return SimpleShader.color(r, g, b, a);
  }

  /** The fragment shader of one draw: its terms with the uniforms and textures they name. */
  private static final class Fragment {
    final SimpleShader.Term.Kind[] kinds;
    final int[] argb;
    final float[][] vectors;
    final TextureObj[] textures;

    Fragment(Executable program, TextureObj[] textures) {
      var terms = program.fragment.terms();
      this.textures = textures;
      kinds = new SimpleShader.Term.Kind[terms.size()];
      argb = new int[kinds.length];
      vectors = new float[kinds.length][];
      for (int i = 0; i < kinds.length; i++) {
        SimpleShader.Term term = terms.get(i);
        kinds[i] = term.kind();
        argb[i] = term.argb();
        if (kinds[i] == SimpleShader.Term.Kind.UNIFORM_COLOR) vectors[i] = program.uniformsByName.get(term.name()).vec;
      }
    }

    /** Whether drawing reads the picture it writes. */
    boolean reads(int[] pixels) {
      if (textures != null) for (TextureObj t : textures) if (t != null && t.pixels == pixels) return true;
      return false;
    }
  }

  private static int evalFragment(Fragment f, double w0, double w1, double w2, Projected a, Projected b, Projected d) {
    float r = 1f, g = 1f, bl = 1f, al = 1f;
    float red = 0, green = 0, blue = 0, alpha = 0;
    double invW = 0;
    for (int i = 0; i < f.kinds.length; i++) {
      switch (f.kinds[i]) {
        case ADD -> {
          red += r; green += g; blue += bl; alpha += al;
          r = g = bl = al = 1;
        }
        case SCALAR -> {
          float factor = Float.intBitsToFloat(f.argb[i]);
          r *= factor; g *= factor; bl *= factor; al *= factor;
        }
        case LITERAL -> {
          int c = f.argb[i];
          al *= UNIT[c >>> 24];
          r *= UNIT[c >>> 16 & 255];
          g *= UNIT[c >>> 8 & 255];
          bl *= UNIT[c & 255];
        }
        case UNIFORM_COLOR -> {
          float[] v = f.vectors[i];
          r *= v[0]; g *= v[1]; bl *= v[2]; al *= v[3];
        }
        case VARYING_COLOR -> {
          if (invW == 0) invW = w0 * a.invW + w1 * b.invW + w2 * d.invW;
          double s = invW == 0 ? 1 : 1.0 / invW;
          r *= (float) ((w0 * a.rW + w1 * b.rW + w2 * d.rW) * s);
          g *= (float) ((w0 * a.gW + w1 * b.gW + w2 * d.gW) * s);
          bl *= (float) ((w0 * a.bW + w1 * b.bW + w2 * d.bW) * s);
          al *= (float) ((w0 * a.aW + w1 * b.aW + w2 * d.aW) * s);
        }
        case TEXTURE -> {
          if (invW == 0) invW = w0 * a.invW + w1 * b.invW + w2 * d.invW;
          double s = invW == 0 ? 1 : 1.0 / invW;
          double u = (w0 * a.uW + w1 * b.uW + w2 * d.uW) * s;
          double v = (w0 * a.vW + w1 * b.vW + w2 * d.vW) * s;
          TextureObj tex = f.textures[i];
          int sample = tex == null ? 0xff000000 : tex.sample(u, v);
          al *= UNIT[sample >>> 24];
          r *= UNIT[sample >>> 16 & 255];
          g *= UNIT[sample >>> 8 & 255];
          bl *= UNIT[sample & 255];
        }
      }
    }
    return SimpleShader.color(red + r, green + g, blue + bl, alpha + al);
  }

  /** Pixels a triangle's rectangle has before its rows are worth sharing out between the cores. */
  private static final int SHARED = 1 << 15;

  private void raster(SoftwareEgl.Context c, SoftwareEgl.Surface s, float[] depthBuf, Fragment fragment,
                      boolean depthTest, boolean blend, boolean cull, Projected a, Projected b, Projected d) {
    double signedArea = new Edge(a, b).side(d.x, d.y);
    if (!Double.isFinite(signedArea) || signedArea == 0) return;
    boolean front = c.frontFace == 0x901 ? signedArea > 0 : signedArea < 0;
    if (cull) {
      if (c.cullFace == 0x408) return; // GL_FRONT_AND_BACK
      if ((front && c.cullFace == 0x404) || (!front && c.cullFace == 0x405)) return;
    }
    byte[] stencil = s.hasStencil && c.enabled.contains(0xb90) ? s.stencilBuffer() : null;
    SoftwareEgl.Stencil face = front ? c.front : c.back;
    double area = signedArea;
    if (area < 0) { Projected swap = b; b = d; d = swap; area = -area; }
    int left = Math.max(0, (int) Math.floor(Math.min(a.x, Math.min(b.x, d.x))));
    int right = Math.min(s.width, (int) Math.ceil(Math.max(a.x, Math.max(b.x, d.x))));
    int bottom = Math.max(0, (int) Math.floor(Math.min(a.y, Math.min(b.y, d.y))));
    int top = Math.min(s.height, (int) Math.ceil(Math.max(a.y, Math.max(b.y, d.y))));
    if (c.scissor) {
      left = Math.max(left, c.x);
      bottom = Math.max(bottom, c.y);
      right = (int) Math.min(right, (long) c.x + c.w);
      top = (int) Math.min(top, (long) c.y + c.h);
    }
    if (left >= right || bottom >= top) return;
    boolean constant = executable.fragment.constantOnly();
    int constArgb = constant
        ? (executable.colorUniform != null ? executable.colorUniform.argb : executable.fragment.literalArgb())
        : 0;
    var rows = new Rows(c, s, depthBuf, stencil, face, fragment, depthTest, blend, blend && plain(c), constant, constArgb, 1.0 / area,
        a, b, d, new Edge(a, b), new Edge(b, d), new Edge(d, a), left, right);
    // Every row writes its own pixels only, so the picture is the same however they are shared out.
    if ((long) (right - left) * (top - bottom) < SHARED || top - bottom < 2 || fragment.reads(s.pixels)) for (int y = bottom; y < top; y++) rows.draw(y);
    else java.util.stream.IntStream.range(bottom, top).parallel().forEach(rows::draw);
  }

  /** One triangle's pixels, row by row. */
  private record Rows(SoftwareEgl.Context c, SoftwareEgl.Surface s, float[] depthBuf, byte[] stencil, SoftwareEgl.Stencil face, Fragment fragment,
                      boolean depthTest, boolean blend, boolean plain, boolean constant, int constArgb, double invArea,
                      Projected a, Projected b, Projected d, Edge ab, Edge bd, Edge da, int left, int right) {
    void draw(int y) {
      int row = (s.height - 1 - y) * s.width, mask = c.mask, from = c.blendSrcRgb, to = c.blendDstRgb;
      int[] pixels = s.pixels;
      double py = y + s.sampleY, sampleX = s.sampleX;
      // Edge.side, with the part that a row has in common computed once. The operations and so the rounding are the same.
      double abRow = ab.dx * (py - ab.y), bdRow = bd.dx * (py - bd.y), daRow = da.dx * (py - da.y);
      double abDy = ab.dy, bdDy = bd.dy, daDy = da.dy, abX = ab.x, bdX = bd.x, daX = da.x;
      boolean abOn = ab.owns(), bdOn = bd.owns(), daOn = da.owns(), entered = false;
      for (int x = left; x < right; x++) {
        double px = x + sampleX;
        double side = abRow - abDy * (px - abX), side0 = bdRow - bdDy * (px - bdX), side1 = daRow - daDy * (px - daX);
        if (!(side > 0 || side == 0 && abOn) || !(side0 > 0 || side0 == 0 && bdOn) || !(side1 > 0 || side1 == 0 && daOn)) {
          if (entered) return; // each edge has one side of the row, so a row leaves the triangle once
          continue;
        }
        entered = true;
        int idx = row + x;
        if (stencil != null && !compare(face.func, face.ref & face.mask, stencil[idx] & 255 & face.mask)) {
          face.apply(stencil, idx, face.fail);
          continue;
        }
        double w0 = 0, w1 = 0, w2 = 0;
        if (depthTest || !constant) {
          w0 = side0 * invArea;
          w1 = side1 * invArea;
          w2 = 1.0 - w0 - w1;
        }
        if (depthTest) {
          float z = (float) (w0 * a.z + w1 * b.z + w2 * d.z);
          if (!compare(c.depthFunc, z, depthBuf[idx])) {
            if (stencil != null) face.apply(stencil, idx, face.depthFail);
            continue;
          }
          if (c.depthMask) depthBuf[idx] = z;
        }
        if (stencil != null) face.apply(stencil, idx, face.pass);
        int out = constant ? constArgb : evalFragment(fragment, w0, w1, w2, a, b, d);
        if (plain) out = blendPlain(from, to, out, pixels[idx]);
        else if (blend) out = blendPixel(c, out, pixels[idx]);
        pixels[idx] = mask == -1 ? out : pixels[idx] & ~mask | out & mask;
      }
    }
  }
}
