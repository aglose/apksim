package dev.apksim.video;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.SurfaceTexture;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewTreeObserver;
import java.util.Map;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.concurrent.CopyOnWriteArraySet;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowSurfaceView;

/**
 * A SurfaceView whose surface works without a compositor. On a device the view's surface is a separate layer behind
 * the window, created once the view is attached and laid out; Robolectric's holder never creates one, so a video
 * player given a SurfaceView decoded every frame and had nowhere to show it. Here the holder's Surface is named after a
 * SurfaceTexture registered with {@link VideoSurfaces}, as {@link ShadowSimTextureView}'s is, its callbacks hear
 * surfaceCreated/surfaceChanged once the view has a size and surfaceDestroyed when it leaves the window, and the view
 * draws the latest picture published under that name in its bounds (in the window, where the hole would be).
 *
 * <p>The surface comes up, and follows the view's size, from an OnPreDrawListener, as SurfaceView's own: in the
 * window's traversal, after the layout and before anything is drawn. Not in draw(): an app's callback may add, remove or
 * invalidate views, which a window being recorded must not see. Each callback hears surfaceCreated once for a surface
 * and surfaceChanged once for a size and format, however it came to be registered ({@link #tell}).
 *
 * <p>The holder's Surface is one object for the view's life and never null, as on a device: empty and invalid until the
 * surface comes up, and again once it went. A view may ask for it while it is attached (Flutter's video_player does in a
 * platform view), and an app may keep the one it got in onCreate.
 *
 * <p>Running instances only: test runs keep Robolectric's holder, which their tests drive (getFakeSurfaceHolder), with
 * that Surface, which stays invalid there.
 */
@Implements(SurfaceView.class)
public class ShadowSimSurfaceView extends ShadowSurfaceView {
  private static final Paint FILTER = new Paint(Paint.FILTER_BITMAP_FLAG);

  @RealObject private SurfaceView real;
  private final Holder holder = new Holder();
  private final FakeSurfaceHolder testHolder = new TestHolder();
  private final Surface surface = new Surface();  // the view's one: valid while there is a texture (or until the app releases it)
  private SurfaceTexture texture;  // null: there is no surface
  private int width;
  private int height;
  // The buffer size the app asked for (SurfaceHolder.setFixedSize), else 0: the view's size.
  private int fixedWidth;
  private int fixedHeight;
  // SurfaceHolder.setFormat: what was asked for, which is what surfaceChanged reports. A SurfaceView is opaque unless that
  // has alpha.
  private volatile int format = PixelFormat.RGB_565;  // a render thread reads it (NativeWindows.format)

  /** Whether [view]'s surface was given a format with alpha (SurfaceHolder.setFormat): its pictures are then blended. */
  public static boolean translucent(SurfaceView view) {
    return PixelFormat.formatHasAlpha(format(view));
  }

  /** The PixelFormat [view]'s surface was given. */
  public static int format(SurfaceView view) {
    Object shadow = org.robolectric.shadow.api.Shadow.extract(view);
    return shadow instanceof ShadowSimSurfaceView ? ((ShadowSimSurfaceView) shadow).format : PixelFormat.RGB_565;
  }

  /**
   * The callbacks that have heard surfaceCreated for this surface, with the size and format surfaceChanged last told them. One that
   * was removed stays, so that adding it again does not tell it twice, until {@link #forgetRemoved}.
   */
  private final Map<SurfaceHolder.Callback, int[]> heard = java.util.Collections.synchronizedMap(new WeakHashMap<>());  // an app may remove a callback on any thread
  private final ViewTreeObserver.OnPreDrawListener preDraw = () -> {
    update();
    return true;
  };

  /** Test runs keep Robolectric's SurfaceView: an app's tests may drive its fake holder. Read each time: a standby
   * JVM loads this class before it knows whether its launch is a test run. */
  private static boolean testRun() {
    return System.getProperty("apksim.instrument") != null;
  }

  @Implementation
  @Override
  protected SurfaceHolder getHolder() {
    return testRun() ? testHolder : holder;
  }

  @Override
  public FakeSurfaceHolder getFakeSurfaceHolder() {
    return testHolder;
  }

  @Implementation
  @Override
  protected void onAttachedToWindow() {
    super.onAttachedToWindow();
    if (testRun()) return;
    real.setWillNotDraw(false);  // SurfaceView skips draw(): the window has a hole there on a device
    real.getViewTreeObserver().addOnPreDrawListener(preDraw);
  }

  /** The buffers' width: the fixed one, else the view's own. */
  private int bufferWidth() {
    return fixedWidth > 0 ? fixedWidth : real.getWidth();
  }

  private int bufferHeight() {
    return fixedHeight > 0 ? fixedHeight : real.getHeight();
  }

  /** Whether a device would have no surface for this view, though it is in a window. */
  private boolean hidden() {
    return real.getVisibility() != View.VISIBLE || real.getWindowVisibility() != View.VISIBLE;
  }

