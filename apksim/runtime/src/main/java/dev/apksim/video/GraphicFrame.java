package dev.apksim.video;

import android.graphics.Bitmap;
import android.hardware.HardwareBuffer;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayDeque;
import java.util.concurrent.atomic.AtomicLong;

/**
 * One graphics buffer, as gralloc's on a device: what a producer drew into a Surface, held by the Image, the
 * SurfaceTexture and the HardwareBuffers made of it, and by native code's AHardwareBuffer and EGLImage
 * (native/hwbuffer.c). Its memory goes back when the last of them lets go.
 *
 * <p>The pixels are as they came, in a Bitmap's byte order (blue first on a Mac), until something reads their bytes
 * ({@link #rgba}): a texture or a Bitmap made of them does not. A frame is never written again: the next one is another
 * buffer with another id, where a device has a few that take turns, so a consumer that keeps what it made of a buffer
 * by its id (Flutter's engine) does not show an old one.
 */
public final class GraphicFrame {
  // HardwareBuffer's formats (the instrumented framework's constants are not compile-time constants).
  private static final int RGBA_8888 = 0x1;
  private static final int RGBX_8888 = 0x2;
  private static final int RGB_888 = 0x3;
  private static final int RGB_565 = 0x4;
  private static final int RGBA_FP16 = 0x16;
  private static final int BLOB = 0x21;
  private static final int YCBCR_420_888 = 0x23;
  private static final int RGBA_1010102 = 0x2b;
  private static final int D_16 = 0x30;
  private static final int D_24 = 0x31;
  private static final int DS_24UI8 = 0x32;
  private static final int D_FP32 = 0x33;
  private static final int DS_FP32UI8 = 0x34;
  private static final int S_UI8 = 0x35;
  private static final int R_8 = 0x38;

  private static final AtomicLong IDS = new AtomicLong(ProcessHandle.current().pid() << 32);

  /** A frame's bytes, which the next frame of that size gets. */
  private static final class Memory {
    final ByteBuffer bytes;
    /**
     * An app or its native code was once given the bytes themselves, and may still have them: never freed, only left to
     * the garbage collector. The next frame may be drawn into them: on a device too a plane is invalid once its Image is closed.
     */
    boolean seen;

    Memory(int size) {
      bytes = ByteBuffer.allocateDirect(size);
    }
  }

  /** Memory of frames just let go, for the next of that size: a producer draws 60 of them a second. */
  private static final ArrayDeque<Memory> FREE = new ArrayDeque<>();
  private static final int KEPT = 3;

  public final int width;
  public final int height;
  public final int layers;
  /** A HardwareBuffer format (RGBA_8888 is PixelFormat's too). */
  public final int format;
  public final long usage;
  public final long id = IDS.incrementAndGet();

  private final Memory memory;
  /** The memory's bytes, null once the last holder let go. */
  private ByteBuffer pixels;
  private boolean bgra;
  private int refs = 1;
  /** Native code's AHardwareBuffer for this frame (native/hwbuffer.c), or 0. */
  private long peer;

  private GraphicFrame(int width, int height, int layers, int format, long usage, Memory memory, boolean bgra) {
    this.width = width;
    this.height = height;
    this.layers = layers;
    this.format = format;
    this.usage = usage;
    this.memory = memory;
    pixels = memory.bytes;
    this.bgra = bgra;
  }

  /** Bytes per pixel, 0 for a format whose planes differ or that is not known. */
  static int bytesPerPixel(int format) {
    return switch (format) {
      case RGBA_8888, RGBX_8888, RGBA_1010102, D_24,
          DS_24UI8, D_FP32 -> 4;
      case RGB_888 -> 3;
      case RGB_565, D_16 -> 2;
      case RGBA_FP16, DS_FP32UI8 -> 8;
      case BLOB, S_UI8, R_8 -> 1;
      default -> 0;
    };
  }

  /** The bytes a buffer of this kind has, 0 for a kind there is none of. */
  static long size(int width, int height, int layers, int format) {
    long pixels = (long) width * height * layers;
    if (format == YCBCR_420_888) return pixels + 2L * ((width + 1) / 2) * ((height + 1) / 2) * layers;
    return pixels * bytesPerPixel(format);
  }

  /** An empty buffer (HardwareBuffer.create, AHardwareBuffer_allocate), or null for one there cannot be. */
  public static GraphicFrame allocate(int width, int height, int layers, int format, long usage) {
    if (width <= 0 || height <= 0 || layers <= 0) return null;
    long size = size(width, height, layers, format);
    if (size <= 0 || size > Integer.MAX_VALUE) return null;
    return new GraphicFrame(width, height, layers, format, usage, new Memory((int) size), false);
  }

