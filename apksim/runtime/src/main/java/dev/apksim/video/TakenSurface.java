package dev.apksim.video;

import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.SurfaceTexture;
import android.view.Surface;
import android.view.View;
import android.view.ViewRootImpl;
import dev.apksim.ShadowSimViewRootImpl;
import org.robolectric.util.ReflectionHelpers;

/**
 * The surface of a window whose app draws it itself (Window.takeSurface: every NativeActivity, issue 1144). On a device
 * such a window's views are laid out but never drawn, and the app has the window's own surface. Here a window has none, so
 * ViewRootImpl's Surface is named after a SurfaceTexture registered with {@link VideoSurfaces}, as a SurfaceView's is
 * ({@link ShadowSimSurfaceView}), and the window shows the latest picture published under that name in place of its views.
 *
 * <p>{@link ShadowSimViewRootImpl} makes and ends it where the window manager and the compositor would, in a relayout and
 * in ViewRootImpl.destroySurface. Everything else is the framework's: with a valid surface ViewRootImpl itself calls the
 * app's SurfaceHolder.Callback2, so the callbacks come on the window's thread and in a device's order.
 */
public final class TakenSurface {
  private final Paint filter = new Paint(Paint.FILTER_BITMAP_FLAG);

  private final ViewRootImpl window;
  private SurfaceTexture texture;  // null: there is no surface
  private volatile int format;  // Native render threads query it between relayouts.
  private boolean drawn;

  public TakenSurface(ViewRootImpl window) {
    this.window = window;
  }

  /** The surface of the window [root] is the root view of, or null when the app did not take it. Window thread. */
  public static TakenSurface of(View root) {
    ViewRootImpl window = root == null ? null : root.getViewRootImpl();
    return window == null || window.getView() != root ? null : ShadowSimViewRootImpl.takenSurface(window);
  }

  /** The window has a surface of this size from now on: ViewRootImpl's own Surface, which stays one object. */
  public void update(int width, int height) {
    format = window.mWindowAttributes.format;
    if (texture == null) {
      texture = ShadowSimSurfaceTexture.windowTexture();
      VideoSurfaces.attach(texture, window.getView(), this);
      // The name first: it says whose surface this is (VideoSurfaces.textureOf) as soon as the handle makes it valid.
      ReflectionHelpers.setField(Surface.class, window.mSurface, "mName", texture.toString());
      window.mSurface.transferFrom(new Surface(texture));
    }
    VideoSurfaces.bufferSize(texture, width, height);
  }

  /**
   * The window has no surface any more. Native code may still hold its ANativeWindow and draw: there is nothing at its other
   * end, and the window's next surface is another one.
   */
  public void release() {
    if (texture == null) return;
    window.mSurface.release();
    VideoSurfaces.detach(texture);
    texture.release();
    texture = null;
  }

  /** The PixelFormat the window was given (Window.setFormat), as the window manager has it. Any thread. */
  public int format() {
    return format;
  }

  /** Whether the window's buffers have no alpha: PixelFormat.OPAQUE too, which a device takes as RGBX_8888. */
  public boolean opaque() {
    return !PixelFormat.formatHasAlpha(format());
  }

  /** Draws the window: the app's latest picture, black before the first when nothing shows through. */
  public void draw(Canvas canvas) {
    View root = window.getView();
    drawn = false;
    VideoSurfaces.withPicture(texture, canvas, picture -> {
      drawn = true;
      canvas.drawBitmap(picture, null, new Rect(0, 0, root.getWidth(), root.getHeight()), filter);
    });
    if (!drawn && opaque()) canvas.drawColor(Color.BLACK);
  }
}
