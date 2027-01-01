package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Graphics2D;
import java.awt.image.BufferedImage;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;

/** A SurfaceView's software buffer. Guest callbacks run on the UI thread, posts may come from a raster worker. */
final class GuestSurface {
  static final String VIEW = "Landroid/view/SurfaceView;";
  static final String HOLDER = "Landroid/view/SurfaceHolder;";
  static final String SURFACE = "Landroid/view/Surface;";
  final Vm vm;
  Object reader;
  int readerFormat;
  boolean standaloneTexture;
  volatile boolean cameraFrame;
  final Obj holder, surface;
  private final List<Object> callbacks = new ArrayList<>();
  private volatile int width, height;
  private volatile boolean valid;
  private int fixedWidth, fixedHeight, format = 4, activeFormat;
  private boolean creating;
  final boolean watched; // a view shows it, so its producer goes at the display's rate
  private BufferedImage image;
  interface FrameSink { void accept(BufferedImage frame, long timestamp); }
  private volatile FrameSink sink;
  private volatile Obj texture;
  private Runnable unregister;
  private boolean released;
  private Obj owner; // the Surface whose release ends this producer. Any other one of it only lets go
  private boolean shared; // a parcel took it to another Surface, so no release ends it
  private final boolean persistent;
  enum ConsumerType { TEXTURE, IMAGE_READER, ACTIVITY, ENCODER }
  private final ConsumerType consumer;
  private GuestCanvas locked;
  private Obj lockedBy;
  private BufferedImage back;
  private long lastUnlockNs = Long.MIN_VALUE;

  /** A surface whose frames go to an image reader or a texture. */
  GuestSurface(Vm vm, int width, int height, Consumer<BufferedImage> sink) {
    this(vm, width, height, sink, false);
  }

  GuestSurface(Vm vm, int width, int height, Consumer<BufferedImage> sink, boolean watched) {
    this(vm, watched, ConsumerType.TEXTURE);
    this.sink = (frame, time) -> sink.accept(frame);
    follow(width, height);
  }

  GuestSurface(Vm vm, int width, int height, ConsumerType consumer, FrameSink sink) {
    this(vm, false, consumer);
    this.sink = sink;
    follow(width, height);
  }

  GuestSurface(Vm vm, int width, int height, Surfaces.Texture view) {
    this(vm, true, ConsumerType.TEXTURE);
    sink = view;
    follow(width, height);
  }

  synchronized void follow(int w, int h) {
    if (released || w == width && h == height) return;
    image = back = null;
    width = w;
    height = h;
    activeFormat = format;
    valid = w > 0 && h > 0;
  }

  GuestSurface(Vm vm) { this(vm, true, null); }

  private GuestSurface(Vm vm, boolean watched, ConsumerType consumer) {
    this(vm, watched, consumer, false);
  }

  private GuestSurface(Vm vm, boolean watched, ConsumerType consumer, boolean persistent) {
    this.consumer = consumer;
    this.persistent = persistent;
    this.vm = vm;
    this.watched = watched;
    holder = vm.allocate(HOLDER);
    owner = surface = vm.allocate(SURFACE);
    holder.data = surface.data = this;
  }

  static GuestSurface persistent(Vm vm) {
    GuestSurface s = new GuestSurface(vm, false, ConsumerType.ENCODER, true);
    s.follow(1, 1);
    return s;
  }

  boolean valid() { return valid; }
  boolean isPersistent() { return persistent; }
  boolean isEncoder() { return consumer == ConsumerType.ENCODER; }

  synchronized void attach(int w, int h, FrameSink next) {
    if (released || !valid) throw new IllegalArgumentException("Surface has already been released");
    sink = next;
    follow(w, h);
  }

  synchronized void detach(FrameSink current) {
    if (sink == current) sink = null;
  }
  static GuestSurface activity(Vm vm) { return new GuestSurface(vm, true, ConsumerType.ACTIVITY); }
  boolean activityWindow() { return consumer == ConsumerType.ACTIVITY; }
  boolean imageReader() { return consumer == ConsumerType.IMAGE_READER; }
  boolean textureView() { return sink instanceof Surfaces.Texture; }
  boolean painted() { return image != null; }
  int width() { return width; }
  int height() { return height; }

