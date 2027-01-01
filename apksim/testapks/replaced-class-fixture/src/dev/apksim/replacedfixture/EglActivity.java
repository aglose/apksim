package dev.apksim.replacedfixture;

import android.app.Activity;
import android.graphics.PixelFormat;
import android.media.Image;
import android.media.ImageReader;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.view.SurfaceHolder;
import android.view.SurfaceView;

/**
 * An app with its own EGL code on a SurfaceView: what it reads back about its config, and which windows' swaps wait for the
 * display: the view's, not one that nobody looks at (an ImageReader's here, as a video encoder's). Run at 10 frames a second.
 */
public class EglActivity extends Activity implements SurfaceHolder.Callback {
  private EGLDisplay display;
  private EGLConfig config;
  private EGLContext context;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    SurfaceView view = new SurfaceView(this);
    view.getHolder().addCallback(this);
    setContentView(view);
  }

  @Override
  public void surfaceCreated(SurfaceHolder holder) {
    new Thread(() -> draw(holder), "fixture-gl").start();
  }

  @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {}
  @Override public void surfaceDestroyed(SurfaceHolder holder) {}

  private void draw(SurfaceHolder holder) {
    display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
    EGL14.eglInitialize(display, new int[1], 0, new int[1], 0);
    int[] asked = {EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_NONE};
    int[] count = {-1};
    EGLConfig[] configs = new EGLConfig[1];
    EGL14.eglChooseConfig(display, asked, 0, configs, 0, 1, count, 0);
    config = configs[0];
    Say.line("config draws into windows " + ((attribute(EGL14.EGL_SURFACE_TYPE) & EGL14.EGL_WINDOW_BIT) != 0)
        + ", with ES 2 " + ((attribute(EGL14.EGL_RENDERABLE_TYPE) & EGL14.EGL_OPENGL_ES2_BIT) != 0)
        + ", has an id " + (attribute(EGL14.EGL_CONFIG_ID) > 0) + ", its sizes add up "
        + (attribute(EGL14.EGL_BUFFER_SIZE) == attribute(EGL14.EGL_RED_SIZE) + attribute(EGL14.EGL_GREEN_SIZE)
            + attribute(EGL14.EGL_BLUE_SIZE) + attribute(EGL14.EGL_ALPHA_SIZE)));
    boolean none = EGL14.eglChooseConfig(display, asked, 0, new EGLConfig[0], 0, 0, count, 0);
    Say.line("room for no config: " + none + ", " + count[0]);
    context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT,
        new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE}, 0);
    HandlerThread consumer = new HandlerThread("fixture-consumer");
    consumer.start();
    ImageReader reader = ImageReader.newInstance(64, 64, PixelFormat.RGBA_8888, 2);
    reader.setOnImageAvailableListener(r -> {
      Image image = r.acquireLatestImage();
      if (image != null) image.close();
    }, new Handler(consumer.getLooper()));
    // Ten frames are a second at 10 frames a second.
    Say.line("ten frames for nobody take most of a second " + (tenFrames(reader.getSurface()) >= 600));
    Say.line("ten frames for a view's Surface take most of a second " + (tenFrames(holder.getSurface()) >= 600));
    Say.line("ten frames for its SurfaceHolder take most of a second " + (tenFrames(holder) >= 600));
    EGL14.eglDestroyContext(display, context);
    reader.close();
    consumer.quit();
    runOnUiThread(this::finishAndRemoveTask);
  }

  private int attribute(int name) {
    int[] value = {-1};
    return EGL14.eglGetConfigAttrib(display, config, name, value, 0) ? value[0] : -1;
  }

  /** Milliseconds (real time: an instance's SystemClock moves with its main loop) that ten swaps of a new window surface take. */
  private long tenFrames(Object window) {
    EGLSurface surface = EGL14.eglCreateWindowSurface(display, config, window, new int[] {EGL14.EGL_NONE}, 0);
    EGL14.eglMakeCurrent(display, surface, surface, context);
    long start = System.nanoTime();
    for (int i = 0; i < 10; i++) EGL14.eglSwapBuffers(display, surface);
    long ms = (System.nanoTime() - start) / 1_000_000;
    EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
    EGL14.eglDestroySurface(display, surface);
    return ms;
  }
}
