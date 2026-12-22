package dev.apksim;

import android.graphics.Bitmap;
import android.graphics.PixelFormat;
import android.graphics.SurfaceTexture;
import android.view.Surface;
import android.view.SurfaceView;
import android.view.TextureView;
import android.view.View;
import dev.apksim.video.EglWindow;
import dev.apksim.video.ShadowSimSurface;
import dev.apksim.video.ShadowSimSurfaceTexture;
import dev.apksim.video.ShadowSimSurfaceView;
import dev.apksim.video.VideoSurfaces;
import java.nio.ByteBuffer;
import java.nio.file.Path;

/**
 * The Java side of native code's windows (native/nativegl.c: libandroid's ANativeWindow_* and the window surfaces of
 * its EGL): which view shows a Surface, how large its buffers are, and the frames native code posts to it, which go to
 * {@link VideoSurfaces} as a decoded video frame does and are drawn by the view with the rest of the window. Only
 * called from native code, on whatever thread it draws on.
 */
final class NativeWindows {
  private NativeWindows() {}

  /**
   * The folder of the GLES library native EGL binds to, or null when there is none (its names are then missing imports);
   * "" with {@code --gles off}.
   */
  static String glesDir() {
    if ("false".equals(System.getProperty("apksim.gles"))) return "";
    Path d = dev.apksim.gl.Gl.libraryDir();
    return d == null ? null : d.toString();
  }

  /** Whether a Bitmap's bytes run B, G, R, A here: the order frames are posted in. */
  static boolean bgra() {
    return NativeBitmaps.bgra();
  }

  /** One ANativeWindow: a Surface, and the pictures its frames are copied into. */
  static final class Window {
    final Surface surface;
    /** What the Surface was made from; null for a Surface of another kind (an ImageReader's), whose frames go nowhere. */
    final SurfaceTexture texture;
    // One being filled, the one the view shows, and the last two it recorded (VideoSurfaces).
    private final Bitmap[] pool = new Bitmap[4];
    private int next;

    Window(Surface surface, SurfaceTexture texture) {
      this.surface = surface;
      this.texture = texture;
    }
  }

  /** A window for [surface], or null for one that is released or null (ANativeWindow_fromSurface's NULL). */
  static Object open(Surface surface) {
    if (surface == null || !surface.isValid()) return null;
    SurfaceTexture texture = ShadowSimSurface.textureOf(surface);
    if (texture == null) texture = VideoSurfaces.textureOf(surface);
    return new Window(surface, texture);
  }

  static Surface surface(Object window) {
    return ((Window) window).surface;
  }

  /**
   * The size of the window's buffers, width in the high half: what the app fixed (SurfaceHolder.setFixedSize,
   * SurfaceTexture.setDefaultBufferSize), else the size of the view showing it; 1x1 for a Surface with neither, as a
   * SurfaceTexture's default.
   */
  static long size(Object window) {
    SurfaceTexture t = ((Window) window).texture;
    int[] size = t == null ? null : VideoSurfaces.bufferSize(t);
    if (size == null) {
      View view = t == null ? null : VideoSurfaces.viewOf(t);
      if (view != null && view.getWidth() > 0 && view.getHeight() > 0) size = new int[] {view.getWidth(), view.getHeight()};
    }
    if (size == null) size = ShadowSimSurfaceTexture.defaultSize(t);
    if (size == null) size = new int[] {1, 1};
    return (long) size[0] << 32 | size[1];
  }

  /**
   * The WINDOW_FORMAT_* of the window's buffers when native code sets none: a SurfaceView's is what its holder was given
   * (RGB_565 for one that was given none or OPAQUE), a TextureView's RGBA_8888.
   */
  static int format(Object window) {
    Window w = (Window) window;
    View view = w.texture == null ? null : VideoSurfaces.viewOf(w.texture);
    int format = view instanceof SurfaceView ? ShadowSimSurfaceView.format((SurfaceView) view) : PixelFormat.TRANSLUCENT;
    if (format == PixelFormat.RGB_565) return 4;
    return PixelFormat.formatHasAlpha(format) ? 1 : 2;
  }

  private static boolean opaque(Window w) {
    View view = w.texture == null ? null : VideoSurfaces.viewOf(w.texture);
    return view instanceof SurfaceView && !ShadowSimSurfaceView.translucent((SurfaceView) view);
  }

  /**
   * Whether the view covers what is behind it whatever alpha the pixels have, as a TextureView does unless setOpaque(false).
   * Native code then hands over opaque pixels: Bitmap.setHasAlpha alone leaves their alpha for whoever copies them.
   */
  static boolean covers(Object window) {
    Window w = (Window) window;
    View view = w.texture == null ? null : VideoSurfaces.viewOf(w.texture);
    return view instanceof TextureView ? ((TextureView) view).isOpaque() : opaque(w);
  }

  /**
   * A frame of [width] x [height] pixels in a Bitmap's byte order, top row first: shown by the view of the window's
   * Surface. Returns the display's frame time in nanoseconds, which eglSwapBuffers waits out before the next frame, or
   * 0 when nothing shows the frames or in a test run (which draws as fast as it can).
   */
  static long post(Object window, ByteBuffer pixels, int width, int height) {
    Window w = (Window) window;
    SurfaceTexture t = w.texture;
    View view = t == null ? null : VideoSurfaces.viewOf(t);
    if (view == null || width <= 0 || height <= 0) return 0;
    Bitmap b;
    synchronized (w) {
      int slot = VideoSurfaces.spare(w.pool, w.next, width, height);
      b = w.pool[slot];
      w.next = (slot + 1) % w.pool.length;
      boolean alpha = !covers(w);
      if (b.hasAlpha() != alpha) b.setHasAlpha(alpha);
      pixels.position(0);
      b.copyPixelsFromBuffer(pixels);
    }
    VideoSurfaces.publish(t, b);
    return System.getProperty("apksim.instrument") != null ? 0 : 1_000_000_000L / Features.maxFps();
  }

  /** Java's window surfaces on [display], before native code's eglTerminate, for {@link #displayEnded}. */
  static Object javaWindows(long display) {
    return EglWindow.on(display);
  }

  /** That eglTerminate was the display's last: Java's [windows] ended with it. */
  @SuppressWarnings("unchecked")
  static void displayEnded(Object windows) {
    EglWindow.closeAll((java.util.List<EglWindow>) windows);
  }

  /**
   * The window's last reference is gone: its pictures' pixels are freed now (HotSpot does not count them towards a
   * collection), but for those its view still reads. The last one stays on screen, as on a device.
   */
  static void close(Object window) {
    Window w = (Window) window;
    synchronized (w) {
      for (int i = 0; i < w.pool.length; i++) {
        if (w.pool[i] != null) VideoSurfaces.retire(w.pool[i]);
        w.pool[i] = null;
      }
    }
  }
}
