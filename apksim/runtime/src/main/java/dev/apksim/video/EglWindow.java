package dev.apksim.video;

import android.graphics.Bitmap;
import android.graphics.PixelFormat;
import android.view.TextureView;
import android.view.View;
import dev.apksim.DirectBuffers;
import dev.apksim.Host;
import dev.apksim.HostOs;
import dev.apksim.gl.Gl;
import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.nio.ByteBuffer;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;

/**
 * An EGL window surface on a {@link SurfaceTarget}: a TextureView, SurfaceView or window, an encoder's input Surface
 * ({@link InputSurface}), an ImageReader, or a standalone SurfaceTexture read with updateTexImage. EGL has no window to
 * draw into here, so the surface is a pbuffer (ShadowSimEGL14), and each swap reads it back and publishes it to its
 * consumer ({@link VideoSurfaces} or {@link SurfaceTarget}), as the display or BufferQueue would take the buffer on a
 * device (issues 900 and 1146). A window whose consumer changed size gets a pbuffer of the new size after a swap, under
 * the handle the app has.
 *
 * <p>While nothing shows the screen ({@link Host#unseen}) a view's frame is not read: the swap copies it into a texture, on the
 * GPU, and what asks for the view's picture later has the last one read from there ({@link #latest}). An animation that
 * nobody watches then costs no readback. The window's own buffer is left as it is, also for an app that draws over its last
 * frame (EGL_BUFFER_PRESERVED).
 */
public final class EglWindow {
  private static final int EGL_DRAW = 0x3059;
  private static final int EGL_READ = 0x305A;
  private static final int GL_BACK = 0x0405;

  /** Open windows, by the handle the app has. */
  private static final Map<Long, EglWindow> WINDOWS = new ConcurrentHashMap<>();

  private final SurfaceTarget target;
  /** Opened on a view's SurfaceTexture: once detached, keep ignoring swaps instead of treating it as standalone. */
  private final boolean forView;
  /** A taken window loses its queue permanently on detach, even if the same root gets another one. */
  private final boolean forWindow;
  private final long display;
  private final long config;
  private final boolean noAlpha;
  /** What the app calls the surface: the first pbuffer, kept until the surface is destroyed so that no other gets its address. */
  private final long handle;
  /** What GL draws into: that one, or its successor after a resize. */
  private volatile long pbuffer;
  private int width;
  private int height;
  /**
   * The texture that takes the frames nobody reads, or 0. Its name is one that no glGenTextures gives out, in the app's
   * context: so a context that has a texture of this name shares it, and no texture of the app's is ever taken for it.
   */
  private int kept;
  /** Completion of the newest copy on this display. Zero after a read, or when the producer finished it itself. */
  private long fence;
  private Boolean fences;
  /** The context [kept] was made in. Another one that swaps the window has it too if they share their textures. */
  private long keptContext;
  private int keptWidth;
  private int keptHeight;
  private boolean keptOpaque;
  /** Whether that context is OpenGL ES 3 or later: 2 otherwise. */
  private boolean keptEs3;
  /** [kept] has the newest frame, and nothing has read it. */
  private boolean unread;
  /** A frame was read from [kept]: the proof that this window's frames can be read later. */
  private boolean proven;
  /**
   * The context that reads [kept], which shares the textures of the one that made it, and the 1 by 1 surface it is current
   * on while it reads: there from the first frame kept until the window closes, so the last frame outlives the app's context.
   */
  private long reader;
  private long readerSurface;
  /** The last frame of a window that is closing, read as it closed, for whoever asks for the view's picture later. */
  private Bitmap settled;
  /** Keeping failed for this window (OpenGL ES 1, a multisampled buffer, no context that shares the texture): each swap is read. */
  private boolean readEach;
  /** Reads [kept] for whoever wants the view's picture. One object, so that {@link VideoSurfaces} can tell whose frame is waiting. */
  private final java.util.function.Supplier<Bitmap> source = this::takePinned;
  private static final java.util.concurrent.atomic.AtomicInteger KEPT_NAMES = new java.util.concurrent.atomic.AtomicInteger(0x7A5B0000);
  /** Views' frames since launch: read as they were swapped, kept, and of those read later. */
  private static final java.util.concurrent.atomic.AtomicLong READ = new java.util.concurrent.atomic.AtomicLong();
  private static final java.util.concurrent.atomic.AtomicLong KEPT = new java.util.concurrent.atomic.AtomicLong();
  private static final java.util.concurrent.atomic.AtomicLong LATER = new java.util.concurrent.atomic.AtomicLong();

