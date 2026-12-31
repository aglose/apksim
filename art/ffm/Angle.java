package dev.apksim.art;

import java.io.IOException;
import java.lang.foreign.*;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.nio.Buffer;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.IntBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.*;
import java.util.concurrent.locks.LockSupport;
import java.util.concurrent.locks.ReentrantLock;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import static java.lang.foreign.ValueLayout.*;

/**
 * ANGLE's OpenGL ES 3.0 on Metal for {@link SoftwareEgl}'s contexts. A surface is a pbuffer that a swap reads back.
 *
 * <p>gles.txt says what each function's pointers are. Data is always copied: the library never gets an address
 * that a guest chose, nor memory that a guest or the collector can move or free. Client-side vertex arrays are copied for
 * each draw, and a mapped buffer is a copy that goes back when it is flushed or unmapped.
 *
 * <p>One call at a time, as ANGLE's Metal display fills a map of samplers from all contexts without a lock (dev.apksim.gl.Gl).
 */
final class Angle extends Gles {
  private static final int EXTERNAL = 0x8d65, TEXTURE_2D = 0xde1, ARRAY = 0x8892, ELEMENTS = 0x8893, ATTRIBUTES = 16;
  private static final long LARGEST = 1L << 29; // bytes that one argument may have
  private static final ReentrantLock LOCK = new ReentrantLock();
  private static final Linker LINKER = Linker.nativeLinker();

  /** One function. The JDK makes code for its handle, which takes milliseconds: at the first call. All of them took a second. */
  private final class Fn {
    final String name;
    final char result;
    final String[] args;
    private MethodHandle call;
    Fn(String name, char result, String[] args) { this.name = name; this.result = result; this.args = args; }
    MethodHandle call() {
      if (call == null) {
        StringBuilder types = new StringBuilder();
        for (String s : args) types.append(s.length() == 1 && "ifblLy".contains(s) ? s.charAt(0) : 'l');
        call = handle(gles, name, result, types.toString());
      }
      return call;
    }
  }
  private final Map<String, Fn> fns = new HashMap<>();
  private final SymbolLookup egl, gles;
  private final MethodHandle makeCurrent, createContext, createPbuffer, destroyContext, destroySurface, getError;
  private final long display, config, cleaner;
  private final String name;
  private Boolean broken; // whether this build loses multisampled framebuffers
  private final Fn getInteger, bindTexture, activeTexture, bindBuffer, fnError, flush;

  Angle() throws Exception {
    if (!System.getProperty("os.name").startsWith("Mac")) throw new IOException("only on a Mac");
    if (fails("open")) throw new IOException("refused by apksim.art.glesFail");
    Path dir = library();
    if (dir == null) throw new IOException("no ANGLE libraries (apksim gles install)");
    egl = SymbolLookup.libraryLookup(dir.resolve("libEGL.dylib"), Arena.global());
    gles = SymbolLookup.libraryLookup(dir.resolve("libGLESv2.dylib"), Arena.global());
    getError = handle(egl, "eglGetError", 'i', "");
    makeCurrent = handle(egl, "eglMakeCurrent", 'i', "llll");
    createContext = handle(egl, "eglCreateContext", 'l', "llll");
    createPbuffer = handle(egl, "eglCreatePbufferSurface", 'l', "lll");
    destroyContext = handle(egl, "eglDestroyContext", 'i', "ll");
    destroySurface = handle(egl, "eglDestroySurface", 'i', "ll");
    try (Arena a = Arena.ofConfined()) {
      // Metal by name: the default may be another of its renderers.
      display = invoke(handle(egl, "eglGetPlatformDisplayEXT", 'l', "ill"), 0x3202, 0, ints(a, 0x3203, 0x3489, 0x3038));
      if (display == 0 || invoke(handle(egl, "eglInitialize", 'i', "lll"), display, 0, 0) == 0) throw new IOException("ANGLE has no Metal display: " + error());
      MemorySegment out = a.allocate(8, 8), count = a.allocate(4, 4);
      long wanted = ints(a, 0x3033, 1, 0x3040, 0x40, 0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3021, 8, 0x3025, 24, 0x3026, 8, 0x3038);
      if (invoke(handle(egl, "eglChooseConfig", 'i', "lllil"), display, wanted, out.address(), 1, count.address()) == 0 || count.get(JAVA_INT, 0) == 0)
        throw new IOException("ANGLE has no RGBA8888 pbuffer configuration: " + error());
      config = out.get(JAVA_LONG, 0);
    }
    for (String line : table()) {
      String[] f = line.split(" ");
      String[] args = Arrays.copyOfRange(f, 2, f.length);
      if (gles.find(f[0]).isPresent()) fns.put(f[0], new Fn(f[0], f[1].charAt(0), args));
    }
    getInteger = fns.get("glGetIntegerv");
    bindTexture = fns.get("glBindTexture");
    activeTexture = fns.get("glActiveTexture");
    bindBuffer = fns.get("glBindBuffer");
    fnError = fns.get("glGetError");
    flush = fns.get("glFlush");
    try (Arena a = Arena.ofConfined()) { cleaner = invoke(createContext, display, config, 0, ints(a, 0x3098, 3, 0x3038)); }
    // Ask a context what draws: a renderer on the processor is not what this class is for.
    Ctx c = create(0);
    if (c == null) throw new IOException("ANGLE refused a context: " + error());
    SoftwareEgl.Surface s = new SoftwareEgl.Surface();
    s.resize(1, 1);
    try {
      if (!c.bind(s, s)) throw new IOException("ANGLE refused a surface");
      name = (String) c.gl("glGetString", new Object[]{0x1f01});
      if (!name.contains("Metal") || name.contains("SwiftShader")) throw new IOException("ANGLE draws with " + name);
    } finally {
      c.unbind();
      c.release();
      release(s);
    }
  }

  @Override String name() { return name; }

  /** A fault for the tests: open, context, surface or lost. */
  private static boolean fails(String what) { return what.equals(System.getProperty("apksim.art.glesFail")); }

  // ---- calling the library: every argument and result is a long ----

  private static float bits(long v) { return Float.intBitsToFloat((int) v); }

  private static MemoryLayout layout(char c) {
    return switch (c) { case 'i' -> JAVA_INT; case 'b' -> JAVA_BYTE; case 'f' -> JAVA_FLOAT; default -> JAVA_LONG; };
  }

  private static MethodHandle handle(SymbolLookup lib, String name, char result, String args) {
    MemoryLayout[] in = new MemoryLayout[args.length()];
    for (int i = 0; i < in.length; i++) in[i] = layout(args.charAt(i));
    MethodHandle h = LINKER.downcallHandle(lib.find(name).orElseThrow(() -> new IllegalStateException("ANGLE has no " + name)),
        result == 'v' ? FunctionDescriptor.ofVoid(in) : FunctionDescriptor.of(layout(result), in));
    try {
      MethodHandle bits = MethodHandles.lookup().findStatic(Angle.class, "bits", MethodType.methodType(float.class, long.class));
      for (int i = 0; i < in.length; i++) if (args.charAt(i) == 'f') h = MethodHandles.filterArguments(h, i, bits);
    } catch (ReflectiveOperationException e) { throw new AssertionError(e); }
    MethodType longs = MethodType.methodType(long.class, Collections.nCopies(in.length, long.class));
    return MethodHandles.explicitCastArguments(h, longs).asSpreader(long[].class, in.length);
  }

  private static long invoke(MethodHandle h, long... v) {
    try { return (long) h.invokeExact(v); }
    catch (RuntimeException | Error e) { throw e; }
    catch (Throwable e) { throw new IllegalStateException(e); }
  }
  private static long invoke(Fn f, long... v) { return invoke(f.call(), v); }

  private String error() { return "0x" + Long.toHexString(invoke(getError)); }

  private static long ints(Arena a, int... v) { return a.allocateFrom(JAVA_INT, v).address(); }

  // ---- memory for the arguments of one call, under the lock ----

  private Arena arena = Arena.ofShared();
  private MemorySegment scratch = arena.allocate(1 << 20, 16);
  private long used;
  private final List<Arena> outgrown = new ArrayList<>();
  private final long one = Arena.global().allocate(64, 16).address();

