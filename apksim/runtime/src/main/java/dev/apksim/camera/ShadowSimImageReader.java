package dev.apksim.camera;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.graphics.Bitmap;
import android.hardware.HardwareBuffer;
import android.media.Image;
import android.media.ImageReader;
import android.view.Surface;
import dev.apksim.video.GraphicFrame;
import java.io.ByteArrayOutputStream;
import java.lang.ref.WeakReference;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayDeque;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executor;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowNativeImageReader;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;

/**
 * An ImageReader with a queue. Robolectric's native ImageReader is one picture HWUI draws into: it gives an Image
 * whenever it is asked, drawn or not (so acquireLatestImage, which acquires until there is no more, never returned),
 * has no HardwareBuffer for it and tells no listener what HWUI drew. An
 * app's reader gives the Images that were queued in it, and null when there is none: by the fake camera
 * ({@link FakeCamera}), a Canvas, HWUI, native EGL or a codec through its Surface
 * ({@link dev.apksim.video.SurfaceTarget}), each with a {@link GraphicFrame} of its own.
 *
 * <p>While every buffer (maxImages) is queued or acquired, a frame of the camera's or a Canvas's is dropped. A device
 * makes HWUI, EGL and a codec wait there; here their oldest queued frame goes instead, so the last one drawn is shown.
 * The listener's call for that frame then stands for the new one, unless it has returned: one that took no image at it is
 * called again, as it would hear of no other frame (so one that leaves its images to another thread may find none there).
 *
 * <p>The readers HWUI draws into here (apksim's own, {@link #raster}, and Robolectric's) stay the native ones.
 */
@Implements(value = ImageReader.class, minSdk = 28, isInAndroidSdk = false, callNativeMethodsByDefault = true)
public class ShadowSimImageReader extends ShadowNativeImageReader {
  @RealObject private ImageReader reader;

  private final Object lock = new Object();
  /** HWUI's picture: Robolectric's native reader, unchanged. */
  private boolean raster;
  private boolean closed;
  private final ArrayDeque<FakeImage> queued = new ArrayDeque<>();
  private int acquired;
  /** The last listener told of an image. */
  private Calls calls;
  /** Images handed out and not closed: closing the reader invalidates them, as on a device. */
  private final java.util.Set<FakeImage> held = java.util.Collections.newSetFromMap(new java.util.IdentityHashMap<>());
  private final ArrayDeque<ByteBuffer> freeBuffers = new ArrayDeque<>();

  // ImageFormat's and PixelFormat's values (the instrumented framework's constants are not compile-time constants).
  static final int YUV_420_888 = 0x23;
  static final int JPEG = 0x100;
  static final int PRIVATE = 0x22;
  static final int RGBA_8888 = 1;
  static final int RGBX_8888 = 2;
  static final int RGB_565 = 4;

  /** The app's readers by their Surface's native handle, until that is released. */
  private static final ConcurrentHashMap<Long, WeakReference<ImageReader>> READERS = new ConcurrentHashMap<>();

  private static final ThreadLocal<Boolean> RASTER = new ThreadLocal<>();

  /** A reader for HWUI to draw one picture at a time into, for acquireNextImage: in a Bitmap's byte order. */
  public static ImageReader raster(int width, int height, int maxImages) {
    RASTER.set(true);
    try {
      return ImageReader.newInstance(width, height, RGBA_8888, maxImages);
    } finally {
      RASTER.remove();
    }
  }

  /** The app's ImageReader [surface] belongs to, or null. */
  public static ImageReader readerOf(Surface surface) {
    long handle = surface == null ? 0 : ReflectionHelpers.<Long>getField(surface, "mNativeObject");
    return handle == 0 ? null : readerOf(handle);
  }

  /** The app's ImageReader whose Surface has this native handle, or null. */
  public static ImageReader readerOf(long handle) {
    WeakReference<ImageReader> r = READERS.get(handle);
    return r == null ? null : r.get();
  }

