package dev.apksim.art;

import static dev.apksim.art.ArmGl.*;
import dev.apksim.art.Vm.Obj;
import java.nio.ByteBuffer;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;
import java.util.WeakHashMap;

/** The display of the two Java EGL bindings and of translated ARM64 EGL. Its contexts draw on the GPU ({@link Gles}) or in software, here and
 * in SoftwareTriangles. Buffers use the same top-down ARGB rows as GuestSurface. The software contexts'
 * ES 2.0/3.0 supports color, depth, stencil, blending, culling, VBO/EBO/VAO, 2D textures and a strict shader subset. */
final class SoftwareEgl {
  private static final int BAD_ACCESS = 0x3002, BAD_ALLOC = 0x3003, BAD_ATTRIBUTE = 0x3004,
      BAD_CONFIG = 0x3005, BAD_MATCH = 0x3009, BAD_NATIVE_WINDOW = 0x300b, BAD_SURFACE = 0x300d, CONTEXT_LOST = 0x300e;
  private static final int NONE = 0x3038, WIDTH = 0x3057, HEIGHT = 0x3056, VERSION = 0x3098;
  static final int ES_MAJOR = 3;
  private static final int MAX_SIDE = 4096;
  private final String displayType, contextType, surfaceType, configType;
  SoftwareEgl(String prefix) { this(prefix, null); }
  SoftwareEgl(String prefix, SoftwareEgl shared) {
    errors = shared == null ? ThreadLocal.withInitial(() -> new int[]{SUCCESS}) : shared.errors;
    displayType = prefix + "EGLDisplay;";
    contextType = prefix + "EGLContext;";
    surfaceType = prefix + "EGLSurface;";
    configType = prefix + "EGLConfig;";
  }
  private final ThreadLocal<int[]> errors;
  private final WeakHashMap<Thread, Binding> bindings = new WeakHashMap<>();
  // A Java context can own native mappings without ever exporting its EGL handle.
  private final Set<Context> contexts = new HashSet<>(), pending = new HashSet<>();
  // A standalone SurfaceTexture owns its producers. Keep only weak references here so that an
  // app can release both after eglDestroySurface, and reuse the producer across repeated binds.
  private final WeakHashMap<Obj, java.lang.ref.WeakReference<GuestSurface>> textures = new WeakHashMap<>();

  private GuestSurface window(Vm vm, Obj target) {
    if (target.data instanceof Surfaces.Texture view) return view.eglWindow(target);
    if (target.data instanceof GuestSurface surface) return surface;
    if (!target.type.equals(Textures.TYPE) || target.data == null) return null;
    var saved = textures.get(target);
    GuestSurface surface = saved == null ? null : saved.get();
    if (surface == null) {
      surface = (GuestSurface) vm.construct(GuestSurface.SURFACE, "(" + Textures.TYPE + ")V", target).data;
      textures.put(target, new java.lang.ref.WeakReference<>(surface));
    }
    return surface;
  }

  private static final int RGBA = 1, RGBX = 2, CONFIG_ID = 0x3028;
  private Obj display, rgba, rgbx;
  private int serial, generation, users;
  // Java EGL14 and translated native callers exchange the same opaque IDs. Keep an
  // exported object alive until destruction, even if Java drops its last reference.
  private final java.util.Map<Integer, Obj> exported = new java.util.HashMap<>();

  /** Each native EGLImage retains one guest buffer. Texture binding snapshots its current pixels. */
  private record Image(ArmBitmaps buffers, long handle) {
    void release() { buffers.release(handle); }
  }
  private final java.util.Map<Long, Image> images = new java.util.HashMap<>();

  synchronized long createImage(Obj dpy, long context, int target, ArmBitmaps buffers, long handle, int[] attrs) {
    if (display == null || display != dpy) { setError(BAD_DISPLAY); return 0; }
    if (rgba == null) { setError(NOT_INITIALIZED); return 0; }
    if (context != 0) { setError(BAD_CONTEXT); return 0; }
    if (target != 0x3140) { setError(BAD_PARAMETER); return 0; } // EGL_NATIVE_BUFFER_ANDROID
    if (attrs != null) for (int i = 0; i < attrs.length && attrs[i] != NONE; i += 2) {
      if (attrs[i] != 0x30d2 || i + 1 >= attrs.length || (attrs[i+1] & ~1) != 0) {
        setError(BAD_PARAMETER);
        return 0;
      }
    }
    if (!buffers.retain(handle)) { setError(BAD_PARAMETER); return 0; }
    long id = ++serial;
    images.put(id, new Image(buffers, handle));
    setError(SUCCESS);
    return id;
  }

  synchronized int destroyImage(Obj dpy, long id) {
    if (display == null || display != dpy) { setError(BAD_DISPLAY); return 0; }
    if (rgba == null) { setError(NOT_INITIALIZED); return 0; }
    Image image = images.remove(id);
    if (image == null) { setError(BAD_PARAMETER); return 0; }
    image.release();
    setError(SUCCESS);
    return 1;
  }

  void targetImage(Context c, int target, long id) {
    if (target != 0x8d65 && target != 0xde1) { c.error(0x500); return; }
    Image image;
    synchronized (this) {
      image = images.get(id);
      if (image == null || !image.buffers.retain(image.handle)) { c.error(0x501); return; }
    }
    try {
      Textures.Frame frame = image.buffers.frame(image.handle);
      if (frame == null || !c.target().image(target, frame)) c.error(0x502);
    } finally { image.release(); }
  }

  synchronized int nativeHandle(Object value) {
    if (!(value instanceof Obj obj) || !(obj.data instanceof Handle h)) return 0;
    if (obj == display || rgba != null && h.generation == generation) exported.put(h.id, obj);
    return h.id;
  }

  synchronized Obj fromNative(long id) {
    return id == (int) id ? exported.get((int) id) : null;
  }

