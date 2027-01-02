package dev.apksim.video;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Rect;
import android.graphics.SurfaceTexture;
import android.hardware.HardwareBuffer;
import android.media.ImageReader;
import android.os.Parcel;
import android.view.Surface;
import java.util.concurrent.atomic.AtomicLong;
import org.robolectric.annotation.Filter;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowNativeSurface;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;
import org.robolectric.util.reflector.Static;

/**
 * A Surface made from a SurfaceTexture is valid, as on a device. Robolectric's native Surface gives it no native object
 * (0), so {@code isValid()} was false and a consumer that checks (CameraX's SurfaceRequest.provideSurface: "invalid
 * surface", so no preview and no camera session at all) refused it. Such a Surface is only a name here (pictures for it
 * go to {@link VideoSurfaces}), so it gets a handle of its own, negative, which no native code ever sees: every native
 * method taking one answers for it here (valid, no buffers, nothing to release). Every other Surface is Robolectric's,
 * except that its native runtime lacks some of SurfaceNatives' JNI methods (isValid, release: an ImageReader's Surface
 * released by CameraX threw UnsatisfiedLinkError), which answer as a live Surface with nothing to report would.
 *
 * <p>lockCanvas draws into a Bitmap of the Surface's own, which unlockCanvasAndPost gives to the Surface's consumer
 * ({@link SurfaceTarget}): one of three for a view, which keeps the one it shows, else one that is copied. lockHardwareCanvas is a HardwareRenderer's work ({@link ShadowSimHardwareRenderer}).
 */
@Implements(value = Surface.class, minSdk = 26, isInAndroidSdk = false, callNativeMethodsByDefault = true)
public class ShadowSimSurface extends ShadowNativeSurface {
  private static final AtomicLong NEXT = new AtomicLong();
  /** The SurfaceTexture each of our handles was made from, until the Surface is released (weakly: a handle is only a name). */
  private static final java.util.concurrent.ConcurrentHashMap<Long, java.lang.ref.WeakReference<SurfaceTexture>> TEXTURES =
      new java.util.concurrent.ConcurrentHashMap<>();

  /**
   * The SurfaceTexture [surface] was made from (new Surface(texture)), or null: a Surface of another kind, or one
   * released. What native code's ANativeWindow_fromSurface draws into (dev.apksim.NativeWindows).
   */
  public static SurfaceTexture textureOf(Surface surface) {
    if (surface == null) return null;
    long handle = org.robolectric.util.ReflectionHelpers.getField(surface, "mNativeObject");
    java.lang.ref.WeakReference<SurfaceTexture> t = ours(handle) ? TEXTURES.get(handle) : null;
    return t == null ? null : t.get();
  }

  // ANativeWindow_toSurface can outlive both ViewRootImpl's queue and the last native reference. Keep the
  // original (possibly disconnected) texture on that wrapper alone, never in the static handle table.
  private SurfaceTexture windowTexture;

  public static Surface windowSurface(SurfaceTexture texture) {
    Surface surface = new Surface(texture);
    ShadowSimSurface shadow = org.robolectric.shadow.api.Shadow.extract(surface);
    shadow.windowTexture = texture;
    return surface;
  }

  @RealObject private Surface real;
  private SurfaceTexture lockedTexture;
  private Canvas lockedCanvas;
  private Bitmap lockedFrame;
  private Bitmap[] frames;
  private int next;

  // Native renderers such as Rive fall back to drawing through Surface.lockCanvas when EGL
  // is unavailable. Keep the posted image unchanged while the producer draws the next frame.
  @Implementation
  protected Canvas lockCanvas(Rect dirty) throws Surface.OutOfResourcesException {
    prepareCanvas();
    return lock(dirty);
  }

  @Implementation
  protected Canvas lockHardwareCanvas() {
    prepareCanvas();
    return reflector(SurfaceReflector.class, real).lockHardwareCanvas();
  }

  @Implementation
  protected Canvas lockHardwareWideColorGamutCanvas() {
    prepareCanvas();
    return reflector(SurfaceReflector.class, real).lockHardwareWideColorGamutCanvas();
  }