  /** `stats`' glFrames: READ/KEPT/LATER. */
  public static String counts() {
    return READ + "/" + KEPT + "/" + LATER;
  }
  private final PicturePool pictures = new PicturePool();
  private ByteBuffer pixels;
  private boolean closed;
  /** eglPresentationTimeANDROID's, in nanoseconds: for every swap from then on, as on a device. */
  private volatile long time = InputSurface.NOW;

  private record Delivery(GraphicFrame frame, long time) {}

  private EglWindow(SurfaceTarget target, long display, long config, boolean noAlpha, long handle, int[] size) {
    this.target = target;
    this.forView = target.view() != null;
    this.forWindow = ShadowSimSurfaceTexture.isWindow(target.texture());
    this.display = display;
    this.config = config;
    this.noAlpha = noAlpha;
    this.handle = handle;
    pbuffer = handle;
    width = size[0];
    height = size[1];
  }

  /**
   * The size of the buffers a producer gets from [target], {width, height}, or null while no view with a size shows a
   * view's texture. An ImageReader gives its own size; a standalone SurfaceTexture its default buffer size (or 1x1).
   */
  public static int[] size(SurfaceTarget target) {
    if (target == null) return null;
    if (target.view() != null) {
      int[] size = VideoSurfaces.bufferSize(target.texture());
      if (size == null) size = VideoSurfaces.viewSize(target.texture());
      return size == null || size[1] <= 0 ? null : size;
    }
    // A detached window has no buffers, even if its texture used to have a default size.
    if (ShadowSimSurfaceTexture.isWindow(target.texture())) return null;
    int[] size = target.size();
    return size[0] <= 0 || size[1] <= 0 ? null : size;
  }

  /** Pbuffer [handle] of [size] is a window on [target]. [noAlpha]: the app chose a config without alpha. */
  public static void open(SurfaceTarget target, long display, long config, boolean noAlpha, long handle, int[] size) {
    EglWindow w = new EglWindow(target, display, config, noAlpha, handle, size);
    w.makePixels(handle);
    EglWindow gone = WINDOWS.put(handle, w);
    if (gone != null) gone.free(true);  // closed with its display by now, unless that call failed or came between: its address is this one's
  }

  /** The pbuffer that surface [handle] stands for now: itself unless it is a window that was resized. */
  public static long pbuffer(long handle) {
    EglWindow w = WINDOWS.get(handle);
    return w == null ? handle : w.pbuffer;
  }

  /** The app's handle of [pbuffer], the other way round. */
  public static long handle(long pbuffer) {
    for (EglWindow w : WINDOWS.values()) {
      if (w.pbuffer == pbuffer) return w.handle;
    }
    return pbuffer;
  }

  /** The time of what surface [handle] shows with its next swaps, if it is a window. */
  public static void time(long handle, long ns) {
    EglWindow w = WINDOWS.get(handle);
    if (w != null) w.time = ns;
  }

  /** Shown windows (including stand-ins), by handle and the System.nanoTime() their last swap counts as. */
  private static final Map<Long, Long> SWAPPED = new ConcurrentHashMap<>();

  public static void shown(long handle) {
    SWAPPED.put(handle, System.nanoTime());
  }

  /**
   * On a device a shown window's eglSwapBuffers waits until the display has taken an earlier frame. A pbuffer's returns at once,
   * so a render thread that draws all the time (GLSurfaceView's default) kept a core busy with thousands of
   * frames a second. The rate is the instance's (120, --max-fps).
   */
  private static void awaitDisplay(long handle) {
    Long last = SWAPPED.get(handle);
    if (last == null) return;
    long interval = 1_000_000_000L / dev.apksim.Features.maxFps();
    long due = last + interval;
    long now;
    while ((now = System.nanoTime()) < due && !Thread.currentThread().isInterrupted()) {
      java.util.concurrent.locks.LockSupport.parkNanos(due - now);
    }
    // The grid goes on where it was unless the frame came a whole interval late, as a display's does: neither a wakeup's
    // jitter nor a frame a few ms late adds up (a sleep here ends 3-7 ms late on a busy Mac: 48 frames a second at 60).
    SWAPPED.replace(handle, now - due > interval ? now : Math.min(due, now));
  }