  private MemorySegment take(long size) {
    if (size < 0 || size > LARGEST) throw new Vm.Thrown(new IllegalArgumentException("OpenGL ES argument of " + size + " bytes"));
    long at = used + 15 & -16;
    if (at + size > scratch.byteSize()) {
      outgrown.add(arena);
      arena = Arena.ofShared();
      scratch = arena.allocate(Math.max(1 << 20, size * 5 / 4), 16);
      at = 0;
    }
    used = at + size;
    return scratch.asSlice(at, size);
  }

  private void done() {
    used = 0;
    if (!outgrown.isEmpty()) { outgrown.forEach(Arena::close); outgrown.clear(); }
    if (scratch.byteSize() > 32 << 20) {
      arena.close();
      arena = Arena.ofShared();
      scratch = arena.allocate(1 << 20, 16);
    }
  }

  // ---- what a pointer argument points to ----

  private abstract static class Ptr {
    /** The number, for an offset in a bound buffer. */
    abstract long value();
    /** Only a number: nothing to copy. */
    boolean offset() { return false; }
    abstract void in(MemorySegment to);
    abstract void out(MemorySegment from);
  }

  private static final class JavaPtr extends Ptr {
    final Object data;
    final long at;
    JavaPtr(Object data, int at) { this.data = data; this.at = at; }
    @Override long value() { return data == null ? at : 0; }
    @Override boolean offset() { return data == null; }

    private MemorySegment memory(long size) {
      MemorySegment all = data instanceof Buffer b ? MemorySegment.ofBuffer(b)
          : data instanceof int[] x ? MemorySegment.ofArray(x) : data instanceof float[] x ? MemorySegment.ofArray(x)
          : data instanceof byte[] x ? MemorySegment.ofArray(x) : data instanceof long[] x ? MemorySegment.ofArray(x)
          : data instanceof short[] x ? MemorySegment.ofArray(x) : null;
      if (all == null) throw new UnsupportedOperationException("OpenGL ES argument " + (data == null ? "null" : data.getClass().getName()));
      long unit = data instanceof int[] || data instanceof float[] ? 4 : data instanceof long[] ? 8 : data instanceof short[] ? 2 : 1;
      if (at < 0 || at * unit > all.byteSize() - size) throw new Vm.Thrown(new IllegalArgumentException(data instanceof Buffer
          ? "remaining() < needed: " + all.byteSize() + " < " + size + " bytes" : "length - offset < needed"));
      return all.asSlice(at * unit, size);
    }

    private int flags(long size) {
      int length = data instanceof boolean[] b ? b.length : ((IntBuffer) data).remaining();
      if (at < 0 || at + size > length) throw new Vm.Thrown(new IllegalArgumentException("length - offset < needed"));
      return (int) size;
    }

    @Override void in(MemorySegment to) {
      if (data instanceof boolean[] b) for (int i = 0, n = flags(to.byteSize()); i < n; i++) to.set(JAVA_BYTE, i, (byte) (b[(int) at + i] ? 1 : 0));
      else MemorySegment.copy(memory(to.byteSize()), 0, to, 0, to.byteSize());
    }

    @Override void out(MemorySegment from) {
      if (data instanceof boolean[] b) for (int i = 0, n = flags(from.byteSize()); i < n; i++) b[(int) at + i] = from.get(JAVA_BYTE, i) != 0;
      else {
        MemorySegment to = memory(from.byteSize());
        if (to.isReadOnly()) throw new Vm.Thrown(new IllegalArgumentException("read-only buffer"));
        MemorySegment.copy(from, 0, to, 0, from.byteSize());
      }
    }

    /** GLbooleans, one in each int. */
    void outFlags(MemorySegment from) {
      IntBuffer to = (IntBuffer) data;
      for (int i = 0, n = flags(from.byteSize()); i < n; i++) to.put(to.position() + i, from.get(JAVA_BYTE, i));
    }
  }

  private static final class ArmPtr extends Ptr {
    final ArmMemory mem;
    final long address;
    ArmPtr(ArmMemory mem, long address) { this.mem = mem; this.address = address; }
    @Override long value() { return address; }
    @Override void in(MemorySegment to) {
      byte[] part = new byte[(int) Math.min(to.byteSize(), 1 << 16)];
      for (long at = 0; at < to.byteSize(); at += part.length) {
        int n = (int) Math.min(part.length, to.byteSize() - at);
        mem.get(address + at, part, 0, n);
        MemorySegment.copy(part, 0, to, JAVA_BYTE, at, n);
      }
    }
    @Override void out(MemorySegment from) {
      byte[] part = new byte[(int) Math.min(from.byteSize(), 1 << 16)];
      for (long at = 0; at < from.byteSize(); at += part.length) {
        int n = (int) Math.min(part.length, from.byteSize() - at);
        MemorySegment.copy(from, JAVA_BYTE, at, part, 0, n);
        mem.put(address + at, part, 0, n);
      }
    }
  }

  // ---- state that contexts share, and what each has ----

  private static final class Mapped {
    long address, offset;
    int length, access;
    ByteBuffer java;
    byte[] guest;
    ArmMemory mem;
    long base;
    void free() { if (mem != null) mem.free(base); }
  }

  private static final class Share {
    final Map<Integer, Set<String>> shaders = new HashMap<>(); // the external samplers that a shader declares
    final Map<Integer, Map<String, Integer>> programs = new HashMap<>(); // and where a linked program has them
    final Map<Integer, Mapped> mapped = new HashMap<>();
    final Set<Integer> external = new HashSet<>(); // textures that have been external ones
    int users = 1;
  }

  // Synchronization objects have numbers of their own: the library follows a pointer it gets for one.
  private static final Map<Long, Long> SYNCS = new HashMap<>();
  private static long syncs;

  private record Client(int size, int type, int stride, Ptr data, boolean integer, boolean normalized) {
    int bytes() { return type == 0x8d9f || type == 0x8368 ? 4 : size * width(type); }
  }

  private static final class Arrays0 {
    int enabled;
    final int[] buffer = new int[ATTRIBUTES], divisor = new int[ATTRIBUTES];
    final Client[] client = new Client[ATTRIBUTES];
  }

  private static final class Pbuffer {
    long handle;
    int width, height;
  }

  private static final ThreadLocal<Ctx> BOUND = new ThreadLocal<>();

  private Ctx create(long share) {
    LOCK.lock();
    try (Arena a = Arena.ofConfined()) {
      // As Android's drivers do, ES 3.0 for an ES 2.0 request too. New images start as zeroes (EGL_ANGLE_robust_resource_initialization).
      long handle = fails("context") ? 0 : invoke(createContext, display, config, share, ints(a, 0x3098, 3, 0x3453, 1, 0x3038));
      return handle == 0 ? null : new Ctx(handle);
    } finally { LOCK.unlock(); }
  }

  @Override boolean canBind() { return !Thread.currentThread().isVirtual(); }

  @Override Context context(Context share) {
    Ctx made = create(share == null ? 0 : ((Ctx) share).handle);
    if (made != null && share != null) {
      made.share = ((Ctx) share).share;
      LOCK.lock();
      try { made.share.users++; } finally { LOCK.unlock(); }
    }
    return made;
  }

  @Override void release(SoftwareEgl.Surface s) {
    LOCK.lock();
    try {
      if (s.gpu instanceof Pbuffer p) invoke(destroySurface, display, p.handle);
      s.gpu = null;
    } finally { LOCK.unlock(); }
  }

  private boolean pbuffer(SoftwareEgl.Surface s) {
    int w = Math.max(1, s.width), h = Math.max(1, s.height);
    Pbuffer was = (Pbuffer) s.gpu;
    if (was != null && was.width == w && was.height == h) return true;
    try (Arena a = Arena.ofConfined()) {
      Pbuffer p = new Pbuffer();
      p.handle = fails("surface") ? 0 : invoke(createPbuffer, display, config, ints(a, 0x3057, w, 0x3056, h, 0x3038));
      if (p.handle == 0) return false;
      p.width = w;
      p.height = h;
      s.gpu = p;
    }
    // This ANGLE makes the images of a pbuffer at the first draw to all of it. Until then the surface is empty to it, and a clear or a
    // draw with a scissor does nothing. So each is cleared once, by a context whose state no application has.
    if (invoke(makeCurrent, display, ((Pbuffer) s.gpu).handle, ((Pbuffer) s.gpu).handle, cleaner) != 0) invoke(fns.get("glClear"), 0x4500);
    if (was != null) invoke(destroySurface, display, was.handle);
    return true;
  }