  static class Handle {
    Obj legacy;
    int id, generation;
  }
  static final class Context extends Handle {
    final int major, configId;
    final SoftwareTriangles triangles; // null on the GPU
    final Gles.Context gpu; // null in software
    Gles.Target target() { return gpu != null ? gpu : triangles; }
    final GlFramebuffers fb = new GlFramebuffers();
    Context(Context share, int major, Gles.Context gpu, int configId) {
      this.major = major;
      this.configId = configId;
      this.gpu = gpu;
      triangles = gpu != null ? null : new SoftwareTriangles(share == null ? null : share.triangles);
    }
    // glGetFloatv returns the clamped values before quantization to the surface's RGBA8.
    final float[] clearColor = new float[4];
    int color, error;
    boolean scissor, first = true;
    int x, y, w, h, mask = -1; // the channels that a clear writes, as ARGB
    float clearDepth = 1f, depthNear = 0f, depthFar = 1f;
    int depthFunc = 0x201; // GL_LESS
    boolean depthMask = true;
    int clearStencil;
    final Stencil front = new Stencil(), back = new Stencil();
    int blendSrcRgb = 1, blendDstRgb = 0, blendSrcAlpha = 1, blendDstAlpha = 0; // GL_ONE, GL_ZERO
    int blendEqRgb = 0x8006, blendEqAlpha = 0x8006; // GL_FUNC_ADD
    float blendR, blendG, blendB, blendA;
    int cullFace = 0x405, frontFace = 0x901; // GL_BACK, GL_CCW
    int unpackAlignment = 4, packAlignment = 4;
    final java.util.Set<Integer> enabled = new java.util.HashSet<>(java.util.Set.of(0xbd0)); // dithering
    final int[] viewport = new int[4];
    void error(int code) {
      if (gpu != null) gpu.error(code);
      else if (error == 0) error = code;
    }
  }
  /** Front and back faces have separate state and share one 8-bit stencil plane. */
  static final class Stencil {
    int func = 0x207, ref, mask = -1, write = -1;
    int fail = 0x1e00, depthFail = 0x1e00, pass = 0x1e00;

    private static boolean valid(int op) {
      return op == 0 || op == 0x150a || op >= 0x1e00 && op <= 0x1e03 || op == 0x8507 || op == 0x8508;
    }

    void set(Context c, String name, Object[] a, int i) {
      int first = (int) a[i];
      if (name.startsWith("glStencilMask")) write = first;
      else if (name.startsWith("glStencilFunc")) {
        if (first < 0x200 || first > 0x207) { c.error(0x500); return; }
        func = first;
        ref = Math.max(0, Math.min(255, (int) a[i + 1]));
        mask = (int) a[i + 2];
      } else {
        int second = (int) a[i + 1], third = (int) a[i + 2];
        if (!valid(first) || !valid(second) || !valid(third)) { c.error(0x500); return; }
        fail = first;
        depthFail = second;
        pass = third;
      }
    }

    void apply(byte[] plane, int i, int op) {
      if (op == 0x1e00) return; // KEEP
      int old = plane[i] & 255;
      int value = switch (op) {
        case 0 -> 0;
        case 0x1e01 -> ref;
        case 0x1e02 -> Math.min(255, old + 1);
        case 0x1e03 -> Math.max(0, old - 1);
        case 0x150a -> ~old;
        case 0x8507 -> old + 1;
        case 0x8508 -> old - 1;
        default -> throw new AssertionError(op);
      };
      plane[i] = (byte) (old & ~write | value & write);
    }
  }

  // Keep a window's recycling policy until the final terminate, even if its Java handle
  // went away. Neither its framebuffer nor the guest's discarded snapshots need to stay live.
  private final java.util.Set<Pictures> windows = new java.util.HashSet<>();

  // Surfaces that a context on the GPU has drawn to: their buffers go once they are destroyed and in no thread's binding.
  private final Set<Surface> drawn = new HashSet<>(), doomed = new HashSet<>();

  private static void releaseGpu(Surface s) {
    Gles gles = s.gpu == null ? null : Gles.opened();
    if (gles != null) gles.release(s);
  }

  static final class Pictures {
    private java.util.WeakHashMap<Obj, Boolean> retired;
    private boolean closed;

    synchronized void retire(Obj bitmap) {
      if (closed) recycle(bitmap);
      else {
        if (retired == null) retired = new java.util.WeakHashMap<>();
        retired.put(bitmap, true);
      }
    }

    synchronized void close() {
      closed = true;
      if (retired != null) retired.keySet().forEach(Pictures::recycle);
      retired = null;
    }

    static void recycle(Obj bitmap) {
      if (bitmap.data instanceof java.awt.image.BufferedImage image) {
        bitmap.data = new Bitmaps.Gone(image.getWidth(), image.getHeight());
        image.flush();
      }
    }
  }

  static final class Surface extends Handle {
    int configId;
    Pictures pictures;
    GuestSurface window;
    ArmWindow.Producer producer;
    boolean fixed; // geometry of the allocated buffer, before a later setBuffersGeometry
    boolean resizeWindow() { return producer == null ? resize(window.width(), window.height()) : producer.resize(this); }
    void disconnect() {
      if (producer != null) producer.disconnect();
      producer = null;
    }
    int width, height, swap = 0x3095; // EGL_BUFFER_DESTROYED
    int[] pixels;
    Object gpu; // what a context on the GPU draws into. A swap copies it to the pixels
    float[] depth;
    boolean hasDepth = true, hasStencil = true;
    byte[] stencil;
    byte[] stencilBuffer() {
      if (stencil == null) stencil = new byte[width * height];
      return stencil;
    }
    double sampleX = .5, sampleY = .5;
    int interval = 1;
    long shown;
    Long presentationTime; // EGL_ANDROID_presentation_time persists across swaps until changed
    boolean resize(int w, int h) {
      if (w < 0 || h < 0 || w > MAX_SIDE || h > MAX_SIDE) return false;
      if (w != width || h != height || pixels == null) {
        pixels = new int[w * h];
        depth = null; // allocate only on clear or test
        stencil = null;
      }
      width = w;
      height = h;
      return true;
    }
    float[] depthBuffer() {
      if (depth == null || depth.length != width * height) {
        depth = new float[width * height];
        Arrays.fill(depth, 1f);
      }
      return depth;
    }
  }
  private record Binding(Obj context, Obj draw, Obj read) {}