  /** EGL_NO_SURFACE for a disconnected window. The pbuffer itself lives until eglDestroySurface. */
  private long swapBuffer() {
    return forWindow && target.view() == null ? 0 : pbuffer;
  }

  /** Waits for the display or room in the encoder without holding a lock. Checks the queue after the wait. */
  public static long beforeSwap(long handle) {
    awaitDisplay(handle);
    EglWindow w = WINDOWS.get(handle);
    InputSurface input = w == null ? null : InputSurface.of(w.target.texture());
    if (input != null) input.awaitRoom();
    return w == null ? handle : w.swapBuffer();
  }

  /**
   * Surface [handle] was swapped: shows its frame if it is a window. Called on the thread that swapped, with its context
   * still current. Returns the next pbuffer, or EGL_NO_SURFACE if teardown raced the swap.
   */
  public static long swapped(long handle) {
    EglWindow w = WINDOWS.get(handle);
    if (w == null) return handle;
    Delivery delivery = w.present();
    // Deliver to ImageReader / standalone SurfaceTexture outside this window's lock so a direct-executor listener cannot
    // deadlock or mutate window state reentrantly during present().
    if (delivery != null) w.target.post(delivery.frame, delivery.time);
    return w.swapBuffer();
  }

  /** Native EGL may be destroying a pbuffer or passing the wrong display. Only our own window needs closing. */
  public static void destroying(long handle, long display) {
    EglWindow w = WINDOWS.get(handle);
    if (w != null && w.display == display) close(handle);
  }

  /** The app destroys surface [handle] (which the caller does): forgets it. The view keeps its last picture, as on a device. */
  public static void close(long handle) {
    SWAPPED.remove(handle);
    EglWindow w = WINDOWS.remove(handle);
    if (w == null) return;
    w.free(false);
    if (w.pbuffer != handle) w.destroy(w.pbuffer);
  }

  /**
   * The windows open on [display]: what {@link #closeAll} is to close if an eglTerminate ends it, and none made after that.
   * Called before that eglTerminate, which may take the app's contexts: a frame that nobody has read is read now.
   */
  public static List<EglWindow> on(long display) {
    List<EglWindow> windows = WINDOWS.values().stream().filter(w -> w.display == display).toList();
    for (EglWindow w : windows) w.settle();
    return windows;
  }

  /** The display of these [windows] ended, and its surfaces with it. An eglTerminate while others use the display ends nothing. */
  public static void closeAll(List<EglWindow> windows) {
    for (EglWindow w : windows) {
      if (WINDOWS.remove(w.handle, w)) {
        SWAPPED.remove(w.handle);
        w.free(true);
      }
    }
  }

  /** [ended]: the display went, and the reader's context and surface with it. */
  private synchronized void free(boolean ended) {
    if (!ended) settle();  // no swap between settling the last picture and closing
    closed = true;
    unread = false;
    if (!ended) {
      releaseReader();
      if (readerSurface != 0) destroy(readerSurface);
    }
    fence = 0;  // eglTerminate also destroyed the display’s sync objects
    reader = 0;
    readerSurface = 0;
    DirectBuffers.free(pixels);
    pixels = null;
    pictures.retire();
  }