  private static final Set<String> KNOWN = Set.of("GL_OES_element_index_uint", "GL_OES_texture_npot", "GL_OES_standard_derivatives",
      "GL_OES_texture_float", "GL_OES_texture_float_linear", "GL_OES_texture_half_float", "GL_OES_texture_half_float_linear",
      "GL_OES_rgb8_rgba8", "GL_OES_packed_depth_stencil", "GL_OES_depth24", "GL_OES_depth32", "GL_OES_depth_texture",
      "GL_OES_compressed_ETC1_RGB8_texture", "GL_OES_fbo_render_mipmap", "GL_OES_vertex_array_object", "GL_EXT_blend_minmax",
      "GL_EXT_color_buffer_float", "GL_EXT_color_buffer_half_float", "GL_EXT_discard_framebuffer", "GL_EXT_float_blend",
      "GL_EXT_frag_depth", "GL_EXT_read_format_bgra", "GL_EXT_sRGB", "GL_EXT_shader_texture_lod", "GL_EXT_texture_compression_dxt1",
      "GL_EXT_texture_filter_anisotropic", "GL_EXT_texture_format_BGRA8888", "GL_EXT_texture_rg", "GL_EXT_unpack_subimage",
      "GL_KHR_texture_compression_astc_ldr");
  private String[] extensions;

  /** Only those whose functions gles.txt has, with external textures, which this class makes of plain ones. */
  private String[] extensions() {
    if (extensions == null) {
      long s = invoke(fns.get("glGetString"), 0x1f03);
      List<String> all = new ArrayList<>(List.of("GL_OES_EGL_image", "GL_OES_EGL_image_external", "GL_OES_EGL_image_external_essl3"));
      if (s != 0) for (String e : string(s).split(" ")) if (KNOWN.contains(e)) all.add(e);
      extensions = all.toArray(new String[0]);
    }
    return extensions;
  }

  private static String string(long address) { return MemorySegment.ofAddress(address).reinterpret(1 << 20).getString(0); }

  private static final String SAMPLER = "samplerExternalOES", EXTENSION = "GL_OES_EGL_image_external";
  private static final Pattern LINE = Pattern.compile("(?m)^[ \\t]*#[ \\t]*(\\w*).*$"), EXTENSIONS = Pattern.compile(EXTENSION + "\\w*"),
      EXTERNALS = Pattern.compile("\\b" + SAMPLER + "\\b"), DECLARED = Pattern.compile("\\s*,?\\s*(\\w+)[^,;()]*"),
      BEFORE = Pattern.compile("(?:\\buniform\\s+(?:\\w+\\s+)?|(\\bdefine[ \\t]+\\w+[ \\t]+))$"),
      COMMENT = Pattern.compile("(?s)/\\*.*?\\*/|//(?:[^\\n\\\\]++|\\\\\\r?\\n|\\\\)*+");

  private static int width(int type) {
    return switch (type) {
      case 0x1400, 0x1401 -> 1;
      case 0x1402, 0x1403, 0x140b, 0x8d61 -> 2;
      default -> 4;
    };
  }

  /** Bytes of a pixel, or 0 for a combination that the library refuses. */
  private static int pixel(int format, int type) {
    switch (type) {
      case 0x8363, 0x8033, 0x8034, 0x8365, 0x8366 -> { return 2; }
      case 0x8368, 0x8c3b, 0x8c3e, 0x84fa -> { return 4; }
      case 0x8dad -> { return 8; }
      case 0x1400, 0x1401, 0x1402, 0x1403, 0x1404, 0x1405, 0x1406, 0x140b, 0x8d61 -> {}
      default -> { return 0; }
    }
    int channels = switch (format) {
      case 0x1903, 0x1906, 0x1909, 0x1902, 0x8d94 -> 1;
      case 0x190a, 0x8227, 0x8228 -> 2;
      case 0x1907, 0x8d98, 0x8c40 -> 3;
      case 0x1908, 0x8d99, 0x80e1, 0x8c42 -> 4;
      default -> 0;
    };
    return channels * width(type);
  }

  private final class Ctx extends Context {
    final long handle;
    Share share = new Share();
    SoftwareEgl.Surface draw, read;
    boolean used; // has been current
    int error; // found here, before the library saw the call
    final Map<Integer, Integer> units = new HashMap<>(); // the external texture of each unit
    final Map<Integer, Arrays0> objects = new HashMap<>();
    Arrays0 arrays = new Arrays0();
    final Map<Long, Integer> counts = new HashMap<>(); // how many values a query has

    Ctx(long handle) {
      this.handle = handle;
      objects.put(0, arrays);
    }

    // ---- EGL ----

    @Override boolean canBind() { return Angle.this.canBind(); }

    @Override boolean bind(SoftwareEgl.Surface draw, SoftwareEgl.Surface read) {
      LOCK.lock();
      try {
        Object was = draw.gpu, wasRead = read.gpu;
        if (!pbuffer(draw) || !pbuffer(read)) return back();
        if (BOUND.get() == this && this.draw == draw && this.read == read && was == draw.gpu && wasRead == read.gpu) return true;
        if (invoke(makeCurrent, display, ((Pbuffer) draw.gpu).handle, ((Pbuffer) read.gpu).handle, handle) == 0) return back();
        this.draw = draw;
        this.read = read;
        BOUND.set(this);
        if (!used) {
          used = true;
          for (String box : new String[]{"glViewport", "glScissor"}) invoke(fns.get(box), 0, 0, draw.width, draw.height);
        }
        return true;
      } finally { LOCK.unlock(); }
    }

    /** What was current stays so when a bind fails. */
    private boolean back() {
      Ctx c = BOUND.get();
      if (c == null) invoke(makeCurrent, display, 0, 0, 0);
      else invoke(makeCurrent, display, ((Pbuffer) c.draw.gpu).handle, ((Pbuffer) c.read.gpu).handle, c.handle);
      return false;
    }

    @Override void unbind() {
      if (BOUND.get() != this) return;
      LOCK.lock();
      try { invoke(makeCurrent, display, 0, 0, 0); }
      finally { LOCK.unlock(); }
      BOUND.remove();
      draw = read = null;
    }

    @Override void release() {
      LOCK.lock();
      try {
        invoke(destroyContext, display, handle);
        if (--share.users == 0) {
          share.mapped.values().forEach(Mapped::free);
          share.mapped.clear();
        }
      }
      finally { LOCK.unlock(); }
    }

    /** The two EGL bindings of Java can each have a context on this thread. */
    private void current() {
      if (BOUND.get() != this && draw != null) bind(draw, read);
    }

    @Override boolean read(SoftwareEgl.Surface s) {
      if (!(s.gpu instanceof Pbuffer p)) return true;
      current();
      if (p.width != s.width || p.height != s.height) return true; // nothing of this size has been drawn
      finish();
      LOCK.lock();
      long apart = read == s ? 0 : ((Pbuffer) read.gpu).handle; // the application reads from another surface
      try {
        if (apart != 0) invoke(makeCurrent, display, p.handle, p.handle, handle);
        int waiting = (int) invoke(fnError);
        if (error == 0) error = waiting;
        int frame = state(0x8caa), pack = state(0x88ed);
        int[] keys = {0xd05, 0xd02, 0xd03, 0xd04}, values = {4, 0, 0, 0}, was = new int[4];
        Fn store = fns.get("glPixelStorei"), bind = fns.get("glBindFramebuffer"), buffer = fns.get("glReadBuffer");
        if (frame != 0) invoke(bind, 0x8ca8, 0);
        int source = state(0xc02);
        if (source != 0x405) invoke(buffer, 0x405);
        if (pack != 0) invoke(bindBuffer, 0x88eb, 0);
        for (int i = 0; i < 4; i++) if ((was[i] = state(keys[i])) != values[i]) invoke(store, keys[i], values[i]);
        // BGRA in memory is the ARGB of an int. Rows come bottom first.
        MemorySegment out = take(4L * s.width * s.height);
        invoke(fns.get("glReadPixels"), 0, 0, s.width, s.height, 0x80e1, 0x1401, out.address());
        int failure = (int) invoke(fnError);
        for (int i = 0; i < 4; i++) if (was[i] != values[i]) invoke(store, keys[i], was[i]);
        if (pack != 0) invoke(bindBuffer, 0x88eb, pack);
        if (source != 0x405) invoke(buffer, source);
        if (frame != 0) invoke(bind, 0x8ca8, frame);
        if (failure != 0 || fails("lost")) {
          failed("glReadPixels said 0x" + Integer.toHexString(failure));
          return false;
        }
        for (int y = 0; y < s.height; y++)
          MemorySegment.copy(out, JAVA_INT, 4L * s.width * (s.height - 1 - y), s.pixels, y * s.width, s.width);
        return true;
      } finally {
        if (apart != 0) invoke(makeCurrent, display, p.handle, apart, handle);
        done();
        LOCK.unlock();
      }
    }