  /** A frame with a copy of [width] x [height] pixels in a Bitmap's byte order, from the buffer's start. */
  public static GraphicFrame of(ByteBuffer bitmapPixels, int width, int height, long usage) {
    Memory to = memory(width * height * 4);
    ByteBuffer from = bitmapPixels.duplicate();
    from.position(0).limit(to.bytes.capacity());
    to.bytes.put(from).clear();
    return new GraphicFrame(width, height, 1, RGBA_8888, usage, to, VideoToolbox.BITMAP_BGRA);
  }

  /** A frame with a copy of a Bitmap's pixels. */
  public static GraphicFrame of(Bitmap b, long usage) {
    Bitmap plain = b.getConfig() == Bitmap.Config.ARGB_8888 ? b : b.copy(Bitmap.Config.ARGB_8888, false);
    Memory to = memory(b.getWidth() * b.getHeight() * 4);
    plain.copyPixelsToBuffer(to.bytes);
    to.bytes.clear();
    if (plain != b) plain.recycle();
    return new GraphicFrame(b.getWidth(), b.getHeight(), 1, RGBA_8888, usage, to, VideoToolbox.BITMAP_BGRA);
  }

  /** This picture as RGB_565, which a reader of that format hands out. */
  public GraphicFrame to565() {
    Bitmap b = bitmap();
    Bitmap small = b.copy(Bitmap.Config.RGB_565, false);
    b.recycle();
    Memory to = memory(width * height * 2);
    small.copyPixelsToBuffer(to.bytes);
    to.bytes.clear();
    small.recycle();
    return new GraphicFrame(width, height, 1, RGB_565, usage, to, false);
  }

  private static Memory memory(int size) {
    synchronized (FREE) {
      for (java.util.Iterator<Memory> i = FREE.iterator(); i.hasNext(); ) {
        Memory m = i.next();
        if (m.bytes.capacity() == size) {
          i.remove();
          m.bytes.clear();
          return m;
        }
      }
    }
    return new Memory(size);
  }

  public synchronized GraphicFrame retain() {
    if (refs <= 0) throw new IllegalStateException("a graphics buffer that was let go");
    refs++;
    return this;
  }

  public void release() {
    long native_;
    synchronized (this) {
      if (--refs != 0) return;
      pixels = null;
      native_ = peer;
      peer = 0;
    }
    if (native_ != 0) freePeer(native_);
    keep(memory);
  }

  private static void keep(Memory memory) {
    synchronized (FREE) {
      FREE.addFirst(memory);
      memory = FREE.size() > KEPT ? FREE.removeLast() : null;
    }
    if (memory != null) drop(memory);
  }

  private static void drop(Memory memory) {
    if (!memory.seen) dev.apksim.DirectBuffers.free(memory.bytes);
    else dalvik.system.VMRuntime.getRuntime().registerNativeAllocation(memory.bytes.capacity());  // NativeMemory collects it
  }

  /** Gives the memory kept for the next frames back (the idle trim). */
  public static void trim() {
    synchronized (FREE) {
      FREE.forEach(GraphicFrame::drop);
      FREE.clear();
    }
  }

  /**
   * The pixels in the order Bitmap.copyPixelsFromBuffer takes here (blue first on a Mac), for the plane of an Image that
   * was drawn: that call is what apps read one with. On a device both have red first.
   */
  public synchronized ByteBuffer bitmapOrder() {
    if (pixels == null) throw new IllegalStateException("a graphics buffer that was let go");
    if (bgra == VideoToolbox.BITMAP_BGRA || bytesPerPixel(format) != 4) {
      memory.seen = true;
      return pixels.duplicate().order(ByteOrder.nativeOrder());
    }
    ByteBuffer turned = ByteBuffer.allocateDirect(pixels.capacity());
    swap(pixels, turned);
    return turned.order(ByteOrder.nativeOrder());
  }

  /** The memory itself, red first and in rows without padding, as a device's buffer: for a camera's Image and AHardwareBuffer_lock. */
  public synchronized ByteBuffer rgba() {
    if (pixels == null) throw new IllegalStateException("a graphics buffer that was let go");
    memory.seen = true;
    if (bgra) {
      if (peer != 0) toRgba(peer);
      else swap(pixels, pixels);
      bgra = false;
    }
    return pixels.duplicate().order(ByteOrder.nativeOrder());
  }