  private synchronized Delivery present() {
    View view = target.view();
    boolean encoded = view == null && InputSurface.of(target.texture()) != null;
    if (closed || (forView && view == null) || !target.open() || !target.drawable()) return null;
    long draw = pbuffer;
    if (current(EGL_DRAW) != draw) return null;
    long read = current(EGL_READ);
    boolean opaque = noAlpha || encoded
        || (view != null ? (view instanceof TextureView ? view.isOpaque() : target.opaque())
            : target.reader() != null && target.reader().getImageFormat() == PixelFormat.RGBX_8888);
    if (view == null && !encoded) {
      if (read != draw && !makeCurrent(draw, draw)) return null;
      MemorySegment px = pixels(width, height);
      Delivery delivery = null;
      if (readPixels(px, width, height)) {
        toBitmapOrder(width, height, opaque);
        delivery = new Delivery(target.frame(pixels, width, height), time);
      }
      int[] size = size(target);
      if (size != null && (size[0] != width || size[1] != height)) resize(size);
      if (read != draw) makeCurrent(pbuffer, read);
      return delivery;
    }
    Bitmap picture = null;
    boolean keep = view != null && !readEach && read == draw && Host.unseen() && keep(opaque);
    if (keep && !proven) {  // the first one is read at once
      picture = latest();
      proven = picture != null;
      readEach = !proven;
      if (!proven) {
        // Reader setup itself can fail. The producer still has the owning context current here.
        try (Arena a = Arena.ofConfined()) {
          deleteKept(a);
        }
        releaseReader();
      }
      keep = false;
    }
    if (keep) {
      KEPT.incrementAndGet();
      VideoSurfaces.unread(target.texture(), source);
    } else {
      if (picture == null) {
        // glReadPixels reads the context's read surface, which the app may have made another one.
        if (read != draw && !makeCurrent(draw, draw)) return null;
        forgetPicture();  // this frame is newer than a kept one
        MemorySegment px = pixels(width, height);
        picture = readPixels(px, width, height) ? picture(width, height, opaque) : null;
        if (picture != null && view != null) READ.incrementAndGet();
      } else {
        KEPT.incrementAndGet();  // the proof
      }
      if (picture != null) VideoSurfaces.publish(target.texture(), picture, time);
    }
    int[] size = size(target);
    if (size != null && (size[0] != width || size[1] != height)) resize(size);
    if (read != draw) makeCurrent(pbuffer, read);
    return null;
  }

  /**
   * Copies the frame just swapped into {@link #kept}, on the GPU, with the context's state as it was. False when this
   * window's frames cannot be kept: the frame is read as always.
   */
  private boolean keep(boolean opaque) {
    long context = address(Gl.call("eglGetCurrentContext", "P"));
    // EGL can reuse the handle of a destroyed context. Only the texture tells us whether this one shares it.
    boolean shared = kept != 0 && ((int) Gl.call("glIsTexture", "II", kept) & 0xff) != 0;
    if (!shared && kept != 0) releaseReader();  // the old reader still belongs to the old share group
    // The same producer's copies are ordered already. A different producer must not overwrite a copy still in flight.
    if (shared && context != keptContext && !awaitCopy()) {
      readEach = true;
      return false;
    }
    boolean fresh = !shared || keptWidth != width || keptHeight != height;
    boolean es3 = keptEs3;
    if (fresh || context != keptContext) {
      String version = Gl.string(Gl.call("glGetString", "PI", 0x1F02 /* GL_VERSION */));
      if (version == null || version.startsWith("OpenGL ES-")) {
        readEach = true;
        return false;
      }
      es3 = !version.startsWith("OpenGL ES 2");
    }
    int target = es3 ? 0x8CA8 /* GL_READ_FRAMEBUFFER */ : 0x8D40 /* GL_FRAMEBUFFER */;
    int framebuffer = get(es3 ? 0x8CAA /* GL_READ_FRAMEBUFFER_BINDING */ : 0x8CA6 /* GL_FRAMEBUFFER_BINDING */);
    if (framebuffer != 0) Gl.call("glBindFramebuffer", "VII", target, 0);
    int source = es3 ? get(0x0C02 /* GL_READ_BUFFER */) : GL_BACK;
    int bound = get(0x8069 /* GL_TEXTURE_BINDING_2D */);
    if (source != GL_BACK) Gl.call("glReadBuffer", "VI", GL_BACK);
    forgetPicture();
    try {
      if (fresh) {
        // These queries describe the draw framebuffer, which on ES 3 can differ from the read framebuffer.
        int draw = es3 ? get(0x8CA6 /* GL_DRAW_FRAMEBUFFER_BINDING */) : 0;
        if (draw != 0) Gl.call("glBindFramebuffer", "VII", 0x8CA9 /* GL_DRAW_FRAMEBUFFER */, 0);
        boolean multisampled = get(0x80A8 /* GL_SAMPLE_BUFFERS */) != 0;
        int format = get(0x0D55 /* GL_ALPHA_BITS */) > 0 ? 0x1908 /* GL_RGBA */ : 0x1907 /* GL_RGB */;
        if (draw != 0) Gl.call("glBindFramebuffer", "VII", 0x8CA9, draw);
        if (multisampled) {
          readEach = true;
          return false;
        }
        int name = shared ? kept : KEPT_NAMES.incrementAndGet();
        Gl.call("glBindTexture", "VII", 0x0DE1 /* GL_TEXTURE_2D */, name);
        // Leave the app's pending GL errors alone. The reader checks the attachment and proves the first copy.
        if (get(0x8069 /* GL_TEXTURE_BINDING_2D */) != name) {
          readEach = true;
          return false;
        }
        // No mipmaps, so that the texture is complete whatever its size.
        Gl.call("glTexParameteri", "VIII", 0x0DE1, 0x2801 /* GL_TEXTURE_MIN_FILTER */, 0x2600 /* GL_NEAREST */);
        Gl.call("glCopyTexImage2D", "VIIIIIIII", 0x0DE1, 0, format, 0, 0, width, height, 0);
        kept = name;
        keptWidth = width;
        keptHeight = height;
        proven = false;
      } else {
        Gl.call("glBindTexture", "VII", 0x0DE1, kept);
        Gl.call("glCopyTexSubImage2D", "VIIIIIIII", 0x0DE1, 0, 0, 0, 0, 0, width, height);
      }
    } finally {
      Gl.call("glBindTexture", "VII", 0x0DE1, bound);
      if (source != GL_BACK) Gl.call("glReadBuffer", "VI", source);
      if (framebuffer != 0) Gl.call("glBindFramebuffer", "VII", target, framebuffer);
    }
    // The new copy supersedes the previous write, ordered in this context or by awaitCopy above.
    dropFence();
    keptEs3 = es3;
    keptContext = context;
    // Flush submits the fence, not necessarily the completed copy. Only the reader normally waits.
    if (fences == null) fences = Gl.fenceSync(display);
    if (fences) fence = address(Gl.call("eglCreateSync", "PPIP", Gl.address(display), 0x30F9 /* EGL_SYNC_FENCE */, MemorySegment.NULL));
    if (fence != 0) Gl.call("glFlush", "V");
    else Gl.call("glFinish", "V");  // no sync support or fence creation failed
    keptOpaque = opaque;
    unread = true;
    return true;
  }