    // ---- small things, under the lock ----

    private int state(int key) {
      MemorySegment.ofAddress(one).reinterpret(64).set(JAVA_INT, 0, 0);
      invoke(getInteger, key, one);
      return MemorySegment.ofAddress(one).reinterpret(64).get(JAVA_INT, 0);
    }

    @Override void error(int code) { if (error == 0) error = code; }

    /** The external texture of the active unit, bound to the unit's 2D target. Gives the one to put back. */
    private int swap() {
      int was = state(0x8069);
      invoke(bindTexture, TEXTURE_2D, units.getOrDefault(state(0x84e0), 0));
      return was;
    }

    private void bindExternal(int id) {
      units.put(state(0x84e0), id);
      if (id == 0 || !share.external.add(id)) return;
      int was = swap();
      // An external texture starts without mipmaps and clamped.
      Fn set = fns.get("glTexParameteri");
      invoke(set, TEXTURE_2D, 0x2801, 0x2601);
      invoke(set, TEXTURE_2D, 0x2802, 0x812f);
      invoke(set, TEXTURE_2D, 0x2803, 0x812f);
      invoke(bindTexture, TEXTURE_2D, was);
    }

    private void upload(Textures.Frame f) {
      int unpack = state(0x88ef);
      int[] keys = {0xcf5, 0xcf2, 0xcf3, 0xcf4}, values = {4, 0, 0, 0}, was = new int[4];
      Fn store = fns.get("glPixelStorei");
      if (unpack != 0) invoke(bindBuffer, 0x88ec, 0);
      for (int i = 0; i < 4; i++) if ((was[i] = state(keys[i])) != values[i]) invoke(store, keys[i], values[i]);
      MemorySegment in = take(4L * f.width() * f.height());
      MemorySegment.copy(f.pixels(), 0, in, JAVA_INT, 0, f.width() * f.height());
      invoke(fns.get("glTexImage2D"), TEXTURE_2D, 0, 0x80e1, f.width(), f.height(), 0, 0x80e1, 0x1401, in.address());
      for (int i = 0; i < 4; i++) if (was[i] != values[i]) invoke(store, keys[i], was[i]);
      if (unpack != 0) invoke(bindBuffer, 0x88ec, unpack);
    }

    // ---- SurfaceTexture and EGLImage ----

    @Override public boolean external(int id, Textures.Frame frame) {
      if (id == 0) return false;
      current();
      LOCK.lock();
      try {
        bindExternal(id);
        if (frame != null) {
          int was = swap();
          upload(frame);
          invoke(bindTexture, TEXTURE_2D, was);
        }
        return true;
      } finally { done(); LOCK.unlock(); }
    }

    @Override public void deleteTexture(int id) { gl("glDeleteTextures", new Object[]{1, new int[]{id}, 0}); }

    @Override public boolean image(int target, Textures.Frame frame) {
      current();
      LOCK.lock();
      try {
        if (target == EXTERNAL && units.getOrDefault(state(0x84e0), 0) == 0 || target == TEXTURE_2D && state(0x8069) == 0) return false;
        int was = target == EXTERNAL ? swap() : 0;
        upload(frame);
        if (target == EXTERNAL) invoke(bindTexture, TEXTURE_2D, was);
        return true;
      } finally { done(); LOCK.unlock(); }
    }

    // ---- waiting: the lock is taken only to look ----

    private long wait(long sync, long nanos) {
      long end = System.nanoTime() + nanos;
      while (true) {
        LOCK.lock();
        long result;
        try { result = invoke(fns.get("glClientWaitSync"), sync, 0, 0); }
        finally { LOCK.unlock(); }
        if (result != 0x911b || nanos <= 0 || nanos < Long.MAX_VALUE / 2 && System.nanoTime() >= end) return result;
        LockSupport.parkNanos(30_000);
        if (Thread.currentThread().isInterrupted()) Thread.onSpinWait();
      }
    }

    private void finish() {
      long sync;
      LOCK.lock();
      try {
        sync = invoke(fns.get("glFenceSync"), 0x9117, 0);
        invoke(flush);
      } finally { LOCK.unlock(); }
      if (sync == 0) return;
      wait(sync, Long.MAX_VALUE);
      LOCK.lock();
      try { invoke(fns.get("glDeleteSync"), sync); } finally { LOCK.unlock(); }
    }

    // ---- a call, with its arguments in C's order ----

    /** p has the pointers, by argument, null for a null one. */
    private long run(Fn f, long[] v, Ptr[] p, String[] texts) {
      String name = f.name;
      if (name.equals("glFinish")) { current(); finish(); return 0; }
      if (name.equals("glClientWaitSync")) {
        Long sync;
        current();
        LOCK.lock();
        try {
          sync = SYNCS.get(v[0]);
          if (sync == null || (v[1] & ~1) != 0) { error(0x501); return 0x911d; }
          if ((v[1] & 1) != 0) invoke(flush);
        } finally { LOCK.unlock(); }
        return wait(sync, v[2] < 0 ? Long.MAX_VALUE : v[2]); // unsigned
      }
      current();
      LOCK.lock();
      try { return locked(f, v, p, texts); }
      finally { done(); LOCK.unlock(); }
    }

