package android.media;

import android.graphics.ImageFormat;
import android.graphics.PixelFormat;
import android.hardware.HardwareBuffer;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import java.nio.ByteBuffer;
import java.util.ArrayDeque;

/** The frames drawn on a surface, one by one, in the reader's pixel format. */
public class ImageReader implements AutoCloseable {
  public interface OnImageAvailableListener { void onImageAvailable(ImageReader reader); }

  public static final class Builder {
    private final int width, height;
    private int format = PixelFormat.RGBA_8888, max = 1, space, buffers = 1;
    private long usage = 3; // USAGE_CPU_READ_OFTEN
    public Builder(int width, int height) { this.width = width; this.height = height; }
    public Builder setMaxImages(int n) { max = n; return this; }
    public Builder setUsage(long to) { usage = to; return this; }
    public Builder setImageFormat(int to) { format = to; return this; }
    public Builder setDefaultHardwareBufferFormat(int to) { buffers = to; return this; }
    public Builder setDefaultDataSpace(int to) { space = to; return this; }
    public ImageReader build() { return new ImageReader(width, height, format, max, usage, space, buffers); }
  }

  private final int width, height, format, max, space, buffers;
  private final long usage;
  private final Surface surface, producer; // the app may release the first
  private final ArrayDeque<Pixels> waiting = new ArrayDeque<>();
  private int taken;
  private volatile boolean closed;
  private OnImageAvailableListener listener;
  private Handler handler;

  private ImageReader(int width, int height, int format, int max, long usage, int space, int buffers) {
    if (width < 1 || height < 1) throw new IllegalArgumentException("The image dimensions must be positive");
    if (max < 1) throw new IllegalArgumentException("Maximum outstanding image count must be at least 1");
    if (format == ImageFormat.NV21) throw new IllegalArgumentException("NV21 format is not supported");
    this.width = width;
    this.height = height;
    this.format = format;
    this.max = max;
    this.usage = usage;
    this.space = space;
    this.buffers = buffers;
    surface = open(width, height);
    producer = ImageWriter.producer(surface);
  }
  public static ImageReader newInstance(int width, int height, int format, int max) { return newInstance(width, height, format, max, format == ImageFormat.PRIVATE ? 0 : 3); }
  public static ImageReader newInstance(int width, int height, int format, int max, long usage) { return new ImageReader(width, height, format, max, usage, 0, format == PixelFormat.RGBA_8888 ? 1 : 0); }

  private native Surface open(int width, int height);
  /** Ends the producer for whoever still has it. */
  private static native void end(Surface producer);

  /** A phone makes who draws wait when nobody takes the frames. Here the oldest that waits is lost. */
  void posted(byte[] pixels, int width, int height, long timestamp) {
    if (format != ImageFormat.YUV_420_888 && format != ImageFormat.JPEG && format != ImageFormat.PRIVATE && format != PixelFormat.RGBA_8888 && format != PixelFormat.RGBX_8888 && format != PixelFormat.RGB_565)
      throw new UnsupportedOperationException("ImageReader format " + format + " drawn on with a surface");
    OnImageAvailableListener to;
    Handler on;
    synchronized (this) {
      if (closed) return;
      if (waiting.size() + taken > max) waiting.poll();
      waiting.add(new Pixels(width, height, format, ByteBuffer.allocateDirect(pixels.length).put(pixels), timestamp, this));
      to = listener;
      on = handler;
    }
    if (to != null) on.post(() -> { synchronized (this) { if (closed || listener != to) return; } to.onImageAvailable(this); });
  }
  synchronized boolean cameraFrame(byte[] pixels, long timestamp) {
    if (closed || waiting.size() + taken >= max) return false;
    posted(pixels, width, height, timestamp);
    return true;
  }
  synchronized void gone() { taken--; }

  public int getWidth() { return width; }
  public int getHeight() { return height; }
  public int getImageFormat() { return format; }
  public int getHardwareBufferFormat() { return buffers; }
  public int getDataSpace() { return space; }
  public int getMaxImages() { return max; }
  public long getUsage() { return usage; }
  public Surface getSurface() { return surface; }