  private void dropFence() {
    if (fence == 0) return;
    Gl.call("eglDestroySync", "IPP", Gl.address(display), Gl.address(fence));
    fence = 0;
  }

  /** Wait before attaching the shared texture, so the attachment sees the completed copy. */
  private boolean awaitCopy() {
    if (fence == 0) return true;
    int result = (int) Gl.call("eglClientWaitSync", "IPPIJ", Gl.address(display), Gl.address(fence), 0, -1L /* EGL_FOREVER */);
    return result == 0x30F6 /* EGL_CONDITION_SATISFIED */;
  }

  /**
   * The frame the last swap kept, read now, or null when it was read already or cannot be. Any thread: a context of its
   * own, which shares the app's textures, reads it on a thread of its own, whatever the app's thread does meanwhile.
   */
  private synchronized Bitmap latest() {
    if (settled != null) {
      Bitmap last = settled;
      settled = null;
      return last;
    }
    if (closed || !unread) return null;
    unread = false;
    try {
      if (!withReader(pixels(keptWidth, keptHeight))) {
        readEach = true;  // this frame is lost; the next ones are read as they are swapped
        return null;
      }
    } finally {
      dropFence();  // also when the reader could not be made current
    }
    LATER.incrementAndGet();
    return picture(keptWidth, keptHeight, keptOpaque);
  }

  /** Keep the pool from recycling the result between latest() and the view taking ownership. */
  private synchronized Bitmap takePinned() {
    return VideoSurfaces.pinForRead(latest());
  }

  /** With a context in the texture's share group current. */
  private void deleteKept(Arena a) {
    Gl.call("glDeleteTextures", "VIP", 1, a.allocateFrom(ValueLayout.JAVA_INT, kept));
    kept = 0;
  }