  /** Copies 4-byte pixels with red and blue exchanged. */
  private static void swap(ByteBuffer from, ByteBuffer to) {
    ByteBuffer in = from.duplicate().order(ByteOrder.LITTLE_ENDIAN), out = to.duplicate().order(ByteOrder.LITTLE_ENDIAN);
    int n = from.capacity(), i = 0;
    for (; i + 8 <= n; i += 8) {
      long v = in.getLong(i);
      out.putLong(i, v & 0xff00ff00ff00ff00L | v >>> 16 & 0x000000ff000000ffL | (v & 0x000000ff000000ffL) << 16);
    }
    for (; i + 4 <= n; i += 4) {
      int v = in.getInt(i);
      out.putInt(i, v & 0xff00ff00 | v >>> 16 & 0xff | (v & 0xff) << 16);
    }
  }

  /** A mutable Bitmap with a copy of the picture; null for a format no Bitmap has. */
  public synchronized Bitmap bitmap() {
    if (pixels == null) throw new IllegalStateException("a graphics buffer that was let go");
    Bitmap.Config config = switch (format) {
      case RGBA_8888, RGBX_8888 -> Bitmap.Config.ARGB_8888;
      case RGB_565 -> Bitmap.Config.RGB_565;
      case RGBA_FP16 -> Bitmap.Config.RGBA_F16;
      case RGBA_1010102 -> Bitmap.Config.RGBA_1010102;
      default -> null;
    };
    if (config == null || layers != 1) return null;
    Bitmap b = Bitmap.createBitmap(width, height, config);
    if (config == Bitmap.Config.ARGB_8888 && bgra != VideoToolbox.BITMAP_BGRA) {
      Memory turned = memory(pixels.capacity());
      swap(pixels, turned.bytes);
      b.copyPixelsFromBuffer(turned.bytes);
      keep(turned);
    } else {
      b.copyPixelsFromBuffer(pixels.duplicate());
    }
    if (format == RGBX_8888) b.setHasAlpha(false);
    return b;
  }

  /**
   * Makes the picture the contents of a texture, in the GLES context current on this thread, and binds that to
   * GL_TEXTURE_EXTERNAL_OES. Nothing without a real context. [again]: the texture's last contents were of this size
   * and format.
   */
  synchronized void toTexture(int texture, boolean again) {
    if (pixels == null) return;
    try {
      upload(texture, pixels, width, height, format, bgra, again);
    } catch (UnsatisfiedLinkError e) {
      // The library with every GLES context in it was never loaded: there is none.
    }
  }

  /** Binds a texture to GL_TEXTURE_EXTERNAL_OES in the context current on this thread, if there is one. */
  static void bindTexture(int texture) {
    try {
      bind(texture);
    } catch (UnsatisfiedLinkError e) {
      // as above
    }
  }

  /** Deletes a texture (SurfaceTexture.detachFromGLContext) in the context current on this thread, if there is one. */
  static void deleteTexture(int texture) {
    try {
      delete(texture);
    } catch (UnsatisfiedLinkError e) {
      // as above
    }
  }

  private static native void upload(int texture, ByteBuffer pixels, int width, int height, int format, boolean bgra, boolean again);

  private static native void bind(int texture);

  private static native void delete(int texture);

  // ---------------------------------------------------------------- native/hwbuffer.c

  private static native void freePeer(long peer);

  /** Turns the pixels of a frame that native code has: a GL thread may be reading them. */
  private static native void toRgba(long peer);

  /** Native code's handle for [buffer]'s frame if it has one, else the frame described in [out] for {@link #peer}. */
  private static GraphicFrame describe(HardwareBuffer buffer, long[] out) {
    GraphicFrame f = ShadowSimHardwareBuffer.frame(buffer);
    return f == null ? null : f.describe(out);
  }

  private synchronized GraphicFrame describe(long[] out) {
    out[0] = peer;
    out[1] = width;
    out[2] = height;
    out[3] = layers;
    out[4] = format;
    out[5] = usage;
    out[6] = id;
    return this;
  }

  /** Keeps [made] as this frame's handle unless another thread was first; the one it has. */
  private synchronized long peer(long made) {
    if (peer == 0) peer = made;
    return peer;
  }

  /** The memory as it is now, for a texture. Its order is in [bgra]. */
  private synchronized ByteBuffer pixels(boolean[] blueFirst) {
    blueFirst[0] = bgra;
    return pixels;
  }

  private static GraphicFrame allocated(int width, int height, int layers, int format, long usage, long[] out) {
    GraphicFrame f = allocate(width, height, layers, format, usage);
    return f == null ? null : f.describe(out);
  }

  /** A HardwareBuffer of this frame, as Image.getHardwareBuffer gives: another holder, which its close lets go. */
  public HardwareBuffer toHardwareBuffer() {
    return ShadowSimHardwareBuffer.of(this);
  }
}
