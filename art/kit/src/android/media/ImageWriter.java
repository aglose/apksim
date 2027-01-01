package android.media;

import android.graphics.PixelFormat;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import java.nio.ByteBuffer;
import java.util.HashSet;
import java.util.Set;

/** Frames an app writes itself, as RGBA, onto a surface that takes them. */
public class ImageWriter implements AutoCloseable {
  public interface OnImageReleasedListener { void onImageReleased(ImageWriter writer); }

  public static final class Builder {
    private final Surface surface;
    private int max = 1, format = PixelFormat.RGBA_8888, space;
    private long usage = 48; // USAGE_CPU_WRITE_OFTEN
    public Builder(Surface surface) { this.surface = surface; }
    public Builder setWidthAndHeight(int width, int height) { throw new UnsupportedOperationException("ImageWriter.Builder.setWidthAndHeight"); }
    public Builder setMaxImages(int n) { max = n; return this; }
    public Builder setImageFormat(int to) { format = to; return this; }
    public Builder setHardwareBufferFormat(int to) { format = to; return this; }
    public Builder setDataSpace(int to) { space = to; return this; }
    public Builder setUsage(long to) { usage = to; return this; }
    public ImageWriter build() { return new ImageWriter(surface, max, format, space, usage); }
  }

  private final Surface surface;
  private final int width, height, max, format, space;
  private final long usage;
  private final Set<Image> out = new HashSet<>();
  private boolean closed;
  private OnImageReleasedListener listener;
  private Handler handler;

  private ImageWriter(Surface surface, int max, int format, int space, long usage) {
    if (surface == null || max < 1) throw new IllegalArgumentException("Illegal input argument: surface " + surface + ", maxImages: " + max);
    if (format != PixelFormat.RGBA_8888 && format != PixelFormat.RGBX_8888) throw new UnsupportedOperationException("ImageWriter format " + format);
    long size = size(surface);
    if (size == 0) throw new IllegalArgumentException("Surface is not valid");
    this.surface = producer(surface);
    this.max = max;
    this.format = format;
    this.space = space;
    this.usage = usage;
    width = (int) (size >> 32);
    height = (int) size;
  }
  public static ImageWriter newInstance(Surface surface, int max) { return newInstance(surface, max, PixelFormat.RGBA_8888); }
  public static ImageWriter newInstance(Surface surface, int max, int format) { return new ImageWriter(surface, max, format, 0, 48); }

  private static native long size(Surface surface);
  /** A Surface of the same producer for whoever draws into the app's: the app may release its own, or return it through a Parcel, meanwhile. */
  static native Surface producer(Surface surface);
  private static native void post(Surface surface, byte[] rgba, int width, int height);

  private void live() { if (closed) throw new IllegalStateException("ImageWriter is already closed"); }
  public int getWidth() { return width; }
  public int getHeight() { return height; }
  public int getMaxImages() { return max; }
  public int getFormat() { return format; }
  public int getHardwareBufferFormat() { return format; }
  public int getDataSpace() { return space; }
  public long getUsage() { return usage; }
  public synchronized Image dequeueInputImage() {
    live();
    if (out.size() >= max) throw new IllegalStateException("Already dequeued max number of images " + max);
    Image i = new ImageReader.Pixels(width, height, format, ByteBuffer.allocateDirect(width * height * 4), 0, null);
    out.add(i);
    return i;
  }
  public void queueInputImage(Image image) {
    if (image == null) throw new IllegalArgumentException("image shouldn't be null");
    if (!(image instanceof ImageReader.Pixels)) throw new UnsupportedOperationException("ImageWriter.queueInputImage of " + image.getClass().getName());
    ImageReader.Pixels p = (ImageReader.Pixels) image;
    byte[] rgba = new byte[width * height * 4];
    OnImageReleasedListener to;
    Handler on;
    synchronized (this) {
      live();
      if (!out.remove(image) && (p.getWidth() != width || p.getHeight() != height)) throw new IllegalArgumentException("Image size does not match the surface");
      ByteBuffer from = p.bytes().duplicate();
      from.clear();
      from.get(rgba);
      image.close();
      to = listener;
      on = handler;
    }
    post(surface, rgba, width, height);
    if (to != null) on.post(() -> to.onImageReleased(this));
  }
  public synchronized void setOnImageReleasedListener(OnImageReleasedListener to, Handler on) {
    if (to != null && on == null && Looper.myLooper() == null) throw new IllegalArgumentException("handler is null but the current thread is not a looper");
    listener = to;
    handler = to == null ? null : on != null ? on : new Handler(Looper.myLooper());
  }
  @Override public synchronized void close() {
    closed = true;
    for (Image i : out) i.close();
    out.clear();
  }
}