  // Destroy and the last terminate invalidate handles immediately. A current context
  // keeps its share group until unbound, even on another thread or display generation.
  private void collect() {
    doomed.removeIf(s -> {
      for (var entry : bindings.entrySet())
        if ((entry.getValue().draw.data == s || entry.getValue().read.data == s) && entry.getKey().isAlive()) return false;
      releaseGpu(s);
      return true;
    });
    pending.removeIf(c -> {
      for (var entry : bindings.entrySet())
        if (entry.getValue().context.data == c && entry.getKey().isAlive()) return false;
      if (c.gpu != null) c.gpu.release();
      else c.triangles.release();
      return true;
    });
  }

  private Obj make(Vm vm, String type, Handle data) {
    Obj obj = vm.allocate(type);
    data.id = ++serial;
    data.generation = generation;
    obj.data = data;
    return obj;
  }

  private boolean live(Object value, Class<?> kind) {
    return value instanceof Obj o && o.data instanceof Handle h && kind.isInstance(h) && h.generation == generation;
  }

  private static int attr(Object[] a, int index, int key, int fallback) {
    int[] list = (int[]) a[index];
    if (list != null) for (int i = (int) a[index + 1]; i < list.length && list[i] != NONE; i += 2)
      if (list[i] == key) return list[i + 1];
    return fallback;
  }

  // Both choices use the same backing store. The Java chooser can also request a visual without alpha.
  private int configId(Object value) {
    return value == rgba ? RGBA : value == rgbx ? RGBX : 0;
  }

  private static int configValue(int id, int key) {
    return switch (key) {
      case 0x3020 -> id == RGBA ? 32 : 24; // buffer size
      case 0x3021 -> id == RGBA ? 8 : 0; // alpha
      case 0x3022, 0x3023, 0x3024 -> 8; // RGB
      case 0x3025 -> 24; // depth
      case 0x3026 -> 8; // stencil
      case 0x3031, 0x3032, 0x303d -> 0; // samples, luminance
      case CONFIG_ID -> id;
      case 0x302a, 0x302c -> MAX_SIDE;
      case 0x302b -> MAX_SIDE * MAX_SIDE;
      case 0x3033 -> 1 | 4 | 0x400; // pbuffer, window, preserved swap
      case 0x3040 -> 4 | 0x40; // ES 2 | ES 3
      case 0x3042 -> 0; // no conformant renderer
      case 0x3027, 0x302f, 0x3034 -> NONE;
      case 0x302e -> id; // Android RGBA_8888 (1) or RGBX_8888 (2)
      case 0x303c -> 1; // max swap interval
      case 0x3142 -> 1; // EGL_RECORDABLE_ANDROID: window buffers can be read by consumers
      case 0x302d, 0x3039, 0x303a, 0x303b -> 0;
      default -> -1;
    };
  }

  private static boolean accepts(int[] attrs, int offset, int id) {
    if (attrs == null) return true;
    for (int i = offset; i < attrs.length && attrs[i] != NONE; i += 2) {
      int key = attrs[i], want = attrs[i + 1], have = configValue(id, key);
      if (want == -1) continue;
      if (have < 0) throw new IllegalArgumentException();
      if (key == 0x3033 || key == 0x3040 || key == 0x3042) {
        if ((have & want) != want) return false;
      } else if (key >= 0x3020 && key <= 0x3026 || key == 0x3031 || key == 0x3032) {
        if (have < want) return false;
      } else if (have != want) return false;
    }
    return true;
  }

  /** Native EGL enumerates only the backing RGBA config. Return the count or -1 on error. */
  synchronized int nativeConfigs(Obj dpy, int[] attrs, Obj[] dest) {
    try {
      if (display == null || display != dpy) { setError(BAD_DISPLAY); return -1; }
      if (rgba == null) { setError(NOT_INITIALIZED); return -1; }
      setError(SUCCESS);
      if (!accepts(attrs, 0, RGBA) || dest != null && dest.length == 0) return 0;
      if (dest != null) dest[0] = rgba;
      return 1;
    } catch (IndexOutOfBoundsException | IllegalArgumentException e) {
      setError(BAD_ATTRIBUTE);
      return -1;
    } finally {
      if (!pending.isEmpty() || !doomed.isEmpty()) collect();
    }
  }

  private static void put(Object[] a, int index, int value) {
    if (a[index] != null) ((int[]) a[index])[(int) a[index + 1]] = value;
  }

  private Object fail(Vm vm, String type, int error) {
    errors.get()[0] = error;
    return type.equals("Ljava/lang/String;") ? null : type.startsWith("L") ? vm.framework.context.instance(type) : 0;
  }

  private synchronized Binding binding() { return bindings.get(Thread.currentThread()); }
  boolean current() { return binding() != null; }
  Context currentContext() { Binding b = binding(); return b == null ? null : (Context) b.context.data; }
  void setError(int code) { errors.get()[0] = code; }

  synchronized void releaseThread() {
    Binding was = bindings.remove(Thread.currentThread());
    if (was != null && ((Context) was.context.data).gpu != null) ((Context) was.context.data).gpu.unbind();
    errors.remove();
    if (!pending.isEmpty() || !doomed.isEmpty()) collect();
  }

  private record Post(int[] pixels, int width, int height, boolean fixed, long time, Binding readback) {}

  Object call(Vm vm, String name, String type, Object[] a) {
    if (!name.equals("eglGetError")) errors.get()[0] = SUCCESS;
    if (name.equals("eglReleaseThread")) { releaseThread(); return 1; }
    Object out = locked(vm, name, type, a);
    if (out instanceof Post post) {
      Surface s = (Surface) ((Obj) a[1]).data;
      if (post.readback != null) {
        // The swap began with a live surface. Its current binding keeps the buffer alive
        // through readback, even if another thread destroys the surface while we wait.
        Gles.Context gpu = ((Context) post.readback.context.data).gpu;
        if (!gpu.read(s)) return fail(vm, type, CONTEXT_LOST);
        boolean next;
        synchronized (this) {
          next = rgba != null && live(a[1], Surface.class);
          if (next && !s.resizeWindow()) return fail(vm, type, BAD_ALLOC);
        }
        if (next && !gpu.bind(s, (Surface) post.readback.read.data)) return fail(vm, type, BAD_ALLOC);
      }
      // A listener may destroy this very surface. Notify it outside the display lock.
      s.window.post(post.pixels, post.width, post.height, post.width, post.time, s.pictures, post.fixed);
      pace(vm, s);
      return 1;
    }
    return out;
  }