  /** Whether the surface is not what the view asks for. A hidden view's is made, or resized, once it is shown. */
  private boolean stale() {
    if (real.getWidth() <= 0 || real.getHeight() <= 0 || !real.isAttachedToWindow()) return false;
    if (hidden()) return false;
    return texture == null || width != bufferWidth() || height != bufferHeight();
  }

  /** Creates the surface once the view has a size, and reports size changes. */
  private void update() {
    if (!stale()) return;
    width = bufferWidth();
    height = bufferHeight();
    if (texture == null) {
      texture = new SurfaceTexture(false);
      VideoSurfaces.attach(texture, real);
      // The name first: it says whose surface this is ([VideoSurfaces.textureOf]) as soon as the handle makes it valid.
      org.robolectric.util.ReflectionHelpers.setField(Surface.class, surface, "mName", texture.toString());
      surface.transferFrom(new Surface(texture));
    }
    // The buffers' size: the fixed size, else the view's own (CameraX's PreviewView lays its SurfaceView out at the
    // camera resolution and scales it), which a camera stream opened into this surface has (FakeCamera).
    VideoSurfaces.bufferSize(texture, width, height);
    tell(holder.callbacks.toArray(new SurfaceHolder.Callback[0]));
  }

  /**
   * Tells these callbacks what they have not heard yet: all of them surfaceCreated, then all surfaceChanged, as
   * SurfaceView does. A callback is noted before it is called, and one that takes the view out of its window ends it.
   */
  private void tell(SurfaceHolder.Callback... callbacks) {
    SurfaceTexture told = texture;
    for (SurfaceHolder.Callback c : callbacks) {
      if (heard.putIfAbsent(c, new int[3]) != null) continue;
      c.surfaceCreated(holder);
      if (texture != told) return;
    }
    for (SurfaceHolder.Callback c : callbacks) {
      int[] had = heard.get(c);
      if (had == null || had[0] == width && had[1] == height && had[2] == format) continue;
      had[0] = width;
      had[1] = height;
      had[2] = format;
      c.surfaceChanged(holder, format, width, height);
      if (texture != told) return;
    }
  }

  /**
   * The view or its window was hidden (a stopped activity's is). A device destroys the surface then, and a callback
   * removed before that and added again after it (in onPause and onResume) hears of a new one. Here the surface stays, so
   * such a callback is to hear of it again; those still registered hear nothing, as they were not told it went. One
   * removed while the view is hidden is forgotten as it goes ({@link Holder#removeCallback}).
   */
  private void forgetRemoved() {
    if (texture != null) heard.keySet().retainAll(holder.callbacks);
  }

  @Implementation
  protected void setVisibility(int visibility) {
    org.robolectric.util.reflector.Reflector.reflector(SurfaceViewReflector.class, real).setVisibility(visibility);
    if (visibility != View.VISIBLE) forgetRemoved();
  }

  @Implementation
  protected void onWindowVisibilityChanged(int visibility) {
    org.robolectric.util.reflector.Reflector.reflector(SurfaceViewReflector.class, real).onWindowVisibilityChanged(visibility);
    if (visibility != View.VISIBLE) forgetRemoved();
  }

  @Implementation
  protected void onDetachedFromWindow() {
    real.getViewTreeObserver().removeOnPreDrawListener(preDraw);
    if (texture != null) {
      for (SurfaceHolder.Callback c : holder.callbacks) c.surfaceDestroyed(holder);
      VideoSurfaces.detach(texture);
      surface.release();
      texture.release();  // a producer that is late would queue its frames in it, for nobody
      texture = null;
      width = height = 0;
      heard.clear();
    }
    org.robolectric.util.reflector.Reflector.reflector(SurfaceViewReflector.class, real).onDetachedFromWindow();
  }

  @Implementation
  protected void draw(Canvas canvas) {
    if (testRun()) {
      org.robolectric.util.reflector.Reflector.reflector(SurfaceViewReflector.class, real).draw(canvas);
      return;
    }
    // Laid out since the traversal's OnPreDrawListeners ran (Compose lays an AndroidView out in the window's draw): the
    // next traversal brings the surface up. On a device the view asks for one as it is attached (requestTransparentRegion).
    if (stale()) real.postInvalidateOnAnimation();
    VideoSurfaces.withPicture(texture, canvas, picture ->
        canvas.drawBitmap(picture, null, new Rect(0, 0, real.getWidth(), real.getHeight()), FILTER));
  }

  /**
   * GLSurfaceView on this surface: its own code runs, so its GL thread makes an EGL context when the surface comes up and
   * calls the renderer, at the display's rate (ShadowSimEGL14.eglSwapBuffers). What it draws on a real EGL is shown
   * ({@link EglWindow}); the stand-in draws nothing (docs/internals/rendering.md "GLES"). An object has one shadow, so Robolectric's
   * ShadowGLSurfaceView, which extends its own ShadowSurfaceView, threw ClassCastException from the constructor (issue
   * 898); it makes onPause and onResume do nothing, which the GL thread here must hear. In a test run no surface comes up
   * (Robolectric's holder), and the thread waits until the view leaves its window.
   */
  @Implements(android.opengl.GLSurfaceView.class)
  public static class ShadowSimGLSurfaceView extends ShadowSimSurfaceView {}