  /** Rotation belongs to the display. A reader or a standalone texture gets the actual decoder
   * buffer, even when its default size differs. An encoder fits that picture to its input size. */
  synchronized boolean video(int[] argb, int w, int h, int degrees, long timestamp) {
    if (!valid) return false;
    if (w <= 0 || h <= 0 || (long) w * h != argb.length) throw new IllegalArgumentException("Invalid video buffer");
    BufferedImage decoded = Scratch.over(argb, w, h);
    if (imageReader() || standaloneTexture) {
      posted(decoded, timestamp);
      return true;
    }
    int rotation = watched && degrees % 90 == 0 ? Math.floorMod(degrees, 360) : 0;
    if (image == null) image = GuestCanvas.buffer(width, height);
    Graphics2D g = image.createGraphics();
    try {
      g.setComposite(java.awt.AlphaComposite.Src);
      switch (rotation) {
        case 90 -> g.translate(width, 0);
        case 180 -> g.translate(width, height);
        case 270 -> g.translate(0, height);
      }
      g.rotate(Math.toRadians(rotation));
      boolean sideways = rotation == 90 || rotation == 270;
      g.drawImage(decoded, 0, 0, sideways ? height : width, sideways ? width : height, null);
    } finally { g.dispose(); }
    posted(image, timestamp);
    return true;
  }

  /** A frame of premultiplied ARGB words. The caller keeps the array. */
  void post(int[] argb, int w, int h, int stride) {
    post(argb, w, h, stride, vm.framework.nowNanos());
  }

  void post(int[] argb, int w, int h, int stride, long timestamp) {
    post(argb, w, h, stride, timestamp, null, false);
  }