  /** A swap returns when the display has taken the frame, at the configured rate, if anybody sees the window. No lock is held meanwhile. */
  private static void pace(Vm vm, Surface s) {
    long now = System.nanoTime(), due = s.shown + s.interval * vm.framework.frameNanos();
    if (s.window == null || !s.window.watched || s.interval == 0 || s.shown == 0 || due <= now) { s.shown = now; return; }
    s.shown = due;
    for (; now < due && !Thread.currentThread().isInterrupted(); now = System.nanoTime()) Pacing.park(due - now);
  }

  private synchronized Object locked(Vm vm, String name, String type, Object[] a) {
    Binding active = binding();
    Thread me = Thread.currentThread();
    try {
      switch (name) {
        case "eglGetError" -> { int was = errors.get()[0]; errors.get()[0] = SUCCESS; return was; }
        case "eglGetDisplay" -> {
          if ((int) a[0] != 0) return fail(vm, type, BAD_PARAMETER);
          if (!vm.framework.graphics.gles) return fail(vm, type, SUCCESS); // no matching display is not an error
          if (display == null) display = make(vm, displayType, new Handle());
          return display;
        }
        case "eglGetCurrentDisplay" -> { return active == null ? vm.framework.context.instance(displayType) : display; }
        case "eglGetCurrentContext" -> { return active == null ? vm.framework.context.instance(contextType) : active.context; }
        case "eglGetCurrentSurface" -> {
          int which = (int) a[0];
          if (which != 0x3059 && which != 0x305a) return fail(vm, type, BAD_PARAMETER);
          return active == null ? vm.framework.context.instance(surfaceType) : which == 0x3059 ? active.draw : active.read;
        }
        case "eglWaitGL", "eglWaitNative", "eglWaitClient" -> { return 1; } // all colour operations are synchronous
        case "eglBindAPI" -> { return (int) a[0] == 0x30a0 ? 1 : fail(vm, type, BAD_PARAMETER); }
        case "eglQueryAPI" -> { return 0x30a0; }
      }
      if (a.length == 0 || display == null || a[0] != display) return fail(vm, type, BAD_DISPLAY);
      if (name.equals("eglInitialize")) {
        users++; // the display stays until the last of them has terminated it
        if (rgba == null) {
          generation++;
          rgba = make(vm, configType, new Handle());
          rgbx = make(vm, configType, new Handle());
        }
        put(a, 1, 1);
        put(a, 3, 4);
        return 1;
      }
      if (name.equals("eglTerminate")) {
        if (users > 0 && --users == 0) {
          pending.addAll(contexts);
          contexts.clear();
          rgba = rgbx = null;
          for (Obj obj : exported.values()) if (obj.data instanceof Surface s) s.disconnect();
          doomed.addAll(drawn);
          drawn.clear();
          windows.forEach(Pictures::close);
          windows.clear();
          exported.clear();
          for (Image image : images.values()) image.release();
          images.clear();
          nativeHandle(display);
        }
        return 1;
      }
      if (rgba == null) return fail(vm, type, NOT_INITIALIZED);
      switch (name) {
        case "eglQueryString" -> {
          return switch ((int) a[1]) {
            case 0x3053 -> "apksim";
            case 0x3054 -> "1.4";
            case 0x3055 -> "EGL_KHR_create_context EGL_ANDROID_recordable EGL_ANDROID_presentation_time " +
                "EGL_KHR_image_base EGL_ANDROID_image_native_buffer EGL_ANDROID_get_native_client_buffer";
            case 0x308d -> "OpenGL_ES";
            default -> fail(vm, type, BAD_PARAMETER);
          };
        }
        case "eglChooseConfig", "eglGetConfigs" -> {
          int n = name.equals("eglChooseConfig") ? 3 : 1;
          Object[] dest = (Object[]) a[n];
          int size = (int) a[n + 2], count = 0;
          if (size < 0) return fail(vm, type, BAD_PARAMETER);
          // Keep RGBA first for callers that take a single result. A null array asks for the full count.
          for (int id = RGBA; id <= RGBX; id++) {
            if (n == 3 && !accepts((int[]) a[1], (int) a[2], id)) continue;
            if (dest != null) {
              if (count == size) break;
              dest[(int) a[n + 1] + count] = id == RGBA ? rgba : rgbx;
            }
            count++;
          }
          put(a, n + 3, count);
          return 1;
        }
        case "eglGetConfigAttrib" -> {
          int id = configId(a[1]);
          if (id == 0) return fail(vm, type, BAD_CONFIG);
          int value = configValue(id, (int) a[2]);
          if (value < 0) return fail(vm, type, BAD_ATTRIBUTE);
          put(a, 3, value);
          return 1;
        }
        case "eglCreateContext" -> {
          int id = configId(a[1]);
          if (id == 0) return fail(vm, type, BAD_CONFIG);
          if (a[2] != vm.framework.context.instance(contextType) && !live(a[2], Context.class)) return fail(vm, type, BAD_CONTEXT);
          int version = attr(a, 3, VERSION, 1);
          if (version != 2 && version != 3) return fail(vm, type, BAD_MATCH);
          Context share = (Context) ((Obj) a[2]).data;
          Gles gles = share == null || share.gpu != null ? Gles.get() : null; // a group shares one kind
          // A virtual worker may resume on a different carrier after any park. Keep its
          // own contexts in software without disabling the GPU for platform threads.
          if (gles != null && !gles.canBind()) gles = null;
          Gles.Context gpu = gles == null ? null : gles.context(share == null ? null : share.gpu);
          if (gpu == null && share != null && share.gpu != null) return fail(vm, type, BAD_ALLOC);
          if (gpu == null && gles != null) Gles.failed("no context");
          Context c = new Context(share, version, gpu, id);
          contexts.add(c);
          return make(vm, contextType, c);
        }
        case "eglCreatePbufferSurface", "eglCreateWindowSurface" -> {
          int id = configId(a[1]);
          if (id == 0) return fail(vm, type, BAD_CONFIG);
          Surface s = new Surface();
          s.configId = id;
          if (name.equals("eglCreatePbufferSurface")) {
            if (!s.resize(attr(a, 2, WIDTH, 0), attr(a, 2, HEIGHT, 0))) return fail(vm, type, BAD_ALLOC);
          } else {
            if (a[2] instanceof ArmWindow windows) {
              s.producer = windows.connect((long) a[5]);
              if (s.producer != null) s.window = s.producer.surface();
            } else if (a[2] instanceof Obj target) s.window = window(vm, target);
            if (s.window == null || !s.window.valid()) {
              s.disconnect();
              return fail(vm, type, BAD_NATIVE_WINDOW);
            }
            if (!s.resizeWindow()) {
              s.disconnect();
              return fail(vm, type, BAD_ALLOC);
            }
          }
          if (s.window != null && s.window.textureView()) {
            s.pictures = new Pictures();
            windows.add(s.pictures);
          }
          Obj obj = make(vm, surfaceType, s);
          // Publish the native producer under the same lock as eglTerminate, which must disconnect it.
          if (s.producer != null) nativeHandle(obj);
          return obj;
        }
        case "eglDestroyContext", "eglDestroySurface" -> {
          boolean context = name.equals("eglDestroyContext");
          if (!live(a[1], context ? Context.class : Surface.class)) return fail(vm, type, context ? BAD_CONTEXT : BAD_SURFACE);
          Handle h = (Handle) ((Obj) a[1]).data;
          if (h instanceof Surface s) {
            s.disconnect();
            if (drawn.remove(s)) doomed.add(s);
            if (windows.remove(s.pictures)) s.pictures.close();
          }
          exported.remove(h.id);
          if (h instanceof Context c && contexts.remove(c)) pending.add(c);
          h.generation = -1; // a current binding keeps its storage until unbound
          return 1;
        }
        case "eglMakeCurrent" -> {
          Obj draw = (Obj) a[1], read = (Obj) a[2], ctx = (Obj) a[3];
          if (ctx == vm.framework.context.instance(contextType)) {
            if (draw != vm.framework.context.instance(surfaceType) || read != draw) return fail(vm, type, BAD_MATCH);
            if (active != null && ((Context) active.context.data).gpu != null) ((Context) active.context.data).gpu.unbind();
            bindings.remove(me);
            return 1;
          }
          if (!live(ctx, Context.class)) return fail(vm, type, BAD_CONTEXT);
          if (!live(draw, Surface.class) || !live(read, Surface.class)) return fail(vm, type, BAD_SURFACE);
          bindings.keySet().removeIf(t -> !t.isAlive());
          for (Binding b : bindings.values()) if (b != active && (b.context == ctx || b.draw == draw || b.read == draw
              || b.draw == read || b.read == read)) return fail(vm, type, BAD_ACCESS);
          Context c = (Context) ctx.data;
          if (c.gpu != null) {
            if (!c.gpu.canBind()) return fail(vm, type, BAD_ACCESS);
            if (!c.gpu.bind((Surface) draw.data, (Surface) read.data)) return fail(vm, type, BAD_ALLOC);
            drawn.add((Surface) draw.data);
            drawn.add((Surface) read.data);
          } else if (active != null && ((Context) active.context.data).gpu != null) ((Context) active.context.data).gpu.unbind();
          if (c.first) {
            c.first = false;
            c.viewport[2] = c.w = ((Surface) draw.data).width;
            c.viewport[3] = c.h = ((Surface) draw.data).height;
          }
          bindings.put(me, new Binding(ctx, draw, read));
          return 1;
        }
        case "eglQueryContext" -> {
          if (!live(a[1], Context.class)) return fail(vm, type, BAD_CONTEXT);
          Context c = (Context) ((Obj) a[1]).data;
          int key = (int) a[2];
          if (key != VERSION && key != CONFIG_ID) return fail(vm, type, BAD_ATTRIBUTE);
          put(a, 3, key == VERSION ? c.major : c.configId);
          return 1;
        }
        case "eglSurfaceAttrib" -> {
          if (!live(a[1], Surface.class)) return fail(vm, type, BAD_SURFACE);
          int value = (int) a[3];
          if ((int) a[2] != 0x3093 || (value != 0x3094 && value != 0x3095)) return fail(vm, type, BAD_ATTRIBUTE);
          ((Surface) ((Obj) a[1]).data).swap = value;
          return 1;
        }
        case "eglSwapInterval" -> {
          if (active == null) return fail(vm, type, BAD_CONTEXT);
          ((Surface) active.draw.data).interval = Math.max(0, Math.min(1, (int) a[1])); // clamped to what the configuration has
          return 1;
        }
        case "eglPresentationTimeANDROID" -> {
          if (!live(a[1], Surface.class)) return fail(vm, type, BAD_SURFACE);
          Surface s = (Surface) ((Obj) a[1]).data;
          if (s.window == null) return fail(vm, type, BAD_SURFACE);
          s.presentationTime = (long) a[2];
          return 1;
        }
        case "eglQuerySurface", "eglSwapBuffers" -> {
          if (!live(a[1], Surface.class)) return fail(vm, type, BAD_SURFACE);
          Surface s = (Surface) ((Obj) a[1]).data;
          if (name.equals("eglQuerySurface")) {
            int key = (int) a[2];
            int value = switch (key) {
              case WIDTH -> s.width;
              case HEIGHT -> s.height;
              case CONFIG_ID -> s.configId;
              case 0x3093 -> s.swap;
              default -> -1;
            };
            if (value < 0) return fail(vm, type, BAD_ATTRIBUTE);
            put(a, 3, value);
          } else if (s.window != null) {
            // Closing an ImageReader abandons its queue. The EGL producer can still finish its swaps.
            if (!s.window.valid()) return s.window.imageReader() ? 1
                : fail(vm, type, s.window.activityWindow() ? BAD_SURFACE : BAD_NATIVE_WINDOW);
            boolean readback = active != null && active.draw == a[1] && ((Context) active.context.data).gpu != null;
            Post post = new Post(s.pixels, s.width, s.height, s.fixed,
                s.presentationTime == null ? (s.window.isEncoder() ? System.nanoTime() : vm.framework.nowNanos()) : s.presentationTime,
                readback ? active : null);
            if (!readback && !s.resizeWindow()) return fail(vm, type, BAD_ALLOC);
            return post;
          }
          return 1;
        }
        default -> { return Platform.MISSING; }
      }
    } catch (IndexOutOfBoundsException | IllegalArgumentException e) {
      return fail(vm, type, BAD_ATTRIBUTE);
    } finally {
      if (!pending.isEmpty() || !doomed.isEmpty()) collect();
    }
  }