  private void releaseReader() {
    dropFence();
    if (reader != 0) {
      if (kept != 0) withReader(null);
      Gl.call("eglDestroyContext", "IPP", Gl.address(display), Gl.address(reader));
      reader = 0;
    }
    kept = 0;
    proven = false;
  }

  /** Read the texture into [px], or delete it before dropping its last known sharing context. */
  private boolean withReader(MemorySegment px) {
    boolean[] read = {false};
    CompletableFuture.runAsync(() -> {
      try (Arena a = Arena.ofConfined()) {
        MemorySegment d = Gl.address(display);
        if (reader == 0) {
          MemorySegment version = a.allocateFrom(ValueLayout.JAVA_INT, 0x3098 /* EGL_CONTEXT_CLIENT_VERSION */, keptEs3 ? 3 : 2, 0x3038 /* EGL_NONE */);
          reader = address(Gl.call("eglCreateContext", "PPPPP", d, Gl.address(config), Gl.address(keptContext), version));
        }
        if (readerSurface == 0) {
          MemorySegment one = a.allocateFrom(ValueLayout.JAVA_INT, 0x3057 /* EGL_WIDTH */, 1, 0x3056 /* EGL_HEIGHT */, 1, 0x3038 /* EGL_NONE */);
          readerSurface = address(Gl.call("eglCreatePbufferSurface", "PPPP", d, Gl.address(config), one));
        }
        MemorySegment surface = Gl.address(readerSurface);
        if (reader != 0 && readerSurface != 0 && (int) Gl.call("eglMakeCurrent", "IPPPP", d, surface, surface, Gl.address(reader)) != 0) {
          if (px == null) {
            deleteKept(a);
          } else if (awaitCopy()) {
            MemorySegment name = a.allocate(ValueLayout.JAVA_INT);
            Gl.call("glGenFramebuffers", "VIP", 1, name);
            Gl.call("glBindFramebuffer", "VII", 0x8D40 /* GL_FRAMEBUFFER */, name.get(ValueLayout.JAVA_INT, 0));
            Gl.call("glFramebufferTexture2D", "VIIIII", 0x8D40, 0x8CE0 /* GL_COLOR_ATTACHMENT0 */, 0x0DE1 /* GL_TEXTURE_2D */, kept, 0);
            if ((int) Gl.call("glCheckFramebufferStatus", "II", 0x8D40) == 0x8CD5 /* GL_FRAMEBUFFER_COMPLETE */) {
              Gl.call("glReadPixels", "VIIIIIIP", 0, 0, keptWidth, keptHeight, 0x1908 /* GL_RGBA */, 0x1401 /* GL_UNSIGNED_BYTE */, px);
              read[0] = (int) Gl.call("glGetError", "I") == 0;
            }
            Gl.call("glBindFramebuffer", "VII", 0x8D40, 0);
            Gl.call("glDeleteFramebuffers", "VIP", 1, name);
          }
        }
      } finally {
        Gl.call("eglReleaseThread", "I");
      }
    }, r -> new Thread(r, "apksim-egl-window").start()).join();
    return read[0];
  }

  /**
   * The window is closing, or its display may end: the frame nobody has read is read while it can be, into a picture of
   * its own (the pool's go with the window).
   */
  private synchronized void settle() {
    Bitmap last = unread ? latest() : null;
    if (last != null) settled = last.copy(Bitmap.Config.ARGB_8888, false);
  }

  /** A direct read supersedes the picture, but the last write to the shared texture can still be in flight. */
  private void forgetPicture() {
    unread = false;
    if (settled != null) settled.recycle();
    settled = null;
  }

  /** A device's window takes its view's new size with the first buffer after a swap. */
  private void resize(int[] size) {
    long old = pbuffer;
    long made;
    try (Arena a = Arena.ofConfined()) {
      MemorySegment attribs = a.allocateFrom(ValueLayout.JAVA_INT, 0x3057 /* EGL_WIDTH */, size[0], 0x3056 /* EGL_HEIGHT */, size[1],
          0x3038 /* EGL_NONE */);
      made = address(Gl.call("eglCreatePbufferSurface", "PPPP", Gl.address(display), Gl.address(config), attribs));
    }
    if (made == 0) return;
    if (!makeCurrent(made, made)) {
      destroy(made);
      return;
    }
    if (HostOs.MAC) {  // as makePixels, with the app's context, which is current on it already
      try (Arena a = Arena.ofConfined()) {
        readPixels(a.allocate(4), 1, 1);
      }
    }
    pbuffer = made;
    width = size[0];
    height = size[1];
    DirectBuffers.free(pixels);
    pixels = null;
    if (old != handle) destroy(old);
  }