  /** Another Surface of [r], read from a parcel, has this handle. */
  public static void share(long handle, ImageReader r) {
    READERS.put(handle, new WeakReference<>(r));
  }

  /** The Surface with this handle was released. */
  public static void forget(long handle) {
    READERS.remove(handle);
  }

  private static ShadowSimImageReader of(ImageReader r) {
    Object s = Shadow.extract(r);
    return s instanceof ShadowSimImageReader sr ? sr : null;
  }

  static String formatName(int format) {
    return switch (format) {
      case YUV_420_888 -> "YUV_420_888";
      case JPEG -> "JPEG";
      case PRIVATE -> "PRIVATE";
      case RGBA_8888 -> "RGBA_8888";
      default -> "format 0x" + Integer.toHexString(format);
    };
  }

  /** Whether the camera's next frame has a free buffer in this reader (and a format the camera writes). */
  static boolean wants(ImageReader r) {
    ShadowSimImageReader s = of(r);
    if (s == null || s.raster) return false;
    int f = r.getImageFormat();
    if (f != YUV_420_888 && f != JPEG && f != PRIVATE && f != RGBA_8888) {
      return false;
    }
    synchronized (s.lock) {
      return !s.closed && s.queued.size() + s.acquired < r.getMaxImages();
    }
  }

  /** Queues the camera's frame (sensor-oriented ARGB, the reader's size) as an Image and tells the reader's listener. */
  static boolean offer(ImageReader r, Bitmap raw, long timestamp, int jpegOrientation) {
    return offer(r, raw, timestamp, jpegOrientation, true);
  }

  /** [drop]: the frame goes when no buffer is free, else the oldest one queued. */
  private static boolean offer(ImageReader r, Bitmap raw, long timestamp, int jpegOrientation, boolean drop) {
    ShadowSimImageReader s = of(r);
    if (s == null || s.raster) return false;
    int w = r.getWidth(), h = r.getHeight(), format = r.getImageFormat();
    ByteBuffer buffer;
    synchronized (s.lock) {
      if (s.closed || drop && s.queued.size() + s.acquired >= r.getMaxImages()) return false;
      buffer = s.freeBuffers.poll();
    }
    FakeImage image = new FakeImage(s, format, w, h, timestamp);
    switch (format) {
      case YUV_420_888 -> {
        buffer = sized(buffer, w * h + 2 * ((w + 1) / 2) * ((h + 1) / 2));
        yuv(raw, w, h, buffer);
        image.yuvPlanes(buffer);
      }
      case JPEG -> {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        raw.compress(Bitmap.CompressFormat.JPEG, 90, out);
        byte[] bytes = withOrientation(out.toByteArray(), jpegOrientation);
        ByteBuffer b = ByteBuffer.allocateDirect(bytes.length);
        b.put(bytes).flip();
        image.planes = new Image.Plane[] {new FakePlane(b, 0, 0)};
      }
      default -> image.frame = GraphicFrame.of(raw, usage(r));
    }
    return s.add(image, drop);
  }

  /** Whether [r] still takes frames. */
  public static boolean open(ImageReader r) {
    ShadowSimImageReader s = of(r);
    if (s == null) return false;
    synchronized (s.lock) {
      return !s.closed;
    }
  }

  /** Whether a Canvas, HWUI or EGL can draw into [r]'s buffers: RGB ones, and opaque ones, which are whatever is asked. */
  public static boolean drawable(ImageReader r) {
    return switch (r.getImageFormat()) {
      case PRIVATE, RGBA_8888, RGBX_8888, RGB_565 -> true;
      default -> false;
    };
  }

  /**
   * Queues what a Canvas drew (Surface.lockCanvas), its planes R, G, B, A. While every buffer is queued or acquired
   * the frame is dropped, as the camera's is: a device's lockCanvas waits there.
   */
  public static void offerCanvas(ImageReader r, Bitmap picture, long timestamp) {
    ShadowSimImageReader s = of(r);
    if (s != null && drawable(r)) s.add(GraphicFrame.of(picture, usage(r)), timestamp, true);
  }