  synchronized void post(int[] argb, int w, int h, int stride, long timestamp, SoftwareEgl.Pictures pictures, boolean fixed) {
    if (!valid) return;
    boolean resized = width != w || height != h;
    // A SurfaceTexture always receives the drawn size. Other consumers discard a stale
    // frame after a resize, but an explicitly sized native buffer fills the whole surface.
    boolean scale = resized && consumer != ConsumerType.TEXTURE;
    if (scale && !fixed) return;
    if (stride < w || ((long) h - 1) * stride + w > argb.length)
      throw new IllegalArgumentException("Invalid Surface buffer");
    BufferedImage frame;
    if (resized && !scale) frame = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB_PRE);
    else {
      if (image == null) image = new BufferedImage(width, height, BufferedImage.TYPE_INT_ARGB_PRE);
      frame = image;
    }
    int[] out = pixels(frame);
    if (scale) {
      for (int y = 0; y < height; y++) {
        int row = (int) ((long) y * h / height) * stride;
        for (int x = 0; x < width; x++) out[y * width + x] = argb[row + (int) ((long) x * w / width)];
      }
    } else {
      for (int y = 0; y < h; y++) System.arraycopy(argb, y * stride, out, y * w, w);
    }
    if (sink instanceof Surfaces.Texture view) { POSTED.increment(); view.posted(frame, pictures); }
    else posted(frame, timestamp);
  }

  void post(byte[] rgba, int w, int h) { post(rgba, w, h, false, 1); }

  /** A native producer may choose its own buffer size. Keep the surface at the consumer's resolution
   * so the next canvas can pick up these pixels. Drop a stale frame from a producer following a resize. */
  synchronized void post(byte[] rgba, int w, int h, boolean fixed, int format) {
    boolean scale = width != w || height != h;
    if (!valid || scale && !fixed) return;
    if (image == null) image = new BufferedImage(width, height, BufferedImage.TYPE_INT_ARGB_PRE);
    int[] out = pixels(image);
    var bytes = java.nio.ByteBuffer.wrap(rgba).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    var from = bytes.asIntBuffer();
    var shorts = format == 4 ? bytes.asShortBuffer() : null;
    int opaque = format == 2 ? 0xff000000 : 0;
    for (int y = 0, i = 0; y < height; y++) {
      int row = scale ? (int) ((long) y * h / height) * w : i;
      for (int x = 0; x < width; x++) {
        int at = scale ? row + (int) ((long) x * w / width) : i;
        if (shorts != null) {
          int p = shorts.get(at) & 65535;
          out[i++] = 0xff000000 | (p >>> 11) * 255 / 31 << 16 | (p >> 5 & 63) * 255 / 63 << 8 | (p & 31) * 255 / 31;
        } else {
          int p = from.get(at); // ABGR to ARGB
          out[i++] = opaque | p & 0xff00ff00 | (p & 255) << 16 | p >>> 16 & 255;
        }
      }
    }
    posted(image, vm.framework.nowNanos());
  }

  /** Buffers that surfaces have taken: the frames of code that draws by itself, which {@code frames} leaves out. */
  static final java.util.concurrent.atomic.LongAdder POSTED = new java.util.concurrent.atomic.LongAdder();

  private void posted(BufferedImage frame, long timestamp) {
    POSTED.increment();
    if (sink != null) sink.accept(frame, timestamp);
    else vm.framework.surfacePosted();
  }

  /** The next frame to draw on, which starts as the last one, or empty for a canvas that records. Null without a surface. */
  private synchronized Object lock(Obj by, Obj dirty, boolean hardware) {
    if (by.data != this) throw new Vm.Thrown(new IllegalStateException("Surface has already been released.")); // on another thread, just now
    if (!valid && activityWindow()) throw new Vm.Thrown(new IllegalArgumentException("Window disconnected"));
    if (!valid) return null;
    if (locked != null) throw new Vm.Thrown(new IllegalArgumentException("Surface was already locked"));
    prepareBack(hardware);
    locked = hardware ? GuestCanvas.window(back) : new GuestCanvas(GuestCanvas.graphics(back), width, height, null);
    lockedBy = by;
    if (dirty != null) {
      if (image == null) vm.call(dirty, "set", "(IIII)V", 0, 0, width, height); // there is no last frame around it
      vm.call(locked.peer, "clipRect", "(Landroid/graphics/Rect;)Z", dirty);
    }
    return locked.peer;
  }
  private static int[] pixels(BufferedImage i) { return ((java.awt.image.DataBufferInt) i.getRaster().getDataBuffer()).getData(); }

  private void prepareBack(boolean hardware) {
    if (back == null || back.getWidth() != width || back.getHeight() != height) back = GuestCanvas.buffer(width, height);
    int[] to = pixels(back);
    if (hardware || image == null) java.util.Arrays.fill(to, 0);
    else System.arraycopy(pixels(image), 0, to, 0, to.length);
  }

  /** Use the same back buffer as lockHardwareCanvas, with a software retry on GPU failure. */
  synchronized boolean render(RenderNodes.Node root) {
    if (!valid) return false;
    if (locked != null) throw new Vm.Thrown(new IllegalStateException("Surface is locked"));
    prepareBack(true);
    GuestCanvas.window(back, canvas -> { if (root != null) canvas.node(root); });
    swap();
    return true;
  }

  private synchronized void unlock(Object canvas) {
    if (locked == null || locked.peer != canvas)
      throw new Vm.Thrown(new IllegalArgumentException("canvas object must be the same instance that was previously returned by lockCanvas"));
    if (!close()) return;
    if (released) throw new Vm.Thrown(new IllegalStateException("Surface has already been released."));
    // follow() retires both buffers on resize, even if a canvas is still locked.
    if (!valid || back == null || back.getWidth() != width || back.getHeight() != height) return;
    swap();
  }

  /** Ends the locked canvas. False when its frame is lost. */
  private boolean close() {
    GuestCanvas canvas = locked;
    locked = null;
    lockedBy = null;
    try {
      canvas.close();
      return true;
    } catch (Gpu.Failed e) {
      // Only the app can draw it again: this frame is dropped, and the next one is drawn in software.
      Gpu.failed(e);
      return false;
    }
  }

  private void swap() {
    long timestamp;
    if (consumer == ConsumerType.ENCODER) {
      long now = System.nanoTime();
      timestamp = lastUnlockNs == Long.MIN_VALUE ? now : Math.max(lastUnlockNs + 1000L, now);
      lastUnlockNs = timestamp;
    } else timestamp = vm.framework.nowNanos();
    BufferedImage drawn = back;
    back = image;
    image = drawn;
    posted(image, timestamp);
  }

  synchronized void draw(Graphics2D g, int w, int h) {
    if (!valid || image == null) return;
    if (!alpha(activeFormat)) { // the display leaves out what alpha the app wrote
      g.setColor(java.awt.Color.BLACK);
      g.fillRect(0, 0, w, h);
    }
    g.drawImage(image, 0, 0, w, h, null);
  }

  /** Whether pixels of a PixelFormat have an alpha channel. */
  private static boolean alpha(int format) {
    return switch (format) { case -3, -2, 1, 6, 7, 8, 10, 22, 43 -> true; default -> false; };
  }

  void size(View v) {
    int w = fixedWidth > 0 ? fixedWidth : v.width, h = fixedHeight > 0 ? fixedHeight : v.height;
    if (!v.attached || v.visibility != 0 || w <= 0 || h <= 0) {
      detach();
      return;
    }
    if ((long) w * h > 16_777_216) throw new IllegalArgumentException("oversize Surface");
    if (valid && width == w && height == h && format == activeFormat) return;
    creating = !valid;
    synchronized (this) {
      image = null;
      width = w;
      height = h;
      activeFormat = format;
      valid = true;
      surface.data = this; // the app may have released the last one
    }
    // Never hold the pixel lock during callbacks. These can block until a native worker has drawn.
    try {
      var listeners = List.copyOf(callbacks);
      if (creating) for (Object o : listeners) vm.call(o, "surfaceCreated", "(" + HOLDER + ")V", holder);
      for (Object o : listeners) {
        if (!valid) return; // the app took the view away when it heard of the surface
        vm.call(o, "surfaceChanged", "(" + HOLDER + "III)V", holder, activeFormat, w, h);
      }
    } finally {
      creating = false;
    }
  }

  void detach() {
    if (!valid) return;
    try {
      for (Object o : List.copyOf(callbacks)) vm.call(o, "surfaceDestroyed", "(" + HOLDER + ")V", holder);
    } finally {
      release();
    }
  }

  private synchronized void release() {
    valid = false;
    image = back = null;
    width = height = 0;
  }

  /** A Surface constructed from a texture owns its producer, even when the framework
   * allocated its Java peer separately. */
  void producer(Obj peer, Obj texture, Runnable unregister) {
    this.texture = texture;
    this.unregister = unregister;
    owner = peer;
    peer.data = this;
  }

  Obj texture() { return texture; }

  /** Another Surface of the same producer: for ANativeWindow_toSurface, and for a consumer that keeps the producer
   * when the app's own Surface lets go of it. */
  Obj wrapper() {
    Obj peer = vm.allocate(SURFACE);
    peer.data = this;
    return peer;
  }

  /** Written to a parcel: the Surfaces read from it outlive this one. */
  synchronized void share() { shared = true; }

  void release(Obj peer) {
    Runnable remove;
    synchronized (this) {
      if (shared || peer != owner) {
        peer.data = null;
        if (locked != null && lockedBy == peer) close(); // it cannot unlock any more, and the others share the lock
        return;
      }
      released = true;
      release();
      remove = unregister;
      unregister = null;
      texture = null;
      sink = null;
    }
    // A texture resize takes the queue lock before the producer lock.
    if (remove != null) remove.run();
  }

  Object invoke(Obj self, String method, Object[] a) {
    switch (method) {
      case "addCallback(Landroid/view/SurfaceHolder$Callback;)V" -> {
        if (!callbacks.contains(a[0])) callbacks.add(a[0]);
      }
      case "removeCallback(Landroid/view/SurfaceHolder$Callback;)V" -> callbacks.remove(a[0]);
      case "lockCanvas()Landroid/graphics/Canvas;" -> { return lock(self, null, false); }
      case "lockCanvas(Landroid/graphics/Rect;)Landroid/graphics/Canvas;", "lockHardwareCanvas()Landroid/graphics/Canvas;",
          "lockHardwareWideColorGamutCanvas()Landroid/graphics/Canvas;" -> {
        Object canvas = lock(self, a.length == 0 ? null : (Obj) a[0], a.length == 0);
        if (canvas == null && self != holder) throw new Vm.Thrown(new IllegalStateException("Surface has already been released."));
        return canvas;
      }
      case "unlockCanvasAndPost(Landroid/graphics/Canvas;)V" -> unlock(a[0]);
      // The app's say in the display's rate and its frame queue: this display keeps its own rate.
      case "setFrameRate(FI)V", "setFrameRate(FII)V", "clearFrameRate()V", "setProducerThrottlingEnabled(Z)V" -> {}
      case "setKeepScreenOn(Z)V", "setType(I)V" -> {} // the screen never sleeps, and a type has meant nothing since Android 3
      case "getSurface()Landroid/view/Surface;" -> { return surface; }
      case "getSurfaceFrame()Landroid/graphics/Rect;" -> {
        Obj rect = vm.allocate("Landroid/graphics/Rect;");
        vm.call(rect, "set", "(IIII)V", 0, 0, width, height);
        return rect;
      }
      case "setFormat(I)V" -> { format = (int) a[0]; vm.framework.invalidate(); }
      case "setFixedSize(II)V", "setSizeFromLayout()V" -> {
        fixedWidth = a.length == 0 ? 0 : (int) a[0];
        fixedHeight = a.length == 0 ? 0 : (int) a[1];
        vm.framework.invalidate();
      }
      case "isCreating()Z" -> { return creating ? 1 : 0; }
      case "isValid()Z" -> { return valid ? 1 : 0; }
      case "release()V" -> release(self);
      default -> throw new UnsupportedOperationException("Surface." + method);
    }
    return null;
  }
}