    private long locked(Fn f, long[] v, Ptr[] p, String[] texts) {
      String name = f.name;
      switch (name) {
        case "glGetError" -> {
          int code = error;
          error = 0;
          return code != 0 ? code : invoke(f, v);
        }
        case "glBindTexture" -> { if ((int) v[0] == EXTERNAL) { bindExternal((int) v[1]); return 0; } }
        case "glShaderSource" -> { source(f, (int) v[0], String.join("", texts)); return 0; }
        case "glLinkProgram" -> { invoke(f, v); linked((int) v[0]); return 0; }
        case "glProgramBinary" -> share.programs.remove((int) v[0]); // nothing says which of its samplers are external
        case "glBindFramebuffer" -> { bindFramebuffer(f, (int) v[0], (int) v[1]); return 0; }
        case "glInvalidateFramebuffer", "glInvalidateSubFramebuffer", "glDiscardFramebufferEXT" -> { if (hint((int) v[0], v[1], p[2])) v[1] = 0; }
        case "glEnableVertexAttribArray", "glDisableVertexAttribArray" -> {
          if (v[0] >= 0 && v[0] < ATTRIBUTES) arrays.enabled = name.startsWith("glE") ? arrays.enabled | 1 << (int) v[0] : arrays.enabled & ~(1 << (int) v[0]);
        }
        case "glVertexAttribDivisor" -> { if (v[0] >= 0 && v[0] < ATTRIBUTES) arrays.divisor[(int) v[0]] = (int) v[1]; }
        case "glBindVertexArray", "glBindVertexArrayOES" -> {
          invoke(f, v);
          arrays = objects.computeIfAbsent(state(0x85b5), k -> new Arrays0());
          return 0;
        }
        case "glVertexAttribPointer", "glVertexAttribIPointer" -> { return pointer(f, v, p[p.length - 1]); }
        case "glDrawArrays", "glDrawArraysInstanced", "glDrawElements", "glDrawElementsInstanced", "glDrawRangeElements" -> { draw(f, v, p); return 0; }
        case "glBufferData" -> drop((int) v[0]);
        case "glUnmapBuffer" -> { return unmap(f, (int) v[0]); }
        case "glFlushMappedBufferRange" -> { flushed(f, v); return 0; }
        case "glDeleteSync" -> {
          if (v[0] == 0) return 0;
          Long sync = SYNCS.remove(v[0]);
          if (sync == null) error(0x501);
          else invoke(f, sync);
          return 0;
        }
        case "glIsSync" -> { return SYNCS.containsKey(v[0]) ? 1 : 0; }
        case "glClearBufferfv", "glClearBufferiv" -> {
          MemorySegment in = take((int) v[0] == 0x1800 ? 16 : 4); // GL_COLOR has four values
          p[2].in(in);
          v[2] = in.address();
        }
        case "glTransformFeedbackVaryings" -> {
          MemorySegment list = take(8L * texts.length);
          for (int i = 0; i < texts.length; i++) list.set(JAVA_LONG, 8L * i, text(texts[i]));
          v[2] = list.address();
        }
        case "glGetVertexAttribPointerv" -> {
          MemorySegment out = take(8);
          Client c = v[0] >= 0 && v[0] < ATTRIBUTES && (int) v[1] == 0x8645 ? arrays.client[(int) v[0]] : null;
          if (c != null) out.set(JAVA_LONG, 0, c.data.value());
          else { out.set(JAVA_LONG, 0, 0); v[2] = out.address(); invoke(f, v); }
          p[2].out(out);
          return 0;
        }
        case "glGetBufferPointerv" -> {
          Mapped m = share.mapped.get(state(binding((int) v[0])));
          MemorySegment out = take(8);
          out.set(JAVA_LONG, 0, m == null ? 0 : m.base + m.offset);
          p[2].out(out);
          return 0;
        }
      }
      for (int i = 0; i < f.args.length; i++) if (f.args[i].equals("y")) {
        Long sync = SYNCS.get(v[i]);
        if (sync == null) { error(0x501); return 0; }
        v[i] = sync;
      }
      MemorySegment[] outs = null;
      for (int i = 0; i < f.args.length; i++) {
        String rule = f.args[i];
        char kind = rule.charAt(0);
        if (rule.length() == 1 && kind != '$' && kind != '!') continue;
        if (kind == '?') { query(f, v, i, Integer.parseInt(rule.substring(1)), p[i]); return 0; }
        if (kind == '$') { v[i] = text(texts[0]); continue; }
        if (kind == '!' && v[i] != 0 || p[i] == null) continue; // made above, or null
        if (kind == '!') {
          boolean reads = name.equals("glReadPixels");
          if (state(reads ? 0x88ed : 0x88ef) != 0) { v[i] = p[i].value(); continue; }
          if (p[i].offset()) continue;
          long size = image(name, v, reads);
          if (size < 0) return 0;
          MemorySegment data = take(size);
          p[i].in(data); // before a read too: it leaves the bytes between rows alone, and all of them after an error
          v[i] = data.address();
          if (reads) { invoke(f, v); p[i].out(data); return 0; }
          continue;
        }
        if (kind == '@') {
          if (state(0x88ef) != 0) { v[i] = p[i].value(); continue; }
          if (p[i].offset()) continue;
        }
        long size = size(rule, v);
        if (size > LARGEST) { error(0x501); return 0; }
        MemorySegment data = take(size);
        p[i].in(data);
        v[i] = data.address();
        if (kind == '>') { if (outs == null) outs = new MemorySegment[f.args.length]; outs[i] = data; }
      }
      if (name.startsWith("glDelete")) forget(name, v);
      boolean external = v.length > 0 && (int) v[0] == EXTERNAL && name.contains("TexParameter");
      int plain = external ? swap() : 0;
      if (external) v[0] = TEXTURE_2D;
      long result = invoke(f, v);
      if (external) invoke(bindTexture, TEXTURE_2D, plain);
      if (outs != null) {
        if (name.equals("glGetActiveUniform") && outs[5] != null && outs[6] != null && outs[5].get(JAVA_INT, 0) == 0x8b5e) {
          var ours = share.programs.get((int) v[0]);
          if (ours != null && outs[6].byteSize() > 0 && ours.containsKey(plain(outs[6].getString(0)))) outs[5].set(JAVA_INT, 0, 0x8d66);
        }
        for (int i = 0; i < outs.length; i++) if (outs[i] != null) p[i].out(outs[i]);
      }
      if (f.result == 'y' && result != 0) {
        SYNCS.put(++syncs, result);
        return syncs;
      }
      return result;
    }

    private static String plain(String uniform) { return uniform.endsWith("[0]") ? uniform.substring(0, uniform.length() - 3) : uniform; }

    private long text(String s) {
      byte[] b = s.getBytes(StandardCharsets.UTF_8);
      MemorySegment out = take(b.length + 1L);
      MemorySegment.copy(b, 0, out, JAVA_BYTE, 0, b.length);
      out.set(JAVA_BYTE, b.length, (byte) 0);
      return out.address();
    }

    private static long size(String rule, long[] v) {
      int times = rule.indexOf('a');
      if (times < 0) return Long.parseLong(rule.substring(1));
      long unit = times == 1 ? 1 : Long.parseLong(rule.substring(1, rule.charAt(times - 1) == '*' ? times - 1 : times));
      return unit * Math.max(0, Math.min(LARGEST + 1, v[Integer.parseInt(rule.substring(times + 1))]));
    }

    /** The bytes that an image takes in client memory, from its first to its last. -1 after an error. */
    private long image(String name, long[] v, boolean reads) {
      boolean solid = name.endsWith("3D"), sub = name.startsWith("glTexSub");
      int at = reads ? 2 : sub ? solid ? 5 : 4 : 3;
      long w = v[at], h = v[at + 1], d = solid ? v[at + 2] : 1;
      int format = at + 2 + (solid ? 1 : 0) + (name.startsWith("glTexImage") ? 1 : 0);
      int pixel = pixel((int) v[format], (int) v[format + 1]);
      if (pixel == 0) { error(0x500); return -1; }
      if (w < 0 || h < 0 || d < 0 || w > 1 << 14 || h > 1 << 14 || d > 1 << 14) { error(0x501); return -1; }
      if (w == 0 || h == 0 || d == 0) return 0;
      int align = state(reads ? 0xd05 : 0xcf5), length = state(reads ? 0xd02 : 0xcf2), rows = state(reads ? 0xd03 : 0xcf3),
          pixels = state(reads ? 0xd04 : 0xcf4), height = solid ? state(0x806e) : 0, images = solid ? state(0x806d) : 0;
      long row = ((length > 0 ? length : w) * pixel + align - 1) / align * align;
      long size = ((images + d - 1) * (height > 0 ? height : h) + rows + h - 1) * row + (pixels + w) * pixel;
      if (size > LARGEST) { error(0x505); return -1; }
      return size;
    }

    /** A query whose number of values depends on what is asked: where two calls with different memory agree, it wrote. */
    private void query(Fn f, long[] v, int at, int unit, Ptr p) {
      int key = (int) v[at - 1];
      if (f.name.equals("glGetIntegerv") && (key == 0x8d67 || key == 0x821d)) {
        MemorySegment out = take(4);
        out.set(JAVA_INT, 0, key == 0x821d ? extensions().length : units.getOrDefault(state(0x84e0), 0));
        p.out(out);
        return;
      }
      boolean varies = f.name.startsWith("glGetUniform") || f.name.startsWith("glGetActive") || key == 0x86a3; // compressed formats
      long id = (long) System.identityHashCode(f) << 32 | key & 0xffffffffL;
      Integer count = varies ? null : counts.get(id);
      MemorySegment out;
      if (count != null) {
        out = take((long) count * unit).fill((byte) 0);
        v[at] = out.address();
        invoke(f, v);
      } else {
        out = take(4096).fill((byte) 0x5a);
        v[at] = out.address();
        invoke(f, v);
        MemorySegment again = take(4096).fill((byte) 0xa5);
        v[at] = again.address();
        invoke(f, v);
        long same = out.mismatch(again);
        int n = (int) ((same < 0 ? 4096 : same) / unit);
        if (n == 0) return; // an error, which the library keeps
        if (!varies) counts.put(id, n);
        out = out.asSlice(0, (long) n * unit);
      }
      if (unit == 1 && p instanceof JavaPtr j && j.data instanceof IntBuffer) j.outFlags(out);
      else p.out(out);
    }

    private void forget(String name, long[] v) {
      if (v.length == 1) {
        if (name.equals("glDeleteProgram")) share.programs.remove((int) v[0]);
        return;
      }
      if (v[1] == 0 || v[0] <= 0) return;
      MemorySegment ids = MemorySegment.ofAddress(v[1]).reinterpret(4 * v[0]);
      for (long i = 0; i < v[0]; i++) {
        int id = ids.get(JAVA_INT, 4 * i);
        if (id == 0) continue;
        switch (name) {
          case "glDeleteTextures" -> { units.values().removeIf(t -> t == id); share.external.remove(id); }
          case "glDeleteBuffers" -> {
            for (int k = 0; k < ATTRIBUTES; k++) if (arrays.buffer[k] == id) arrays.buffer[k] = 0;
            Mapped m = share.mapped.remove(id);
            if (m != null) m.free();
          }
          case "glDeleteVertexArrays", "glDeleteVertexArraysOES" -> { if (objects.remove(id) == arrays) arrays = objects.get(0); }
          default -> {}
        }
      }
    }