  /** Queues a copy of a frame a producer drew into [r]'s Surface and tells the listener. */
  public static void offer(ImageReader r, Bitmap picture, long timestamp) {
    ShadowSimImageReader s = of(r);
    if (s == null || !open(r)) return;
    if (!drawable(r)) {
      // A codec's pictures in a YUV_420_888 reader. The conversion reads the reader's size from the Bitmap.
      if (picture.getWidth() == r.getWidth() && picture.getHeight() == r.getHeight()) offer(r, picture, timestamp, 0, false);
      return;
    }
    offer(r, GraphicFrame.of(picture, usage(r)), timestamp);
  }

  /** As {@link #offer(ImageReader, Bitmap, long)}, with a frame that is the reader's from now on. */
  public static void offer(ImageReader r, GraphicFrame frame, long timestamp) {
    ShadowSimImageReader s = of(r);
    if (s == null || !drawable(r)) {
      frame.release();
      return;
    }
    s.add(frame, timestamp, false);
  }

  private void add(GraphicFrame frame, long timestamp, boolean canvas) {
    FakeImage image = new FakeImage(this, reader.getImageFormat(), frame.width, frame.height, timestamp);
    image.frame = frame;
    image.drawn = !canvas;
    if (image.format == RGB_565) {
      image.frame = frame.to565();
      frame.release();
    }
    add(image, canvas);
  }

  /** Queues [image] and tells the listener. [drop]: it goes when no buffer is free, else the oldest one queued. */
  private boolean add(FakeImage image, boolean drop) {
    FakeImage old = null;
    boolean refused;
    synchronized (lock) {
      int max = reader.getMaxImages();
      refused = closed || drop && queued.size() + acquired >= max;
      if (!refused) {
        if (queued.size() >= max) old = queued.poll();
        queued.add(image);
      }
    }
    if (refused) {
      image.release();
      return false;
    }
    if (old != null) old.close();
    tell(old != null);
    return true;
  }

  /** What the buffers can be used for: what the app asked of the reader, and what every producer's need. */
  public static long usage(ImageReader r) {
    return r.getUsage() | HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE | HardwareBuffer.USAGE_GPU_COLOR_OUTPUT;
  }

  /** A listener's calls that have not returned. Counted for each: a thread that quit never makes the ones it had. */
  private static final class Calls {
    final ImageReader.OnImageAvailableListener listener;
    final Executor executor;
    int pending;

    Calls(ImageReader.OnImageAvailableListener listener, Executor executor) {
      this.listener = listener;
      this.executor = executor;
    }
  }

  /** An Image is in the queue, [replaced] for one that went: calls the app's listener, if no call to come is for it. */
  private void tell(boolean replaced) {
    ImageReader r = reader;
    ImageReader.OnImageAvailableListener listener;
    Executor executor;
    Object listenerLock = ReflectionHelpers.getField(r, "mListenerLock");
    synchronized (listenerLock) {
      listener = ReflectionHelpers.getField(r, "mListener");
      executor = ReflectionHelpers.getField(r, "mListenerExecutor");
    }
    if (listener != null && executor != null) {
      Calls mine;
      synchronized (lock) {
        if (calls == null || calls.listener != listener || calls.executor != executor) calls = new Calls(listener, executor);
        mine = calls;
        if (replaced && mine.pending >= queued.size()) return;
        mine.pending++;
      }
      boolean[] over = {false};
      Runnable end = () -> {
        synchronized (lock) {
          if (!over[0]) mine.pending--;
          over[0] = true;
        }
      };
      try {
        executor.execute(() -> {
          try {
            synchronized (lock) {
              if (closed) return;
            }
            listener.onImageAvailable(r);
          } finally {
            end.run();
          }
        });
      } catch (Throwable t) {
        end.run();  // the executor may have refused it
        FakeCamera.appCallbackFailed(t);  // the app's listener threw, run inline by a direct executor
      }
    }
  }