  /**
   * VideoView on this surface: its own code runs over {@link ShadowSimMediaPlayer}, which plays a source for its length
   * with neither picture nor sound. Robolectric's ShadowVideoView only notes the calls, and threw as
   * ShadowGLSurfaceView did.
   */
  @Implements(android.widget.VideoView.class)
  public static class ShadowSimVideoView extends ShadowSimSurfaceView {}

  @org.robolectric.util.reflector.ForType(SurfaceView.class)
  interface SurfaceViewReflector {
    @org.robolectric.util.reflector.Direct
    void onDetachedFromWindow();

    @org.robolectric.util.reflector.Direct
    void draw(Canvas canvas);

    @org.robolectric.util.reflector.Direct
    void setVisibility(int visibility);

    @org.robolectric.util.reflector.Direct
    void onWindowVisibilityChanged(int visibility);
  }

  /** A test run's holder: Robolectric's, whose getSurface() is null. */
  private final class TestHolder extends FakeSurfaceHolder {
    @Override public Surface getSurface() { return surface; }
  }

  private final class Holder implements SurfaceHolder {
    final Set<Callback> callbacks = new CopyOnWriteArraySet<>();
    private final java.util.concurrent.locks.ReentrantLock locked = new java.util.concurrent.locks.ReentrantLock();
    private Surface drawnInto;

    @Override public void addCallback(Callback callback) {
      if (!callbacks.add(callback)) return;
      // A callback added after the surface exists hears about it later, from the main loop, as from the system: a
      // player that adds its callback and then reads getSurface() (ExoPlayer) must not hear surfaceCreated inside
      // addCallback, or what it does after the read (no valid surface: back to its placeholder) undoes it.
      // By then a traversal may have told it, if it was added before the surface came up ({@link #tell}).
      real.post(() -> {
        if (texture != null && callbacks.contains(callback)) tell(callback);
      });
    }
    @Override public void removeCallback(Callback callback) {
      callbacks.remove(callback);
      if (hidden()) heard.remove(callback);  // hears of the surface again when it is back (forgetRemoved)
    }
    @Override public boolean isCreating() { return false; }
    @Override public void setType(int type) {}
    // A fixed size is the buffers' size, which surfaceChanged reports (CameraX's PreviewView waits for its camera
    // resolution there); the view still shows them scaled to its bounds.
    @Override public void setFixedSize(int w, int h) {
      fixedWidth = w;
      fixedHeight = h;
      real.post(this::resize);
    }
    @Override public void setSizeFromLayout() {
      fixedWidth = fixedHeight = 0;
      real.post(this::resize);
    }
    // The traversal makes the surface, which a view back in its window has no size for yet; this only resizes it.
    private void resize() {
      if (texture != null) update();
    }
    @Override public void setFormat(int f) {
      // As the framework's SurfaceView: OPAQUE becomes RGB_565, "for backward compatibility"; the rest stays as asked.
      int chosen = f == PixelFormat.OPAQUE ? PixelFormat.RGB_565 : f;
      if (chosen == format) return;
      format = chosen;
      real.post(() -> {
        if (texture != null) tell(callbacks.toArray(new Callback[0]));
      });
    }
    @Override public void setKeepScreenOn(boolean screenOn) {}
    @Override public Canvas lockCanvas() { return lock(null, false); }
    @Override public Canvas lockCanvas(Rect dirty) { return lock(dirty, false); }
    @Override public Canvas lockHardwareCanvas() { return lock(null, true); }

    /** One thread at a time from lock to unlock, and null without a surface, as SurfaceView's own holder. */
    private Canvas lock(Rect dirty, boolean hardware) {
      locked.lock();
      Canvas c = null;
      Surface s = surface;
      if (s != null && s.isValid()) {
        try {
          c = hardware ? s.lockHardwareCanvas() : s.lockCanvas(dirty);
        } catch (Exception e) {
          android.util.Log.e("SurfaceHolder", "Exception locking surface", e);
        }
      }
      if (c == null) locked.unlock();
      else drawnInto = s;
      return c;
    }

    @Override public void unlockCanvasAndPost(Canvas canvas) {
      Surface s = drawnInto;
      drawnInto = null;
      try {
        // Released meanwhile (the view left its window): the frame is nobody's.
        if (s != null && s.isValid()) s.unlockCanvasAndPost(canvas);
      } finally {
        locked.unlock();
      }
    }
    @Override public Rect getSurfaceFrame() { return new Rect(0, 0, width, height); }
    @Override public Surface getSurface() { return surface; }
  }
}