    // ---- multisampled framebuffers: two bugs of one ANGLE build, and what native/msaaresolve.c does about them ----

    /** A flush stores what was drawn before another framebuffer is bound. Attaching the renderbuffers again makes the next pass load it. */
    private void bindFramebuffer(Fn f, int target, int name) {
      boolean other = target != 0x8ca8 && broken() && state(0x8ca6) != name;
      if (other && state(0x80a9) > 0) invoke(flush);
      invoke(f, target, name);
      if (!other || name == 0 || state(0x80a9) <= 0) return;
      Fn get = fns.get("glGetFramebufferAttachmentParameteriv");
      MemorySegment out = take(4);
      int colors = state(0x8cdf);
      for (int i = 0; i < colors + 2; i++) {
        int at = i < colors ? 0x8ce0 + i : i == colors ? 0x8d00 : 0x8d20;
        out.set(JAVA_INT, 0, 0);
        invoke(get, target, at, 0x8cd0, out.address());
        if (out.get(JAVA_INT, 0) != 0x8d41) continue;
        invoke(get, target, at, 0x8cd1, out.address());
        int buffer = out.get(JAVA_INT, 0);
        if ((invoke(fns.get("glIsRenderbuffer"), buffer) & 255) != 0) invoke(fns.get("glFramebufferRenderbuffer"), target, at, 0x8d41, buffer);
      }
    }

    /** Whether to leave the attachments out: that build loses what is drawn after the hint. One it has an error for is passed on. */
    private boolean hint(int target, long count, Ptr attachments) {
      if (count <= 0 || count > 256 || attachments == null || !broken()) return false;
      int frame = state(target == 0x8ca8 ? 0x8caa : 0x8ca6), colors = frame == 0 ? 0 : state(0x8cdf);
      MemorySegment all = take(4 * count);
      attachments.in(all);
      for (long i = 0; i < count; i++) {
        int a = all.get(JAVA_INT, 4 * i);
        if (frame == 0 ? a < 0x1800 || a > 0x1802
            : (a < 0x8ce0 || a >= 0x8ce0 + colors) && a != 0x8d00 && a != 0x8d20 && a != 0x821a) return false;
      }
      return true;
    }

    private boolean broken() {
      if (broken == null) {
        long version = invoke(fns.get("glGetString"), 0x1f02);
        broken = version != 0 && string(version).contains("fbf66f49c7cc");
      }
      return broken;
    }

    // ---- shaders with external textures: ANGLE's are plain 2D ones ----

    private void source(Fn f, int shader, String text) {
      Set<String> names = text.contains(EXTENSION) || text.contains(SAMPLER) ? new HashSet<>() : null;
      if (names != null) text = rewrite(shader, text, names);
      compile(f, shader, text);
      if (names == null || names.isEmpty()) share.shaders.remove(shader);
      else share.shaders.put(shader, names);
    }

    private void compile(Fn f, int shader, String text) {
      MemorySegment list = take(8);
      list.set(JAVA_LONG, 0, text(text));
      invoke(f, shader, 1, list.address(), 0);
    }

    /** As native/externaltex.c's: read without its comments, and no line moves, so that messages name the application's lines. */
    private String rewrite(int shader, String text, Set<String> names) {
      StringBuilder blank = new StringBuilder(text), out = new StringBuilder(text);
      Matcher comment = COMMENT.matcher(text);
      while (comment.find()) blank(blank, text, comment.start(), comment.end());
      String code = blank.toString(); // as long as the text, whose places it gives
      boolean branches = false;
      Matcher line = LINE.matcher(code);
      while (line.find()) {
        branches |= line.group(1).startsWith("if");
        Matcher m = EXTENSIONS.matcher(code).region(line.start(), line.end());
        while (m.find()) {
          if (line.group(1).equals("extension")) { blank(out, code, line.start(), line.end()); break; } // but the ends of comments
          put(out, m.start(), m.end(), "GL_ES"); // always defined
        }
      }
      Matcher m = EXTERNALS.matcher(code);
      while (m.find()) put(out, m.start(), m.end(), "sampler2D");
      m.reset();
      while (m.find()) {
        Matcher before = BEFORE.matcher(code).region(0, m.start());
        if (!before.find() || branches && !reached(shader, out, m.start(), m.end())) continue;
        if (before.group(1) == null) { declared(code, m.end(), names); continue; }
        String macro = before.group(1).trim().split("\\s+")[1];
        Matcher use = Pattern.compile("\\buniform\\s+(?:\\w+\\s+)?" + macro + "\\b").matcher(code);
        while (use.find()) declared(code, use.end(), names);
      }
      return out.toString();
    }

    /** A space for each character that `text` has there. */
    private static void blank(StringBuilder out, String text, int from, int to) {
      for (int i = from; i < to; i++) if (!Character.isWhitespace(text.charAt(i))) out.setCharAt(i, ' ');
    }

    private static void put(StringBuilder out, int from, int to, String word) {
      out.replace(from, to, word + " ".repeat(to - from - word.length()));
    }

    private static void declared(String code, int at, Set<String> names) {
      Matcher m = DECLARED.matcher(code);
      for (; m.region(at, code.length()).lookingAt(); at = m.end()) names.add(m.group(1));
    }

    /** Whether the compiler comes to this sampler, and not in a branch that is dropped: with a type nobody knows there it fails. */
    private boolean reached(int shader, StringBuilder text, int from, int to) {
      MemorySegment out = take(4).fill((byte) 0);
      Fn get = fns.get("glGetShaderiv");
      invoke(get, shader, 0x8b4f, out.address());
      int kind = out.get(JAVA_INT, 0);
      if (kind == 0) return false; // no shader: the call itself gives the error
      StringBuilder trial = new StringBuilder(text);
      put(trial, from, to, "samplerNobodys");
      int id = (int) invoke(fns.get("glCreateShader"), kind);
      compile(fns.get("glShaderSource"), id, trial.toString());
      invoke(fns.get("glCompileShader"), id);
      invoke(get, id, 0x8b81, out.address());
      invoke(fns.get("glDeleteShader"), id);
      return out.get(JAVA_INT, 0) == 0;
    }

    private void linked(int program) {
      share.programs.remove(program);
      if (share.shaders.isEmpty()) return;
      MemorySegment out = take(80).fill((byte) 0);
      invoke(fns.get("glGetProgramiv"), program, 0x8b82, out.address());
      if (out.get(JAVA_INT, 0) == 0) return; // asking for its uniforms would be an error, and not the application's
      invoke(fns.get("glGetAttachedShaders"), program, 8, out.address(), out.address() + 16);
      Map<String, Integer> found = new HashMap<>();
      for (int i = 0; i < out.get(JAVA_INT, 0); i++) for (String s : share.shaders.getOrDefault(out.get(JAVA_INT, 16 + 4L * i), Set.of())) {
        String name = s;
        for (int k = 1; ; k++) { // each element of an array has a unit of its own
          int at = (int) invoke(fns.get("glGetUniformLocation"), program, text(name));
          if (at < 0) break;
          found.put(name, at);
          name = s + "[" + k + "]";
        }
      }
      if (!found.isEmpty()) share.programs.put(program, found);
    }

    // ---- vertices ----

    private long pointer(Fn f, long[] v, Ptr p) {
      int at = v.length - 1, buffer = state(0x8894), index = (int) v[0];
      // An attribute remembers the current offset but shares the bytes until draw time.
      if (p instanceof JavaPtr j && j.data instanceof Buffer b) p = new JavaPtr(b.duplicate().limit(b.capacity()), 0);
      Client c = buffer != 0 || p == null || p.offset() ? null
          : new Client((int) v[1], (int) v[2], (int) v[at - 1], p, at == 4, at == 5 && v[3] != 0);
      v[at] = buffer != 0 ? p == null ? 0 : p.value() : 0;
      invoke(f, v);
      if (index >= 0 && index < ATTRIBUTES) {
        arrays.client[index] = c;
        arrays.buffer[index] = buffer;
      }
      return 0;
    }