  // ---------------------------------------------------------------- the frame

  /** {@link #pixels} for a frame of this size. */
  private MemorySegment pixels(int width, int height) {
    if (pixels != null && pixels.capacity() != width * height * 4) {
      DirectBuffers.free(pixels);
      pixels = null;
    }
    if (pixels == null) pixels = ByteBuffer.allocateDirect(width * height * 4);
    return MemorySegment.ofBuffer(pixels.clear());
  }

  /**
   * The picture of what glReadPixels put in {@link #pixels}. The pixels go in as they are: a window's colours are
   * premultiplied by its alpha, as a Bitmap's are. GL's first row is the bottom one.
   */
  private Bitmap picture(int width, int height, boolean opaque) {
    toBitmapOrder(width, height, opaque);
    Bitmap b = pictures.spare(width, height);
    b.copyPixelsFromBuffer(pixels);
    return b;
  }

  /** Flips {@link #pixels} in place to top-row-first Bitmap byte order, forcing opaque alpha when [opaque] is set. */
  private void toBitmapOrder(int width, int height, boolean opaque) {
    MemorySegment px = MemorySegment.ofBuffer(pixels.clear());
    int alpha = opaque ? 0xff000000 : 0;
    int[] top = new int[width];
    int[] bottom = new int[width];
    for (int y = 0; y < (height + 1) / 2; y++) {
      long up = 4L * width * y;
      long down = 4L * width * (height - 1 - y);
      MemorySegment.copy(px, ValueLayout.JAVA_INT, up, bottom, 0, width);
      MemorySegment.copy(px, ValueLayout.JAVA_INT, down, top, 0, width);
      convert(top, alpha);
      convert(bottom, alpha);
      MemorySegment.copy(top, 0, px, ValueLayout.JAVA_INT, up, width);
      MemorySegment.copy(bottom, 0, px, ValueLayout.JAVA_INT, down, width);
    }
  }

  /** A row of GL's R, G, B, A bytes to the order a Bitmap holds here, with [alpha] added. */
  private static void convert(int[] row, int alpha) {
    if (VideoToolbox.BITMAP_BGRA) {
      for (int x = 0; x < row.length; x++) {
        int v = row[x];
        row[x] = v & 0xff00ff00 | (v & 0xff) << 16 | v >>> 16 & 0xff | alpha;
      }
    } else if (alpha != 0) {
      for (int x = 0; x < row.length; x++) row[x] |= alpha;
    }
  }