  public synchronized Image acquireNextImage() {
    if (closed) return null;
    if (waiting.isEmpty()) return null;
    if (taken >= max) throw new IllegalStateException("maxImages (" + max + ") has already been acquired, call #close before acquiring more.");
    taken++;
    return waiting.poll();
  }
  public synchronized Image acquireLatestImage() {
    while (waiting.size() > 1) waiting.poll();
    return acquireNextImage();
  }
  public void setOnImageAvailableListener(OnImageAvailableListener to, Handler on) {
    if (to != null && on == null && Looper.myLooper() == null) throw new IllegalArgumentException("handler is null but the current thread is not a looper");
    synchronized (this) {
      listener = to;
      handler = to == null ? null : on != null ? on : new Handler(Looper.myLooper());
    }
  }
  public synchronized void discardFreeBuffers() { waiting.clear(); }
  @Override public void close() {
    synchronized (this) {
      if (closed) return;
      closed = true;
      listener = null;
      waiting.clear();
    }
    surface.release();
    end(producer);
  }
  @Override protected void finalize() throws Throwable { try { close(); } finally { super.finalize(); } }

  /** One frame. */
  static final class Pixels extends Image {
    final int width, height, format;
    private final ByteBuffer rgba;
    private ImageReader from;
    private long time;
    private int space;
    private boolean open = true;

    Pixels(int width, int height, int format, ByteBuffer rgba, long time, ImageReader from) {
      this.width = width;
      this.height = height;
      this.format = format;
      this.rgba = rgba;
      this.time = time;
      this.from = from;
      rgba.rewind();
    }
    ByteBuffer bytes() { live(); return rgba; }
    private synchronized void live() {
      // Closing a reader invalidates even images already acquired. ImageWriter owns its images directly.
      if (!open || from != null && from.closed) throw new IllegalStateException("Image is already closed");
    }
    @Override public int getWidth() { live(); return width; }
    @Override public int getHeight() { live(); return height; }
    @Override public int getFormat() { live(); return format; }
    @Override public long getTimestamp() { live(); return time; }
    @Override public void setTimestamp(long to) { live(); time = to; }
    @Override public int getDataSpace() { live(); return space; }
    @Override public void setDataSpace(int to) { live(); space = to; }
    private android.graphics.Rect crop;
    @Override public android.graphics.Rect getCropRect() { live(); return crop == null ? new android.graphics.Rect(0, 0, width, height) : new android.graphics.Rect(crop); }
    @Override public void setCropRect(android.graphics.Rect r) {
      live();
      if (r != null) {
        r = new android.graphics.Rect(r);
        if (!r.intersect(0, 0, width, height)) r.setEmpty();
      }
      crop = r;
    }
    private native HardwareBuffer buffer(ByteBuffer pixels, int width, int height, int format, long usage);
    @Override public synchronized HardwareBuffer getHardwareBuffer() {
      live();
      // PRIVATE is opaque to a CPU reader, but the Surface still posts RGBA pixels for the GPU.
      return buffer(rgba, width, height, format == ImageFormat.PRIVATE ? HardwareBuffer.RGBA_8888 : format,
          from != null ? from.usage : HardwareBuffer.USAGE_CPU_WRITE_OFTEN);
    }
    private Plane plane(int start, int length, int row, int pixel) {
      ByteBuffer bytes = rgba.duplicate();
      bytes.position(start);
      bytes.limit(start + length);
      ByteBuffer slice = bytes.slice();
      return new Plane() {
        @Override public int getRowStride() { live(); return row; }
        @Override public int getPixelStride() { live(); return pixel; }
        @Override public ByteBuffer getBuffer() { live(); return slice; }
      };
    }
    @Override public Plane[] getPlanes() {
      live();
      if (format == ImageFormat.PRIVATE) return new Plane[0];
      if (format == ImageFormat.JPEG) return new Plane[]{plane(0, rgba.capacity(), 0, 0)};
      if (format == ImageFormat.YUV_420_888) {
        int y = width * height, stride = (width + 1) & ~1;
        int chroma = stride * ((height + 1) / 2) - 1;
        // NV21 shares the VU bytes. Neither plane exposes the trailing padding byte.
        return new Plane[]{plane(0, y, width, 1), plane(y + 1, chroma, stride, 2), plane(y, chroma, stride, 2)};
      }
      return new Plane[]{new Plane() {
        @Override public int getRowStride() { return width * getPixelStride(); }
        @Override public int getPixelStride() { live(); return format == PixelFormat.RGB_565 ? 2 : 4; }
        @Override public ByteBuffer getBuffer() { live(); return rgba; }
      }};
    }
    @Override public synchronized void close() {
      if (!open) return;
      open = false;
      if (from != null) from.gone();
      from = null;
    }
  }
}