    private void draw(Fn f, long[] v, Ptr[] p) {
      boolean indexed = f.name.contains("Elements");
      int at = indexed ? f.name.contains("Range") ? 5 : 3 : 0; // the indices
      long count = f.name.contains("Range") ? v[3] : indexed ? v[1] : v[2], instances = f.name.endsWith("Instanced") ? v[v.length - 1] : 1;
      int type = indexed ? (int) v[at - 1] : 0;
      MemorySegment indices = null;
      int elements = indexed ? state(0x8895) : 0;
      if (indexed) {
        boolean valid = count > 0 && (type == 0x1401 || type == 0x1403 || type == 0x1405);
        if (elements != 0) {
          v[at] = p[at] == null ? 0 : p[at].value();
          MemorySegment size = take(4).fill((byte) 0);
          invoke(fns.get("glGetBufferParameteriv"), ELEMENTS, 0x8764, size.address());
          if (valid && (v[at] < 0 || v[at] > size.get(JAVA_INT, 0) - count * width(type))) { error(0x502); return; }
        }
        else if (valid) {
          if (p[at] == null || p[at].offset()) { error(0x502); return; }
          indices = take(count * width(type));
          p[at].in(indices);
          v[at] = indices.address();
        } else v[at] = one; // nothing is read
      }
      int without = 0, clients = 0;
      for (int i = 0; i < ATTRIBUTES; i++) if ((arrays.enabled & 1 << i) != 0) {
        if (arrays.client[i] != null) clients |= 1 << i;
        else if (arrays.buffer[i] == 0) without |= 1 << i;
      }
      if (clients != 0 && count > 0 && instances > 0) {
        long last = indexed ? last(indices, v[at], count, type) : v[1] + count - 1;
        if (last < 0) return;
        clients(clients, last, instances);
      }
      // The library would follow a null pointer here. Without the array the attribute has its constant value.
      for (int i = 0; i < ATTRIBUTES; i++) if ((without & 1 << i) != 0) invoke(fns.get("glDisableVertexAttribArray"), i);
      Map<String, Integer> external = share.programs.isEmpty() ? null : share.programs.get(state(0x8b8d));
      if (external == null) invoke(f, v);
      else {
        int unit = state(0x84e0);
        Map<Integer, Integer> was = new LinkedHashMap<>();
        for (int location : external.values()) {
          MemorySegment value = take(4);
          invoke(fns.get("glGetUniformiv"), state(0x8b8d), location, value.address());
          int texture = 0x84c0 + value.get(JAVA_INT, 0);
          if (was.containsKey(texture)) continue;
          invoke(activeTexture, texture);
          was.put(texture, swap());
        }
        invoke(f, v);
        for (var e : was.entrySet()) {
          invoke(activeTexture, e.getKey());
          invoke(bindTexture, TEXTURE_2D, e.getValue());
        }
        invoke(activeTexture, unit);
      }
      for (int i = 0; i < ATTRIBUTES; i++) if ((without & 1 << i) != 0) invoke(fns.get("glEnableVertexAttribArray"), i);
    }

    /** The largest index of a draw, or -1. */
    private long last(MemorySegment indices, long offset, long count, int type) {
      if (indices == null) {
        long size = count * width(type), from = invoke(fns.get("glMapBufferRange"), ELEMENTS, offset, size, 1);
        if (from == 0) return -1; // outside the buffer: the error stands
        indices = MemorySegment.ofAddress(from).reinterpret(size);
      } else offset = -1;
      boolean restart = invoke(fns.get("glIsEnabled"), 0x8d69) != 0;
      long most = type == 0x1401 ? 255 : type == 0x1403 ? 65535 : 0xffffffffL, last = 0;
      for (long i = 0; i < count; i++) {
        long k = type == 0x1401 ? indices.get(JAVA_BYTE, i) & 255 : type == 0x1403 ? indices.get(JAVA_SHORT_UNALIGNED, 2 * i) & 65535
            : indices.get(JAVA_INT_UNALIGNED, 4 * i) & 0xffffffffL;
        if (k > last && !(restart && k == most)) last = k;
      }
      if (offset >= 0) invoke(fns.get("glUnmapBuffer"), ELEMENTS);
      return last;
    }

    private void clients(int which, long last, long instances) {
      int buffer = state(0x8894);
      if (buffer != 0) invoke(bindBuffer, ARRAY, 0);
      try {
        for (int i = 0; i < ATTRIBUTES; i++) if ((which & 1 << i) != 0) {
          Client c = arrays.client[i];
          long n = arrays.divisor[i] == 0 ? last : (instances - 1) / (arrays.divisor[i] & 0xffffffffL);
          MemorySegment data = take(n * (c.stride == 0 ? c.bytes() : c.stride) + c.bytes());
          c.data.in(data);
          if (c.integer) invoke(fns.get("glVertexAttribIPointer"), i, c.size, c.type, c.stride, data.address());
          else invoke(fns.get("glVertexAttribPointer"), i, c.size, c.type, c.normalized ? 1 : 0, c.stride, data.address());
        }
      } finally { if (buffer != 0) invoke(bindBuffer, ARRAY, buffer); }
    }

    // ---- mapped buffers ----

    private static int binding(int target) {
      return switch (target) {
        case ARRAY -> 0x8894;
        case ELEMENTS -> 0x8895;
        case 0x88eb -> 0x88ed;
        case 0x88ec -> 0x88ef;
        case 0x8a11 -> 0x8a28;
        case 0x8c8e -> 0x8c8f;
        default -> target; // the copy targets are their own names. Others give an error, and 0.
      };
    }

    private Mapped map(int target, long offset, long length, int access, ArmMemory mem) {
      current();
      LOCK.lock();
      try {
        if (length > LARGEST) { error(0x505); return null; }
        // The copy starts with what the buffer has, and only a mapping for reading may be read.
        long at = invoke(fns.get("glMapBufferRange"), target, offset, length, access);
        if (at == 0) return null;
        Mapped m = new Mapped();
        m.address = at;
        m.length = (int) length;
        m.access = access;
        MemorySegment from = MemorySegment.ofAddress(at).reinterpret(length);
        boolean keep = (access & 0xc) == 0;
        if (mem == null) {
          m.java = ByteBuffer.allocateDirect(m.length).order(ByteOrder.nativeOrder());
          if (keep) MemorySegment.copy(from, 0, MemorySegment.ofBuffer(m.java), 0, length);
        } else {
          // GL_MIN_MAP_BUFFER_ALIGNMENT is not in ES, but callers do count on the start being aligned as the offset is.
          m.offset = offset & 63;
          m.guest = new byte[m.length + (int) m.offset];
          if (keep) MemorySegment.copy(from, JAVA_BYTE, 0, m.guest, (int) m.offset, m.length);
          try { m.base = mem.allocateShared(m.guest); }
          catch (IllegalArgumentException exhausted) {
            invoke(fns.get("glUnmapBuffer"), target);
            error(0x505);
            return null;
          }
          m.mem = mem;
        }
        share.mapped.put(state(binding(target)), m);
        return m;
      } finally { LOCK.unlock(); }
    }

    private void back(Mapped m, long offset, long length) {
      MemorySegment to = MemorySegment.ofAddress(m.address).reinterpret(m.length);
      if (m.java != null) MemorySegment.copy(MemorySegment.ofBuffer(m.java.duplicate().clear()), offset, to, offset, length);
      else MemorySegment.copy(m.guest, (int) (m.offset + offset), to, JAVA_BYTE, offset, (int) length);
    }

    private long unmap(Fn f, int target) {
      Mapped m = share.mapped.remove(state(binding(target)));
      if (m != null) {
        if ((m.access & 0x12) == 2) back(m, 0, m.length); // written, and not flushed by hand
        m.free();
      }
      return invoke(f, target);
    }

    private void flushed(Fn f, long[] v) {
      Mapped m = share.mapped.get(state(binding((int) v[0])));
      if (m != null && (m.access & 0x10) != 0 && v[1] >= 0 && v[2] >= 0 && v[1] <= m.length - v[2]) back(m, v[1], v[2]);
      invoke(f, v);
    }

    /** New storage unmaps a buffer. */
    private void drop(int target) {
      if (share.mapped.isEmpty()) return;
      Mapped m = share.mapped.remove(state(binding(target)));
      if (m != null) m.free();
    }

    // ---- Java's arguments ----

    private static long number(Object o) {
      return o instanceof Integer i ? i : o instanceof Long l ? l : o instanceof Float x ? Float.floatToRawIntBits(x)
          : o instanceof Boolean b ? b ? 1 : 0 : ((Number) o).longValue();
    }