  /**
   * The JPEG with an EXIF Orientation for the request's JPEG_ORIENTATION, as a camera HAL that does not turn the pixels
   * writes it: the sensor-oriented picture then shows upright in a viewer. Bitmap.compress writes no EXIF.
   */
  static byte[] withOrientation(byte[] jpeg, int degrees) {
    int tag = switch (((degrees % 360) + 360) % 360) {
      case 90 -> 6;
      case 180 -> 3;
      case 270 -> 8;
      default -> 1;
    };
    byte[] app1 = {
      (byte) 0xFF, (byte) 0xE1, 0, 34,  // APP1, its length (with these two bytes)
      'E', 'x', 'i', 'f', 0, 0,
      'M', 'M', 0, 42, 0, 0, 0, 8,  // big-endian TIFF header, IFD0 at 8
      0, 1,  // one entry: Orientation, SHORT, count 1
      0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, (byte) tag, 0, 0,
      0, 0, 0, 0,  // no next IFD
    };
    byte[] out = new byte[jpeg.length + app1.length];
    System.arraycopy(jpeg, 0, out, 0, 2);  // SOI
    System.arraycopy(app1, 0, out, 2, app1.length);
    System.arraycopy(jpeg, 2, out, 2 + app1.length, jpeg.length - 2);
    return out;
  }

  private static ByteBuffer sized(ByteBuffer b, int size) {
    // Direct, as a device's planes are: native code (CameraX's YUV conversion, ML Kit) reads their address.
    if (b == null || b.capacity() != size) b = ByteBuffer.allocateDirect(size);
    b.clear();
    b.order(ByteOrder.nativeOrder());
    return b;
  }

  /** Scratch pixels per size (a request may fill readers of several sizes every frame). */
  private static final ThreadLocal<java.util.Map<Integer, int[]>> PIXELS = ThreadLocal.withInitial(java.util.HashMap::new);

  private static int[] pixels(Bitmap raw, int w, int h) {
    int[] p = PIXELS.get().computeIfAbsent(w * h, int[]::new);
    raw.getPixels(p, 0, w, 0, 0, w, h);
    return p;
  }