  private static final String[] EXTENSIONS = {"GL_OES_element_index_uint", "GL_OES_EGL_image_external", "GL_OES_EGL_image_external_essl3"};
  private static final String EXTENSION_STRING = String.join(" ", EXTENSIONS);

  static float[] floatState(Context c, int key) {
    return switch (key) {
      case 0xc22 -> c.clearColor;
      case 0xb73 -> new float[]{c.clearDepth};
      case 0xb70 -> new float[]{c.depthNear, c.depthFar};
      case 0x8005 -> new float[]{c.blendR, c.blendG, c.blendB, c.blendA};
      default -> null;
    };
  }

  static boolean[] booleanState(Context c, int key) {
    return switch (key) {
      case 0xb72 -> new boolean[]{c.depthMask};
      case 0xc23 -> new boolean[]{(c.mask & 0xff0000) != 0, (c.mask & 0xff00) != 0, (c.mask & 255) != 0, (c.mask >>> 24) != 0};
      default -> CAPABILITIES.contains(key) ? new boolean[]{c.enabled.contains(key)} : null;
    };
  }

  private static float clamp01(float v) { return Math.max(0f, Math.min(1f, v)); }

  private static final java.util.Set<Integer> CAPABILITIES = java.util.Set.of(0xb44, 0xb71, 0xb90, 0xbd0, 0xbe2, 0xc11, 0x8037, 0x809e, 0x80a0);