  private void prepareCanvas() {
    // Check before the JNI discard canvas or a cached HWUI context can bypass the native lock.
    if (windowTexture != null && VideoSurfaces.windowOf(windowTexture) == null) {
      throw new IllegalArgumentException("Canvas on a disconnected window");
    }
    // Wait for an encoder without this object's lock or Surface's own, which release() takes.
    InputSurface input = InputSurface.of(real);
    if (input != null) input.awaitRoom();
  }

  private synchronized Canvas lock(Rect dirty) throws Surface.OutOfResourcesException {
    if (lockedCanvas != null) throw new IllegalArgumentException("Surface was already locked");
    SurfaceTexture texture = VideoSurfaces.textureOf(real);
    boolean valid = texture != null && real.isValid();
    int[] size = valid ? VideoSurfaces.bufferSize(texture) : null;
    if (valid && size == null) size = VideoSurfaces.viewSize(texture);
    // A native render thread can already be entering JNI when the UI thread releases the
    // surface. Rive's Canvas fallback dereferences the result even when lockCanvas throws.
    // Let that last frame finish offscreen. Never expose a stale buffer or revive the surface.
    if ((size == null || size[1] <= 0) && nativeProducer()
        && (texture != null || (frames != null || fromTexture()) && SurfaceTarget.of(real) == null)) {
      if (dirty != null) dirty.set(0, 0, 1, 1);
      lockedFrame = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888);
      lockedCanvas = new Canvas(lockedFrame);
      return lockedCanvas;
    }
    // An ImageReader's, or a SurfaceTexture's that no view shows: nativeLockCanvas below.
    if (texture == null) return reflector(SurfaceReflector.class, real).lockCanvas(dirty);
    if (!valid) throw new IllegalStateException("Surface has been released");
    if (size == null || size[1] <= 0) throw new IllegalArgumentException("Surface has no size");
    // A new buffer has no preserved pixels. Android allows widening the dirty rect to the whole surface.
    // Rotate like SimEglRenderer: a full-size ARGB allocation per frame outruns native GC.
    if (frames == null) frames = new Bitmap[3];
    Bitmap frame = frames[next];
    if (frame == null || frame.getWidth() != size[0] || frame.getHeight() != size[1]
        || VideoSurfaces.inUse(frame)) {
      Bitmap old = frame;
      frames[next] = frame = Bitmap.createBitmap(size[0], size[1], Bitmap.Config.ARGB_8888);
      if (old != null) VideoSurfaces.retire(old);
    } else {
      frame.eraseColor(0);
    }
    Canvas canvas = new Canvas(frame);
    if (dirty != null) dirty.set(0, 0, size[0], size[1]);
    lockedFrame = frame;
    lockedTexture = texture;
    lockedCanvas = canvas;
    return canvas;
  }

  @Implementation
  protected synchronized void unlockCanvasAndPost(Canvas canvas) {
    if (lockedCanvas == null) {
      boolean hardware = org.robolectric.util.ReflectionHelpers.getField(real, "mHwuiContext") != null;  // lockHardwareCanvas
      if (!hardware && VideoSurfaces.textureOf(real) != null) throw new IllegalStateException("Surface was not locked");
      reflector(SurfaceReflector.class, real).unlockCanvasAndPost(canvas);
      // The direct call bypassed ShadowNativeSurface's AFTER filter for ImageReader.
      super.unlockCanvasAndPost(canvas);
      return;
    }
    if (canvas != lockedCanvas) throw new IllegalArgumentException("Canvas was not locked by this surface");
    canvas.setBitmap(null);
    Bitmap frame = lockedFrame;
    SurfaceTexture texture = lockedTexture;
    lockedTexture = null;
    lockedCanvas = null;
    lockedFrame = null;
    if (texture == null || frames == null) {
      // JNI discard canvas or an outstanding lock whose pool was released.
      frame.recycle();
      return;
    }
    next = (next + 1) % frames.length;
    if (real.isValid()) new SurfaceTarget(null, texture).post(frame, InputSurface.NOW);
  }

  @Override
  @Filter(order = Filter.Order.AFTER)
  protected synchronized void release() {
    super.release();
    windowTexture = null;
    dropFrames();
  }

  /**
   * Frees the Canvas pictures of [surface], which its consumer has closed and the app may never release (MediaRecorder's).
   * Not with a lock held that a consumer's {@link VideoSurfaces#publish} takes: posting a Canvas holds this Surface's.
   */
  static void dropFrames(Surface surface) {
    if (org.robolectric.shadow.api.Shadow.extract(surface) instanceof ShadowSimSurface s) s.dropFrames();
  }

  private synchronized void dropFrames() {
    if (frames == null) return;
    for (Bitmap frame : frames) {
      if (frame != null && frame != lockedFrame) VideoSurfaces.retire(frame);
    }
    frames = null;
    next = 0;
  }

  // After detach, the registry no longer has the texture. Surface retains its original name.
  private boolean fromTexture() {
    String name = org.robolectric.util.ReflectionHelpers.getField(real, "mName");
    return name != null && name.startsWith("android.graphics.SurfaceTexture@");
  }

  // A direct call from a JNI-attached worker ends at Surface.lockCanvas.
  // Java callers must still see the normal released-surface exception.
  private static boolean nativeProducer() {
    return StackWalker.getInstance().walk(stack -> stack.reduce((first, last) -> last)
        .map(frame -> frame.getClassName().equals("android.view.Surface") && frame.getMethodName().equals("lockCanvas"))
        .orElse(false));
  }

  /** What a Surface's Canvas draws into: kept between frames, so a dirty rectangle's outside is the last one's. */
  private static final class Software {
    final int[] size;
    Bitmap bitmap;

    Software(int[] size) {
      this.size = size;
    }
  }

  /** By the Surface's handle (not its consumer, or a reader the app has dropped would stay), until it is released. */
  private static final java.util.concurrent.ConcurrentHashMap<Long, Software> SOFTWARE =
      new java.util.concurrent.ConcurrentHashMap<>();
  /** The locked ones, by the Surface's handle, until they are posted or the Surface is released. */
  private static final java.util.concurrent.ConcurrentHashMap<Long, Software> LOCKED =
      new java.util.concurrent.ConcurrentHashMap<>();
  /**
   * The handles whose next nativeRelease is unlockCanvasAndPost's: it lets go of the reference that nativeLockCanvas takes on
   * a device, and there is none here.
   */
  private static final java.util.Set<Long> POSTED = java.util.concurrent.ConcurrentHashMap.newKeySet();

  private static SurfaceTarget targetOf(long handle) {
    if (ours(handle)) {
      java.lang.ref.WeakReference<SurfaceTexture> t = TEXTURES.get(handle);
      SurfaceTexture texture = t == null ? null : t.get();
      if (texture != null) return new SurfaceTarget(null, texture);
    }
    ImageReader reader = dev.apksim.camera.ShadowSimImageReader.readerOf(handle);
    return reader == null ? null : new SurfaceTarget(reader, null);
  }

  private static boolean ours(long handle) {
    return handle < 0;
  }

  /** Robolectric's native call, or {@code fallback} where its runtime does not have it. */
  private static <T> T or(java.util.function.Supplier<T> call, T fallback) {
    try {
      return call.get();
    } catch (UnsatisfiedLinkError e) {
      return fallback;
    }
  }

  private static void or(Runnable call) {
    try {
      call.run();
    } catch (UnsatisfiedLinkError e) {
      // nothing to do without it
    }
  }

  @Implementation
  protected static long nativeCreateFromSurfaceTexture(SurfaceTexture texture) {
    long handle = -NEXT.incrementAndGet();
    if (texture != null) TEXTURES.put(handle, new java.lang.ref.WeakReference<>(texture));
    return handle;
  }

  @Implementation
  protected static boolean nativeIsValid(long handle) {
    return ours(handle) || or(() -> ShadowNativeSurface.nativeIsValid(handle), handle != 0);
  }

  @Implementation
  protected static void nativeRelease(long handle) {
    if (handle == 0 || POSTED.remove(handle)) return;
    Software drawn = SOFTWARE.remove(handle);
    // One that is locked is still drawn into, though no longer posted: the collector takes it.
    if (LOCKED.remove(handle) == null && drawn != null) drawn.bitmap.recycle();
    dev.apksim.camera.ShadowSimImageReader.forget(handle);
    if (ours(handle)) {
      TEXTURES.remove(handle);
      return;
    }
    try {
      ShadowNativeSurface.nativeRelease(handle);
    } catch (UnsatisfiedLinkError e) {
      dev.apksim.HeapTrim.releaseRefBase(handle);
    }
  }

  @Implementation
  protected static void nativeDestroy(long handle) {
    if (!ours(handle)) or(() -> reflector(SurfaceReflector.class).nativeDestroy(handle));
  }

  @Implementation
  protected static long nativeLockCanvas(long handle, Canvas canvas, Rect dirty) throws Surface.OutOfResourcesException {
    SurfaceTarget target = targetOf(handle);
    // A window's own Surface: what is drawn into it is seen by nothing here.
    if (target == null) throw new IllegalArgumentException("apksim: lockCanvas on a Surface with no consumer");
    if (target.disconnectedWindow()) throw new IllegalArgumentException("Canvas on a disconnected window");
    if (!target.drawable()) throw new IllegalArgumentException("lockCanvas on an ImageReader's YUV or JPEG buffers");
    int[] size = target.size();
    Software s = SOFTWARE.get(handle);
    if (s == null || s.size[0] != size[0] || s.size[1] != size[1]) {
      Software made = new Software(size);
      made.bitmap = Bitmap.createBitmap(size[0], size[1], Bitmap.Config.ARGB_8888);
      made.bitmap.setDensity(Bitmap.DENSITY_NONE);
      if (s != null) s.bitmap.recycle();
      SOFTWARE.put(handle, s = made);
      if (dirty != null) dirty.set(0, 0, size[0], size[1]);
    }
    // Without a dirty rectangle nothing of the last frame is promised.
    if (dirty == null) s.bitmap.eraseColor(0);
    canvas.setBitmap(s.bitmap);
    if (dirty != null) canvas.clipRect(dirty);
    LOCKED.put(handle, s);
    return handle;  // as on a device: with any other, unlockCanvasAndPost logs a warning for each frame
  }

  @Implementation
  protected static void nativeUnlockCanvasAndPost(long handle, Canvas canvas) {
    POSTED.add(handle);
    Software s = LOCKED.remove(handle);
    if (s == null) return;
    canvas.setBitmap(null);
    SurfaceTarget target = targetOf(handle);
    if (target == null || target.disconnectedWindow()) {
      // Its consumer is gone.
    } else if (target.reader() != null) {
      dev.apksim.camera.ShadowSimImageReader.offerCanvas(target.reader(), s.bitmap, System.nanoTime());
    } else if (target.keeps()) {
      // A view came to show the texture since lockCanvas, and keeps the Bitmap until its next one.
      Bitmap copy = s.bitmap.copy(Bitmap.Config.ARGB_8888, false);
      target.post(copy, System.nanoTime());
      VideoSurfaces.retire(copy);
    } else {
      target.post(s.bitmap, System.nanoTime());
    }
  }

  @Implementation
  protected static boolean nativeIsConsumerRunningBehind(long handle) {
    return !ours(handle) && or(() -> ShadowNativeSurface.nativeIsConsumerRunningBehind(handle), false);
  }

  /** Before one of our textures or an app's ImageReader in a parcel, where the native code would write the Surface's buffer queue. */
  private static final int OURS = 0x53_49_4d_53;
  /** Beside it: a parcel read in another process of the app or in another app, whose consumers are others, gives an invalid Surface. */
  private static final long PROCESS = new java.security.SecureRandom().nextLong();
  /** The textures and readers whose Surfaces were written to a parcel: a Surface may be released before its copy is read. */
  private static final java.util.Map<Object, Long> SENT = new java.util.WeakHashMap<>();
  private static long lastSent;

  /** The number of a texture or a reader in a parcel, or 0 for none. */
  private static long sent(Object consumer) {
    if (consumer == null) return 0;
    synchronized (SENT) {
      return SENT.computeIfAbsent(consumer, c -> ++lastSent);
    }
  }

  private static Object sent(long number) {
    synchronized (SENT) {
      for (java.util.Map.Entry<Object, Long> e : SENT.entrySet()) if (e.getValue() == number) return e.getKey();
    }
    return null;
  }

  /**
   * One of ours stays what it was, as a Surface sent to a service on a device does: a handle of the copy's own, for the same
   * texture or reader. The Surface read into lets go of what it had ({@code handle}): Surface.readFromParcel leaves that to this method.
   */
  @Implementation
  protected static long nativeReadFromParcel(long handle, Parcel parcel) {
    int at = parcel.dataPosition();
    if (parcel.dataAvail() >= 20 && parcel.readInt() == OURS) {
      long process = parcel.readLong(), number = parcel.readLong();
      Object consumer = process == PROCESS ? sent(number) : null;
      nativeRelease(handle);
      if (consumer instanceof ImageReader reader) {
        long copy = -NEXT.incrementAndGet();
        dev.apksim.camera.ShadowSimImageReader.share(copy, reader);
        return copy;
      }
      return consumer == null ? 0 : nativeCreateFromSurfaceTexture((SurfaceTexture) consumer);
    }
    parcel.setDataPosition(at);
    if (ours(handle)) {
      nativeRelease(handle);
      handle = 0;
    }
    return ShadowNativeSurface.nativeReadFromParcel(handle, parcel);
  }

  @Implementation
  protected static void nativeWriteToParcel(long handle, Parcel parcel) {
    SurfaceTarget target = targetOf(handle);
    if (target == null && !ours(handle)) {
      ShadowNativeSurface.nativeWriteToParcel(handle, parcel);
      return;
    }
    parcel.writeInt(OURS);
    parcel.writeLong(PROCESS);
    parcel.writeLong(sent(target == null ? null : target.reader() != null ? target.reader() : target.texture()));
  }

  @Implementation
  protected static void nativeAllocateBuffers(long handle) {
    if (!ours(handle)) or(() -> ShadowNativeSurface.nativeAllocateBuffers(handle));
  }

  @Implementation
  protected static int nativeGetWidth(long handle) {
    SurfaceTarget target = targetOf(handle);
    if (target != null) return target.size()[0];
    return ours(handle) ? 0 : or(() -> ShadowNativeSurface.nativeGetWidth(handle), 0);
  }

  @Implementation
  protected static int nativeGetHeight(long handle) {
    SurfaceTarget target = targetOf(handle);
    if (target != null) return target.size()[1];
    return ours(handle) ? 0 : or(() -> ShadowNativeSurface.nativeGetHeight(handle), 0);
  }

  @Implementation
  protected static long nativeGetNextFrameNumber(long handle) {
    return ours(handle) ? 0 : or(() -> ShadowNativeSurface.nativeGetNextFrameNumber(handle), 0L);
  }

  @Implementation
  protected static int nativeSetScalingMode(long handle, int mode) {
    return ours(handle) ? 0 : or(() -> ShadowNativeSurface.nativeSetScalingMode(handle, mode), 0);
  }

  @Implementation
  protected static int nativeForceScopedDisconnect(long handle) {
    return ours(handle) ? 0 : or(() -> ShadowNativeSurface.nativeForceScopedDisconnect(handle), 0);
  }

  @Implementation
  protected static int nativeAttachAndQueueBufferWithColorSpace(long handle, HardwareBuffer buffer, int colorSpaceId) {
    return ours(handle) ? 0 : ShadowNativeSurface.nativeAttachAndQueueBufferWithColorSpace(handle, buffer, colorSpaceId);
  }

  @Implementation
  protected static int nativeSetSharedBufferModeEnabled(long handle, boolean enabled) {
    return ours(handle) ? 0 : or(() -> ShadowNativeSurface.nativeSetSharedBufferModeEnabled(handle, enabled), 0);
  }

  @Implementation
  protected static int nativeSetAutoRefreshEnabled(long handle, boolean enabled) {
    return ours(handle) ? 0 : or(() -> ShadowNativeSurface.nativeSetAutoRefreshEnabled(handle, enabled), 0);
  }

  @Implementation
  protected static int nativeSetFrameRate(long handle, float frameRate, int compatibility, int strategy) {
    return ours(handle) ? 0 : or(() -> ShadowNativeSurface.nativeSetFrameRate(handle, frameRate, compatibility, strategy), 0);
  }

  @ForType(Surface.class)
  interface SurfaceReflector {
    @Direct
    Canvas lockCanvas(Rect dirty) throws Surface.OutOfResourcesException;

    @Direct
    void unlockCanvasAndPost(Canvas canvas);

    @Direct
    Canvas lockHardwareCanvas();

    @Direct
    Canvas lockHardwareWideColorGamutCanvas();

    @Static
    @Direct
    void nativeDestroy(long handle);
  }
}