    @Override Object gl(String name, Object[] a) {
      Fn f = fns.get(name);
      if (f == null) return Platform.MISSING;
      Ptr[] p = new Ptr[f.args.length];
      long[] v = new long[f.args.length];
      switch (name) {
        case "glGetString", "glGetStringi" -> { return words(name, a); }
        case "glShaderSource" -> { run(f, new long[]{number(a[0]), 1, 0, 0}, p, new String[]{(String) a[1]}); return null; }
        case "glTransformFeedbackVaryings" -> {
          String[] names = strings(a[1]);
          run(f, new long[]{number(a[0]), names.length, 0, number(a[2])}, p, names);
          return null;
        }
        case "glGetUniformIndices" -> {
          String[] names = strings(a[1]);
          JavaPtr to = new JavaPtr(a[2], a.length > 3 ? (int) a[3] : 0);
          indices(f, number(a[0]), names, to);
          return null;
        }
        case "glMapBufferRange" -> {
          Mapped m = map((int) a[0], number(a[1]), number(a[2]), (int) a[3], a.length > 4 ? (ArmMemory) a[4] : null);
          return m == null ? null : m.java != null ? m.java : (Object) (m.base + m.offset);
        }
        case "glGetBufferPointerv" -> {
          LOCK.lock();
          try {
            Mapped m = share.mapped.get(state(binding((int) a[0])));
            return m == null ? null : m.java;
          } finally { LOCK.unlock(); }
        }
        case "glGetShaderInfoLog", "glGetProgramInfoLog", "glGetShaderSource" -> {
          if (a.length != 1) break;
          int[] length = {0};
          gl(name.startsWith("glGetShader") ? "glGetShaderiv" : "glGetProgramiv", new Object[]{a[0], name.endsWith("Source") ? 0x8b88 : 0x8b84, length, 0});
          return named(f, new long[]{number(a[0]), length[0] + 1, 0, 0}, p, 2);
        }
        case "glGetActiveUniformBlockName" -> {
          if (a.length == 2) return named(f, new long[]{number(a[0]), number(a[1]), 1024, 0, 0}, p, 3);
          if (a.length == 4 && a[3] instanceof Buffer dst) {
            int bytes = Math.toIntExact(MemorySegment.ofBuffer(dst).byteSize());
            a = new Object[]{a[0], a[1], bytes, a[2], dst};
          }
        }
        case "glGetActiveAttrib", "glGetActiveUniform", "glGetTransformFeedbackVarying" -> {
          if (a[2] instanceof Integer) break;
          boolean buffers = a.length == 4;
          p[4] = new JavaPtr(a[2], buffers ? 0 : (int) a[3]);
          p[5] = new JavaPtr(a[buffers ? 3 : 4], buffers ? 0 : (int) a[5]);
          return named(f, new long[]{number(a[0]), number(a[1]), 1024, 0, 0, 0, 0}, p, 3);
        }
        default -> {}
      }
      String[] texts = null;
      int j = 0;
      for (int i = 0; i < v.length; i++) {
        String rule = f.args[i];
        Object o = a[j++];
        if (rule.equals("$")) texts = new String[]{(String) o};
        else if (rule.length() == 1 && rule.charAt(0) != '!') v[i] = number(o);
        else if (o instanceof Integer at) p[i] = new JavaPtr(null, at);
        else if (o instanceof Buffer) p[i] = new JavaPtr(o, 0);
        else {
          boolean offset = o != null || a.length - j > v.length - i - 1; // an array has one, even a null array
          int at = offset ? (int) a[j++] : 0;
          if (o != null) p[i] = new JavaPtr(o, at);
          else if (offset) throw new Vm.Thrown(new IllegalArgumentException("array == null"));
        }
      }
      long result = run(f, v, p, texts);
      return switch (f.result) {
        case 'v' -> null;
        case 'b' -> (int) (result & 255);
        case 'y', 'L' -> result;
        default -> (int) result;
      };
    }

    private static String[] strings(Object array) {
      if (!(array instanceof Object[] all)) throw new Vm.Thrown(new IllegalArgumentException("null or no array of strings"));
      String[] out = new String[all.length];
      for (int i = 0; i < out.length; i++) out[i] = (String) all[i];
      return out;
    }

    /** The two arrays of this one are as long as the names. */
    private void indices(Fn f, long program, String[] names, Ptr to) {
      current();
      LOCK.lock();
      try {
        MemorySegment list = take(8L * names.length), out = take(4L * names.length);
        for (int i = 0; i < names.length; i++) list.set(JAVA_LONG, 8L * i, text(names[i]));
        to.in(out);
        invoke(f, program, names.length, list.address(), out.address());
        to.out(out);
      } finally { done(); LOCK.unlock(); }
    }

    /** A call that writes a name of v[length - 1] bytes, whose length is argument `length` and whose text is the last. */
    private String named(Fn f, long[] v, Ptr[] p, int length) {
      int[] n = new int[1];
      byte[] text = new byte[(int) v[length - 1]];
      p[length] = new JavaPtr(n, 0);
      p[p.length - 1] = new JavaPtr(text, 0);
      run(f, v, p, null);
      return new String(text, 0, Math.max(0, Math.min(text.length, n[0])), StandardCharsets.UTF_8);
    }

    private String words(String name, Object[] a) {
      current();
      LOCK.lock();
      try {
        if ((int) a[0] == 0x1f03) {
          String[] all = extensions();
          if (name.equals("glGetString")) return String.join(" ", all);
          if ((int) a[1] >= 0 && (int) a[1] < all.length) return all[(int) a[1]];
        }
        long s = name.equals("glGetString") ? invoke(fns.get(name), (int) a[0]) : invoke(fns.get(name), (int) a[0], 0xffffffffL);
        return s == 0 ? null : string(s);
      } finally { LOCK.unlock(); }
    }

    // ---- an ARM64 processor's arguments ----

    @Override long gl(String name, ArmCpu cpu, ArmMemory mem, ArmLibc libc) {
      Fn f = fns.get(name);
      if (f == null) throw new UnsupportedOperationException("ARM64 GL call: " + name);
      if (name.equals("glGetString") || name.equals("glGetStringi")) {
        String s = words(name, new Object[]{(int) cpu.x[0], (int) cpu.x[1]});
        return s == null ? 0 : libc.literal(s);
      }
      if (name.equals("glMapBufferRange")) {
        Mapped m = map((int) cpu.x[0], cpu.x[1], cpu.x[2], (int) cpu.x[3], mem);
        return m == null ? 0 : m.base + m.offset;
      }
      long[] v = new long[f.args.length];
      Ptr[] p = new Ptr[v.length];
      String[] texts = null;
      for (int i = 0, x = 0, d = 0; i < v.length; i++) {
        String rule = f.args[i];
        if (rule.equals("f")) { v[i] = (int) cpu.v[d++]; continue; }
        long raw = x < 8 ? cpu.x[x] : mem.read(cpu.x[31] + 8L * (x - 8), 8);
        x++;
        if (rule.equals("$")) texts = new String[]{mem.string(raw, 1 << 16)};
        else if (rule.equals("i")) v[i] = (int) raw;
        else if (rule.equals("b")) v[i] = (raw & 255) != 0 ? 1 : 0; // the bits above are not specified
        else if (rule.length() == 1 && rule.charAt(0) != '!') v[i] = raw;
        else if (raw != 0) p[i] = new ArmPtr(mem, raw);
      }
      if (name.equals("glShaderSource") || name.equals("glTransformFeedbackVaryings") || name.equals("glGetUniformIndices")) {
        if (v[1] < 0 || v[1] > 4096 || p[2] == null) { error(0x501); return 0; }
        texts = new String[(int) v[1]];
        long lengths = name.equals("glShaderSource") ? cpu.x[3] : 0;
        for (int i = 0; i < texts.length; i++) {
          long at = mem.read(cpu.x[2] + 8L * i, 8);
          int n = lengths == 0 ? -1 : (int) mem.read(lengths + 4L * i, 4);
          if (n > 8 << 20) { error(0x501); return 0; }
          texts[i] = n < 0 ? mem.string(at) : new String(mem.get(at, n), StandardCharsets.UTF_8);
        }
        p[2] = null;
        if (name.equals("glGetUniformIndices")) {
          if (p[3] != null) indices(f, v[0], texts, p[3]);
          return 0;
        }
      }
      long result = run(f, v, p, texts);
      return f.result == 'b' ? result & 255 : f.result == 'i' ? result & 0xffffffffL : result;
    }
  }
}