  /** BT.601 limited range, as camera YUV is: Y, then V and U interleaved (NV21), which the U and V planes view. */
  static void yuv(Bitmap raw, int w, int h, ByteBuffer out) {
    int[] p = pixels(raw, w, h);
    for (int y = 0; y < h; y++) {
      int row = y * w;
      for (int x = 0; x < w; x++) {
        int c = p[row + x];
        int r = (c >> 16) & 0xff, g = (c >> 8) & 0xff, b = c & 0xff;
        out.put(row + x, (byte) (((66 * r + 129 * g + 25 * b + 128) >> 8) + 16));
      }
    }
    int cw = (w + 1) / 2, base = w * h;
    for (int y = 0; y < h; y += 2) {
      for (int x = 0; x < w; x += 2) {
        int c = p[y * w + x];
        int r = (c >> 16) & 0xff, g = (c >> 8) & 0xff, b = c & 0xff;
        int u = ((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128;
        int v = ((112 * r - 94 * g - 18 * b + 128) >> 8) + 128;
        int i = base + (y / 2) * cw * 2 + (x / 2) * 2;
        out.put(i, (byte) v);
        out.put(i + 1, (byte) u);
      }
    }
  }

  // ---------------------------------------------------------------- the reader's side

  @Implementation
  protected void initializeImageReader(int width, int height, int imageFormat, int maxImages, long usage,
      int hardwareBufferFormat, int dataSpace) {
    raster = Boolean.TRUE.equals(RASTER.get()) || madeByRobolectric();
    reflector(ImageReaderReflector.class, reader)
        .initializeImageReader(width, height, imageFormat, maxImages, usage, hardwareBufferFormat, dataSpace);
  }

  /** Whether one of Robolectric's shadows is making this reader, for HWUI to draw a view or a hardware Bitmap into. */
  private static boolean madeByRobolectric() {
    return StackWalker.getInstance().walk(frames -> frames
        .map(StackWalker.StackFrame::getClassName)
        .filter(c -> !c.contains("ImageReader") && !c.startsWith("java.") && !c.startsWith("jdk.")
            && !c.startsWith("org.robolectric.internal.") && !c.startsWith("org.robolectric.util."))
        .findFirst()
        .map(c -> c.startsWith("org.robolectric.shadows."))
        .orElse(false));
  }

  /**
   * Robolectric's notes the reader in its Surface, which then closes the reader when it is released and calls the
   * listener after unlockCanvasAndPost: neither is for an app's reader, whose Surface leads to it by its handle.
   */
  @Implementation
  protected Surface getSurface() {
    if (raster) return super.getSurface();
    Surface surface = reflector(ImageReaderReflector.class, reader).getSurface();
    long handle = surface == null ? 0 : ReflectionHelpers.<Long>getField(surface, "mNativeObject");
    if (handle != 0) READERS.put(handle, new WeakReference<>(reader));
    return surface;
  }

  @Implementation
  protected Image acquireNextImage() {
    if (raster) return reflector(ImageReaderReflector.class, reader).acquireNextImage();
    synchronized (lock) {
      return next();
    }
  }

  @Implementation
  protected Image acquireLatestImage() {
    // The native one always has another, so its own acquireLatestImage would not end.
    if (raster) return reflector(ImageReaderReflector.class, reader).acquireNextImage();
    synchronized (lock) {
      FakeImage image = next();
      if (image == null) return null;
      // As ImageReader does: keep acquiring, closing the one before, until the queue is empty.
      while (!queued.isEmpty()) {
        image.close();
        image = next();
      }
      return image;
    }
  }

  private FakeImage next() {
    if (closed) return null;  // as on a device: a listener may be called as another thread closes the reader
    if (acquired >= reader.getMaxImages()) {
      throw new IllegalStateException(String.format("maxImages (%d) has already been acquired, call #close before"
          + " acquiring more.", reader.getMaxImages()));
    }
    if (queued.isEmpty()) return null;
    acquired++;
    FakeImage image = queued.poll();
    image.acquired = true;
    held.add(image);
    return image;
  }

  @Implementation
  protected void close() {
    synchronized (lock) {
      closed = true;
      for (FakeImage i : queued) i.release();
      queued.clear();
      for (FakeImage i : held) i.release();
      held.clear();
      freeBuffers.clear();
    }
    reflector(ImageReaderReflector.class, reader).close();
  }

  void released(FakeImage image) {
    synchronized (lock) {
      if (image.acquired && held.remove(image)) acquired--;
      if (image.buffer != null && !closed && freeBuffers.size() < 2) freeBuffers.add(image.buffer);
    }
  }

  @Implementation
  protected void discardFreeBuffers() {
    synchronized (lock) {
      freeBuffers.clear();
    }
  }

  @ForType(ImageReader.class)
  interface ImageReaderReflector {
    @Direct
    void initializeImageReader(int width, int height, int imageFormat, int maxImages, long usage,
        int hardwareBufferFormat, int dataSpace);

    @Direct
    Surface getSurface();

    @Direct
    Image acquireNextImage();

    @Direct
    Image acquireLatestImage();

    @Direct
    void close();
  }

  // ---------------------------------------------------------------- images

  // Robolectric's per-object data in the instrumented Image and Plane, which their synthetic $$robo$getData returns.
  private static final java.lang.reflect.Field IMAGE_DATA = roboField(Image.class);
  private static final java.lang.reflect.Field PLANE_DATA = roboField(Image.Plane.class);

  private static java.lang.reflect.Field roboField(Class<?> c) {
    try {
      return c.getDeclaredField("__robo_data__");
    } catch (NoSuchFieldException e) {
      return null;
    }
  }

  private static Object roboData(java.lang.reflect.Field f, Object o) {
    try {
      return f == null ? null : f.get(o);
    } catch (IllegalAccessException e) {
      return null;
    }
  }

  static final class FakeImage extends Image {
    private final ShadowSimImageReader owner;
    private final int format;
    private final int width;
    private final int height;
    private long timestamp;
    Image.Plane[] planes;
    ByteBuffer buffer;  // returned to the reader's pool on close
    GraphicFrame frame;  // the picture of an RGB or PRIVATE image, instead of buffer and planes
    boolean drawn;  // by HWUI, EGL or a codec: the planes are in a Bitmap's byte order
    boolean acquired;
    private boolean done;

    FakeImage(ShadowSimImageReader owner, int format, int width, int height, long timestamp) {
      this.owner = owner;
      this.format = format;
      this.width = width;
      this.height = height;
      this.timestamp = timestamp;
      mIsImageValid = true;
    }

    /** A device's YUV_420_888 from an NV21 buffer: Y at full size, V and U interleaved, each plane's pixel stride 2. */
    void yuvPlanes(ByteBuffer b) {
      buffer = b;
      int ySize = width * height, cw = (width + 1) / 2, ch = (height + 1) / 2, vuSize = cw * ch * 2;
      planes = new Image.Plane[] {
        new FakePlane(slice(b, 0, ySize), width, 1),
        new FakePlane(slice(b, ySize + 1, vuSize - 1), cw * 2, 2),
        new FakePlane(slice(b, ySize, vuSize - 1), cw * 2, 2),
      };
    }

    private static ByteBuffer slice(ByteBuffer b, int at, int length) {
      return b.duplicate().position(at).limit(at + length).slice();
    }

    /** Invalid from now on, as after its reader's close. */
    void release() {
      synchronized (this) {
        if (done) return;
        done = true;
        mIsImageValid = false;
      }
      if (frame != null) frame.release();
    }

    @Override public HardwareBuffer getHardwareBuffer() {
      throwISEIfImageIsInvalid();
      return frame == null ? null : frame.toHardwareBuffer();
    }

    /** Image is instrumented, and javac does not see its (synthetic) implementation of this. */
    @Override public Object $$robo$getData() {
      return roboData(IMAGE_DATA, this);
    }

    @Override public int getFormat() {
      throwISEIfImageIsInvalid();
      return format;
    }

    @Override public int getWidth() {
      throwISEIfImageIsInvalid();
      return width;
    }

    @Override public int getHeight() {
      throwISEIfImageIsInvalid();
      return height;
    }

    @Override public long getTimestamp() {
      throwISEIfImageIsInvalid();
      return timestamp;
    }

    @Override public void setTimestamp(long timestamp) {
      throwISEIfImageIsInvalid();
      this.timestamp = timestamp;
    }

    @Override public int getTransform() {
      throwISEIfImageIsInvalid();
      return 0;
    }

    @Override public int getScalingMode() {
      throwISEIfImageIsInvalid();
      return 0;
    }

    @Override public Image.Plane[] getPlanes() {
      throwISEIfImageIsInvalid();
      if (planes == null) {
        int pixel = format == RGB_565 ? 2 : 4;
        // PRIVATE: opaque buffers, no planes, as on a device
        planes = format == PRIVATE ? new Image.Plane[0]
            : new Image.Plane[] {new FakePlane(drawn ? frame.bitmapOrder() : frame.rgba(), width * pixel, pixel)};
      }
      return planes.clone();
    }

    @Override public void close() {
      synchronized (this) {
        if (done) return;
      }
      release();
      owner.released(this);
    }
  }

  static final class FakePlane extends Image.Plane {
    private final ByteBuffer buffer;
    private final int rowStride;
    private final int pixelStride;

    FakePlane(ByteBuffer buffer, int rowStride, int pixelStride) {
      this.buffer = buffer;
      this.rowStride = rowStride;
      this.pixelStride = pixelStride;
    }

    @Override public Object $$robo$getData() {
      return roboData(PLANE_DATA, this);
    }

    @Override public int getRowStride() {
      return rowStride;
    }

    @Override public int getPixelStride() {
      return pixelStride;
    }

    @Override public ByteBuffer getBuffer() {
      return buffer;
    }
  }
}