  private static boolean validBlendFactor(int f) {
    return f == 0 || f == 1 || (f >= 0x300 && f <= 0x308) || (f >= 0x8001 && f <= 0x8004);
  }
  private static boolean validBlendEquation(int eq) {
    return eq == 0x8006 || eq == 0x8007 || eq == 0x8008 || eq == 0x800a || eq == 0x800b;
  }

  private static int mask(Object on, int shift) { return (int) on != 0 ? 255 << shift : 0; }

  private static void fill(int[] pixels, int from, int to, Context c) {
    if (c.mask == -1) Arrays.fill(pixels, from, to, c.color);
    else for (int i = from; i < to; i++) pixels[i] = pixels[i] & ~c.mask | c.color & c.mask;
  }

  // Report this read's success independently of any earlier, unconsumed GL error.
  boolean readRgba(int x, int y, int w, int h, ByteBuffer dest) {
    Binding b = binding();
    Context c = (Context) b.context.data;
    Surface s = c.fb.read == 0 ? (Surface) b.read.data : c.fb.read(c);
    if (s == null) return false;
    if (w < 0 || h < 0 || w > MAX_SIDE || h > MAX_SIDE) { c.error(0x501); return false; }
    if (w == 0 || h == 0) return true;
    int rowBytes = ((w * 4 + c.packAlignment - 1) / c.packAlignment) * c.packAlignment;
    long needed = (long) (h - 1) * rowBytes + (long) w * 4;
    if (needed > dest.remaining()) throw new Vm.Thrown(new IllegalArgumentException("buffer too small"));
    ByteBuffer rgba = dest.duplicate();
    int base = rgba.position();
    for (int j = 0; j < h; j++) {
      rgba.position(base + j * rowBytes);
      for (int i = 0; i < w; i++) {
        int col = x + i, row = s.height - 1 - (y + j);
        int argb = col < 0 || col >= s.width || row < 0 || row >= s.height ? 0 : s.pixels[row * s.width + col];
        rgba.putInt(Integer.rotateLeft(argb, 8));
      }
    }
    return true;
  }

  Object gl(String name, Object[] a) {
    Gles.Context gpu = currentContext().gpu;
    if (gpu != null) return gpu.gl(name, a);
    if (name.equals("glReadPixels")) {
      if ((int) a[4] != 0x1908 || (int) a[5] != 0x1401 || !(a[6] instanceof ByteBuffer dest)) return Platform.MISSING;
      readRgba((int) a[0], (int) a[1], (int) a[2], (int) a[3], dest);
      return null;
    }
    Binding b = binding();
    Context c = (Context) b.context.data;
    Surface s = (Surface) b.draw.data;
    if (name.equals("glDeleteTextures")) c.fb.forgetTextures(c, a);
    if (name.contains("Framebuffer") || name.contains("Renderbuffer") ||
        (name.equals("glBindTexture") || name.equals("glTexParameteri") ||
         name.equals("glTexImage3D") || name.equals("glTexSubImage3D")) && (int) a[0] == 0x8c1a)
      return c.fb.command(c, (Surface) b.read.data, s, name, a);
    if (c.fb.draw != 0 && (name.equals("glClear") || name.equals("glDrawArrays") || name.equals("glDrawElements")))
      return c.fb.draw(c, name, a);
    return draw(c, s, name, a);
  }