  /**
   * glReadPixels of [width] by [height] in the window's corner: from its framebuffer, not one of the app's, and with no pack
   * state of the app's.
   */
  private boolean readPixels(MemorySegment to, int width, int height) {
    String version = Gl.string(Gl.call("glGetString", "PI", 0x1F02 /* GL_VERSION */));
    if (version == null) return false;
    boolean es1 = version.startsWith("OpenGL ES-");  // "OpenGL ES-CM 1.1": framebuffer objects are an extension there
    boolean es3 = !es1 && !version.startsWith("OpenGL ES 2");
    int target = es3 ? 0x8CA8 /* GL_READ_FRAMEBUFFER */ : 0x8D40 /* GL_FRAMEBUFFER */;
    int framebuffer = es1 ? 0 : get(es3 ? 0x8CAA /* GL_READ_FRAMEBUFFER_BINDING */ : 0x8CA6 /* GL_FRAMEBUFFER_BINDING */);
    if (framebuffer != 0) Gl.call("glBindFramebuffer", "VII", target, 0);
    int source = es3 ? get(0x0C02 /* GL_READ_BUFFER */) : GL_BACK;
    if (source != GL_BACK) Gl.call("glReadBuffer", "VI", GL_BACK);
    int buffer = es3 ? get(0x88ED /* GL_PIXEL_PACK_BUFFER_BINDING */) : 0;
    if (buffer != 0) Gl.call("glBindBuffer", "VII", 0x88EB /* GL_PIXEL_PACK_BUFFER */, 0);
    int alignment = pack(0x0D05 /* GL_PACK_ALIGNMENT */, 4);
    int rowLength = es3 ? pack(0x0D02 /* GL_PACK_ROW_LENGTH */, 0) : 0;
    int skipRows = es3 ? pack(0x0D03 /* GL_PACK_SKIP_ROWS */, 0) : 0;
    int skipPixels = es3 ? pack(0x0D04 /* GL_PACK_SKIP_PIXELS */, 0) : 0;

    Gl.call("glReadPixels", "VIIIIIIP", 0, 0, width, height, 0x1908 /* GL_RGBA */, 0x1401 /* GL_UNSIGNED_BYTE */, to);

    if (skipPixels != 0) pack(0x0D04, skipPixels);
    if (skipRows != 0) pack(0x0D03, skipRows);
    if (rowLength != 0) pack(0x0D02, rowLength);
    if (alignment != 4) pack(0x0D05, alignment);
    if (buffer != 0) Gl.call("glBindBuffer", "VII", 0x88EB, buffer);
    if (source != GL_BACK) Gl.call("glReadBuffer", "VI", source);
    if (framebuffer != 0) Gl.call("glBindFramebuffer", "VII", target, framebuffer);
    return true;
  }

  /** Sets a glPixelStorei parameter, and answers what it was. */
  private static int pack(int name, int value) {
    int was = get(name);
    if (was != value) Gl.call("glPixelStorei", "VII", name, value);
    return was;
  }

  private static int get(int name) {
    try (Arena a = Arena.ofConfined()) {
      MemorySegment v = a.allocate(ValueLayout.JAVA_INT);
      Gl.call("glGetIntegerv", "VIP", name, v);
      return v.get(ValueLayout.JAVA_INT, 0);
    }
  }

  // ---------------------------------------------------------------- EGL

  /**
   * Gives a window's first pbuffer its size. ANGLE on Metal makes a pbuffer's pixels with the first draw or read, and until
   * then it is 0 by 0: for eglQuerySurface, for the viewport of the first context made current on it, and for a scissored
   * glClear, which drew nothing. So a pixel is read, with a context and on a thread of its own: the app's current context
   * stays as it is.
   */
  private void makePixels(long surface) {
    if (!HostOs.MAC) return;
    CompletableFuture.runAsync(() -> {
      try (Arena a = Arena.ofConfined()) {
        MemorySegment d = Gl.address(display), s = Gl.address(surface), none = MemorySegment.NULL;
        MemorySegment es2 = a.allocateFrom(ValueLayout.JAVA_INT, 0x3098 /* EGL_CONTEXT_CLIENT_VERSION */, 2, 0x3038 /* EGL_NONE */);
        Object context = Gl.call("eglCreateContext", "PPPPP", d, Gl.address(config), none, es2);
        if ((int) Gl.call("eglMakeCurrent", "IPPPP", d, s, s, context) != 0) {
          Gl.call("glReadPixels", "VIIIIIIP", 0, 0, 1, 1, 0x1908 /* GL_RGBA */, 0x1401 /* GL_UNSIGNED_BYTE */, a.allocate(4));
          Gl.call("eglMakeCurrent", "IPPPP", d, none, none, none);
        }
        Gl.call("eglDestroyContext", "IPP", d, context);
        Gl.call("eglReleaseThread", "I");
      }
    }, r -> new Thread(r, "apksim-egl-window").start()).join();
  }

  private static long address(Object pointer) {
    return ((MemorySegment) pointer).address();
  }

  private static long current(int which) {
    return address(Gl.call("eglGetCurrentSurface", "PI", which));
  }

  private boolean makeCurrent(long draw, long read) {
    Object context = Gl.call("eglGetCurrentContext", "P");
    return (int) Gl.call("eglMakeCurrent", "IPPPP", Gl.address(display), Gl.address(draw), Gl.address(read), context) != 0;
  }

  private void destroy(long surface) {
    Gl.call("eglDestroySurface", "IPP", Gl.address(display), Gl.address(surface));
  }
}
