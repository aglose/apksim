package dev.apksim.video;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.graphics.SurfaceTexture;
import java.lang.ref.WeakReference;
import java.util.ArrayDeque;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowSurfaceTexture;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;
import org.robolectric.util.reflector.Static;

/**
 * A SurfaceTexture's two uses. One that a view shows is a name in {@link VideoSurfaces}, whose pictures the view draws;
 * for it this keeps the buffer size it was given (setDefaultBufferSize): it is the size of the camera stream an app
 * opened into it (CameraX sets it to the resolution it chose before handing the Surface to the camera), which the fake
 * camera draws its preview at (issue 414). The call itself goes on as before.
 *
 * <p>One that the app reads itself has a queue of frames: each frame drawn into its Surface calls the listener, and
 * updateTexImage puts the next one into the texture it is attached to, if a real GLES context is current. The transform
 * matrix is a device's: the identity before the first frame, then the turn that puts the top row at the top (a buffer's
 * first row is the top one, a GL texture's the bottom one).
 */
@Implements(value = SurfaceTexture.class, isInAndroidSdk = false)
public class ShadowSimSurfaceTexture extends ShadowSurfaceTexture {
  /** A device's queue makes the producer wait at three buffers; here the oldest frame goes. */
  private static final int MAX_QUEUED = 3;

  @RealObject private SurfaceTexture real;
  private volatile long defaultSize;
  private boolean window;

  private record Queued(GraphicFrame frame, long timestamp) {}

  private final Object lock = new Object();
  private final ArrayDeque<Queued> queue = new ArrayDeque<>();
  private WeakReference<SurfaceTexture> self;
  private Queued shown;
  private boolean attached;
  private boolean released;
  private int texture;
  /** The size and format of what the texture holds, packed, so the next frame like it replaces the pixels only. */
  private long stored;

  private static ShadowSimSurfaceTexture shadow(SurfaceTexture texture) {
    Object shadow = texture == null ? null : org.robolectric.shadow.api.Shadow.extract(texture);
    return shadow instanceof ShadowSimSurfaceTexture s ? s : null;
  }

  /** A taken window's queue. Remember its kind even after VideoSurfaces.detach, without keeping the view. */
  static SurfaceTexture windowTexture() {
    SurfaceTexture texture = new SurfaceTexture(false);
    shadow(texture).window = true;
    return texture;
  }

  public static boolean isWindow(SurfaceTexture texture) {
    ShadowSimSurfaceTexture s = shadow(texture);
    return s != null && s.window;
  }

  /** The size [texture] was given with setDefaultBufferSize, {width, height}, or null: also for one no view shows. */
  public static int[] defaultSize(SurfaceTexture texture) {
    ShadowSimSurfaceTexture s = shadow(texture);
    long size = s == null ? 0 : s.defaultSize;
    return size == 0 ? null : new int[] {(int) (size >>> 32), (int) size};
  }

  /** Whether [texture] still takes frames. */
  static boolean open(SurfaceTexture texture) {
    ShadowSimSurfaceTexture s = shadow(texture);
    if (s == null) return false;
    synchronized (s.lock) {
      return !s.released;
    }
  }

  /** Queues [frame], which is this one's now, as the next of [texture] and calls its listener; false for a released one. */
  static boolean offer(SurfaceTexture texture, GraphicFrame frame, long timestamp) {
    ShadowSimSurfaceTexture s = shadow(texture);
    if (s == null) {
      frame.release();
      return false;
    }
    synchronized (s.lock) {
      if (s.released) {
        frame.release();
        return false;
      }
      if (s.queue.size() >= MAX_QUEUED) s.queue.poll().frame.release();
      s.queue.add(new Queued(frame, timestamp));
    }
    reflector(Direct_.class).postEventFromNative(s.self);
    return true;
  }

  @Implementation
  protected void nativeInit(boolean isDetached, int texName, boolean singleBufferMode, WeakReference<SurfaceTexture> weakSelf) {
    self = weakSelf;
    attached = !isDetached;
    texture = texName;
  }

  @Implementation
  protected void nativeUpdateTexImage() {
    synchronized (lock) {
      Queued next = queue.poll();
      if (next != null) {
        if (shown != null) shown.frame.release();
        shown = next;
      }
      if (!attached) return;
      if (next != null) fill();
      else GraphicFrame.bindTexture(texture);
    }
  }

  private void fill() {
    GraphicFrame f = shown.frame;
    long kind = (long) f.format << 48 | (long) f.width << 24 | f.height;
    f.toTexture(texture, kind == stored);
    stored = kind;
  }

  @Implementation
  protected void nativeReleaseTexImage() {
    synchronized (lock) {
      if (shown != null) shown.frame.release();
      shown = null;
    }
  }

  /** The texture is deleted with it, as GLConsumer does. */
  @Implementation
  protected int nativeDetachFromGLContext() {
    synchronized (lock) {
      if (attached && texture != 0) GraphicFrame.deleteTexture(texture);
      attached = false;
      texture = 0;
      stored = 0;
      return 0;
    }
  }

  @Implementation
  protected int nativeAttachToGLContext(int texName) {
    synchronized (lock) {
      if (attached) return -38;  // INVALID_OPERATION: a RuntimeException
      attached = true;
      texture = texName;
      stored = 0;
      if (shown != null) fill();
      return 0;
    }
  }

  @Implementation
  protected void nativeGetTransformMatrix(float[] m) {
    boolean frame;
    synchronized (lock) {
      frame = shown != null;
    }
    java.util.Arrays.fill(m, 0);
    m[0] = m[10] = m[15] = 1;
    m[5] = frame ? -1 : 1;
    m[13] = frame ? 1 : 0;
  }

  @Implementation
  protected long nativeGetTimestamp() {
    synchronized (lock) {
      return shown == null ? 0 : shown.timestamp;
    }
  }

  @Implementation
  protected void nativeRelease() {
    synchronized (lock) {
      released = true;
      attached = false;
      for (Queued q : queue) q.frame.release();
      queue.clear();
      if (shown != null) shown.frame.release();
      shown = null;
    }
  }

  @Implementation
  protected void nativeFinalize() {
    nativeRelease();
  }

  @Implementation
  protected boolean nativeIsReleased() {
    synchronized (lock) {
      return released;
    }
  }

  @Implementation
  protected void setDefaultBufferSize(int width, int height) {
    VideoSurfaces.bufferSize(real, width, height);
    defaultSize = width > 0 && height > 0 && width <= 16384 && height <= 16384 ? (long) width << 32 | height : 0;
    try {
      reflector(Direct_.class, real).setDefaultBufferSize(width, height);
    } catch (UnsatisfiedLinkError e) {
      // nothing native to tell
    }
  }

  @ForType(SurfaceTexture.class)
  interface Direct_ {
    @Direct
    void setDefaultBufferSize(int width, int height);

    @Static
    void postEventFromNative(WeakReference<SurfaceTexture> weakSelf);
  }
}