  static Object draw(Context c, Surface s, String name, Object[] a) {
    switch (name) {
      case "glGetError" -> { int code = c.error; c.error = 0; return code; }
      case "glClearColor" -> {
        for (int i = 0; i < 4; i++) c.clearColor[i] = clamp01(Gfx.f(a[i]));
        c.color = Math.round(255 * c.clearColor[3]) << 24 | Math.round(255 * c.clearColor[0]) << 16
            | Math.round(255 * c.clearColor[1]) << 8 | Math.round(255 * c.clearColor[2]);
      }
      case "glEnable", "glDisable" -> {
        int cap = (int) a[0];
        if (!CAPABILITIES.contains(cap)) c.error(0x500);
        else if (name.equals("glEnable")) c.enabled.add(cap);
        else c.enabled.remove(cap);
        c.scissor = c.enabled.contains(0xc11);
      }
      case "glIsEnabled" -> {
        if (!CAPABILITIES.contains((int) a[0])) c.error(0x500);
        return c.enabled.contains((int) a[0]) ? 1 : 0;
      }
      case "glColorMask" -> c.mask = mask(a[3], 24) | mask(a[0], 16) | mask(a[1], 8) | mask(a[2], 0);
      case "glClearDepthf" -> c.clearDepth = clamp01(Gfx.f(a[0]));
      case "glDepthFunc" -> {
        int fn = (int) a[0];
        if (fn < 0x200 || fn > 0x207) c.error(0x500);
        else c.depthFunc = fn;
      }
      case "glDepthMask" -> c.depthMask = (int) a[0] != 0;
      case "glDepthRangef" -> { c.depthNear = clamp01(Gfx.f(a[0])); c.depthFar = clamp01(Gfx.f(a[1])); }
      case "glBlendFunc" -> {
        int src = (int) a[0], dst = (int) a[1];
        if (!validBlendFactor(src) || !validBlendFactor(dst)) c.error(0x500);
        else { c.blendSrcRgb = c.blendSrcAlpha = src; c.blendDstRgb = c.blendDstAlpha = dst; }
      }
      case "glBlendFuncSeparate" -> {
        int sr = (int) a[0], dr = (int) a[1], sa = (int) a[2], da = (int) a[3];
        if (!validBlendFactor(sr) || !validBlendFactor(dr) || !validBlendFactor(sa) || !validBlendFactor(da)) c.error(0x500);
        else { c.blendSrcRgb = sr; c.blendDstRgb = dr; c.blendSrcAlpha = sa; c.blendDstAlpha = da; }
      }
      case "glBlendEquation" -> {
        int eq = (int) a[0];
        if (!validBlendEquation(eq)) c.error(0x500);
        else c.blendEqRgb = c.blendEqAlpha = eq;
      }
      case "glBlendEquationSeparate" -> {
        int rgb = (int) a[0], alpha = (int) a[1];
        if (!validBlendEquation(rgb) || !validBlendEquation(alpha)) c.error(0x500);
        else { c.blendEqRgb = rgb; c.blendEqAlpha = alpha; }
      }
      case "glBlendColor" -> {
        c.blendR = clamp01(Gfx.f(a[0]));
        c.blendG = clamp01(Gfx.f(a[1]));
        c.blendB = clamp01(Gfx.f(a[2]));
        c.blendA = clamp01(Gfx.f(a[3]));
      }
      case "glCullFace" -> {
        int mode = (int) a[0];
        if (mode != 0x404 && mode != 0x405 && mode != 0x408) c.error(0x500);
        else c.cullFace = mode;
      }
      case "glFrontFace" -> {
        int mode = (int) a[0];
        if (mode != 0x900 && mode != 0x901) c.error(0x500);
        else c.frontFace = mode;
      }
      case "glPixelStorei" -> {
        int pname = (int) a[0], param = (int) a[1];
        if (pname != 0xcf5 && pname != 0xd05) c.error(0x500);
        else if (param != 1 && param != 2 && param != 4 && param != 8) c.error(0x501);
        else if (pname == 0xcf5) c.unpackAlignment = param;
        else c.packAlignment = param;
      }
      case "glClearStencil" -> c.clearStencil = (int) a[0];
      case "glStencilFunc", "glStencilMask", "glStencilOp", "glStencilFuncSeparate", "glStencilMaskSeparate", "glStencilOpSeparate" -> {
        int i = name.endsWith("Separate") ? 1 : 0, face = i == 0 ? 0x408 : (int) a[0];
        if (face != 0x404 && face != 0x405 && face != 0x408) { c.error(0x500); break; }
        if (face != 0x405) c.front.set(c, name, a, i);
        if (face != 0x404) c.back.set(c, name, a, i);
      }
      case "glLineWidth", "glPolygonOffset", "glHint" -> {}
      case "glGetString" -> {
        switch ((int) a[0]) {
          case 0x1f00 -> { return "apksim"; }
          case 0x1f01 -> { return "apksim software"; }
          case 0x1f02 -> { return "OpenGL ES " + c.major + ".0 apksim"; }
          case 0x1f03 -> { return EXTENSION_STRING; }
          case 0x8b8c -> { return c.major >= 3 ? "OpenGL ES GLSL ES 3.00" : "OpenGL ES GLSL ES 1.00"; }
          default -> c.error(0x500);
        }
      }
      case "glScissor" -> {
        if ((int) a[2] < 0 || (int) a[3] < 0) c.error(0x501);
        else { c.x = (int) a[0]; c.y = (int) a[1]; c.w = (int) a[2]; c.h = (int) a[3]; }
      }
      case "glViewport" -> {
        if ((int) a[2] < 0 || (int) a[3] < 0) c.error(0x501);
        else for (int i = 0; i < 4; i++) c.viewport[i] = (int) a[i];
      }
      case "glGetStringi" -> {
        int index = (int) a[1];
        if ((int) a[0] != 0x1f03) c.error(0x500);
        else if (index < 0 || index >= EXTENSIONS.length) c.error(0x501);
        else return EXTENSIONS[index];
      }
      case "glGetFloatv" -> {
        float[] value = floatState(c, (int) a[0]);
        if (value == null) return Platform.MISSING;
        if (a[1] instanceof java.nio.FloatBuffer out) {
          if (out.remaining() < value.length) throw new Vm.Thrown(new IllegalArgumentException("short float buffer"));
          out.put(out.position(), value);
        } else if (a[1] instanceof float[] out) {
          int offset = (int) a[2];
          if (offset < 0 || offset > out.length - value.length) throw new Vm.Thrown(new IllegalArgumentException("short float array"));
          System.arraycopy(value, 0, out, offset, value.length);
        } else return Platform.MISSING;
      }
      case "glGetBooleanv" -> {
        boolean[] value = booleanState(c, (int) a[0]);
        if (value == null) return Platform.MISSING;
        if (a[1] instanceof java.nio.IntBuffer out) {
          if (out.remaining() < value.length) throw new Vm.Thrown(new IllegalArgumentException("short boolean buffer"));
          for (int i = 0; i < value.length; i++) out.put(out.position() + i, value[i] ? 1 : 0);
        } else if (a[1] instanceof boolean[] out) {
          int offset = (int) a[2];
          if (offset < 0 || offset > out.length - value.length) throw new Vm.Thrown(new IllegalArgumentException("short boolean array"));
          System.arraycopy(value, 0, out, offset, value.length);
        } else return Platform.MISSING;
      }
      case "glGetIntegerv" -> {
        int[] value = switch ((int) a[0]) {
          case 0xba2 -> c.viewport;
          case 0x8b8d -> new int[]{c.triangles.current()};
          case 0x8ca6 -> new int[]{c.fb.draw};
          case 0x8caa -> new int[]{c.fb.read};
          case 0xc02 -> new int[]{c.fb.read == 0 ? 0x405 : 0x8ce0}; // GL_READ_BUFFER
          case 0x8ca7 -> new int[]{c.fb.render};
          case 0x8d57 -> new int[]{4}; // GL_MAX_SAMPLES
          case 0x8c1d -> new int[]{c.fb.texture(c)};
          case 0x8869 -> new int[]{16}; // GL_MAX_VERTEX_ATTRIBS
          case 0x8872, 0x8b4d -> new int[]{16}; // GL_MAX_TEXTURE_IMAGE_UNITS / COMBINED
          case 0x821b -> new int[]{c.major}; // GL_MAJOR_VERSION
          case 0x821c -> new int[]{0}; // GL_MINOR_VERSION
          case 0x87fe -> new int[]{0}; // GL_NUM_PROGRAM_BINARY_FORMATS
          case 0x821d -> new int[]{EXTENSIONS.length}; // GL_NUM_EXTENSIONS
          case 0x8d67 -> new int[]{c.triangles.boundExternalTexture()};
          case 0x84e0 -> new int[]{0x84c0 + c.triangles.activeTexture()}; // GL_ACTIVE_TEXTURE
          case 0x8069 -> new int[]{c.triangles.boundTexture()}; // GL_TEXTURE_BINDING_2D
          case 0x8894 -> new int[]{c.triangles.arrayBuffer()}; // GL_ARRAY_BUFFER_BINDING
          case 0x8895 -> new int[]{c.triangles.elementArrayBuffer()}; // GL_ELEMENT_ARRAY_BUFFER_BINDING
          case 0xcf5 -> new int[]{c.unpackAlignment};
          case 0xd05 -> new int[]{c.packAlignment};
          case 0xb74 -> new int[]{c.depthFunc};
          case 0xd57 -> new int[]{c.fb.stencilBits()};
          case 0xb91 -> new int[]{c.clearStencil};
          case 0xb92 -> new int[]{c.front.func};
          case 0xb93 -> new int[]{c.front.mask};
          case 0xb94 -> new int[]{c.front.fail};
          case 0xb95 -> new int[]{c.front.depthFail};
          case 0xb96 -> new int[]{c.front.pass};
          case 0xb97 -> new int[]{c.front.ref};
          case 0xb98 -> new int[]{c.front.write};
          case 0x8800 -> new int[]{c.back.func};
          case 0x8801 -> new int[]{c.back.fail};
          case 0x8802 -> new int[]{c.back.depthFail};
          case 0x8803 -> new int[]{c.back.pass};
          case 0x8ca3 -> new int[]{c.back.ref};
          case 0x8ca4 -> new int[]{c.back.mask};
          case 0x8ca5 -> new int[]{c.back.write};
          case 0xb45 -> new int[]{c.cullFace};
          case 0xb46 -> new int[]{c.frontFace};
          case 0x80c9 -> new int[]{c.blendSrcRgb};
          case 0x80c8 -> new int[]{c.blendDstRgb};
          case 0xc10 -> new int[]{c.x, c.y, c.w, c.h};
          case 0xd33 -> new int[]{MAX_SIDE}; // largest texture
          case 0xd3a -> new int[]{MAX_SIDE, MAX_SIDE}; // largest viewport
          default -> null;
        };
        if (value == null) return Platform.MISSING;
        if (a[1] instanceof java.nio.IntBuffer out) {
          if (out.remaining() < value.length) throw new Vm.Thrown(new IllegalArgumentException("remaining() < " + value.length));
          for (int i = 0; i < value.length; i++) out.put(out.position() + i, value[i]);
          return null;
        }
        if (!(a[1] instanceof int[] out)) return Platform.MISSING;
        if ((int) a[2] < 0 || (int) a[2] > out.length - value.length) throw new Vm.Thrown(new IllegalArgumentException("short array"));
        System.arraycopy(value, 0, out, (int) a[2], value.length);
      }
      case "glClear" -> {
        int mask = (int) a[0];
        if ((mask & ~0x4500) != 0) c.error(0x501);
        else {
          if ((mask & 0x4000) != 0) {
            if (!c.scissor && c.mask == -1) Arrays.fill(s.pixels, c.color);
            else if (!c.scissor) fill(s.pixels, 0, s.pixels.length, c);
            else {
              int x = Math.max(0, c.x), right = (int) Math.min(s.width, (long) c.x + c.w);
              long top = Math.min(s.height, (long) c.y + c.h);
              if (right > x) for (int y = Math.max(0, c.y); y < top; y++) {
                int row = (s.height - 1 - y) * s.width;
                fill(s.pixels, row + x, row + right, c);
              }
            }
          }
          if ((mask & 0x0400) != 0 && s.hasStencil && (c.front.write & 255) != 0) {
            byte[] stencil = s.stencilBuffer();
            int write = c.front.write & 255;
            int left = c.scissor ? Math.max(0, c.x) : 0, bottom = c.scissor ? Math.max(0, c.y) : 0;
            int right = c.scissor ? (int) Math.min(s.width, (long) c.x + c.w) : s.width;
            int top = c.scissor ? (int) Math.min(s.height, (long) c.y + c.h) : s.height;
            if (right > left) for (int y = bottom; y < top; y++) {
              int row = (s.height - 1 - y) * s.width;
              if (write == 255) Arrays.fill(stencil, row + left, row + right, (byte) c.clearStencil);
              else for (int i = row + left; i < row + right; i++)
                stencil[i] = (byte) (stencil[i] & ~write | c.clearStencil & write);
            }
          }
          if ((mask & 0x0100) != 0 && c.depthMask && s.hasDepth) {
            float[] depth = s.depthBuffer();
            if (!c.scissor) Arrays.fill(depth, c.clearDepth);
            else {
              int x = Math.max(0, c.x), right = (int) Math.min(s.width, (long) c.x + c.w);
              long top = Math.min(s.height, (long) c.y + c.h);
              if (right > x) for (int y = Math.max(0, c.y); y < top; y++) {
                int row = (s.height - 1 - y) * s.width;
                Arrays.fill(depth, row + x, row + right, c.clearDepth);
              }
            }
          }
        }
      }
      case "glFlush", "glFinish" -> {} // all writes have already completed
      default -> { return c.triangles.gl(c, s, name, a); }
    }
    return null;
  }
}
