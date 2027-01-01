package dev.apksim.replacedfixture;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.SurfaceTexture;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES20;
import android.view.TextureView;

/** A TextureView with a thread that draws into it with EGL all the time, each frame in a colour that says its number. */
final class RenderLoop implements TextureView.SurfaceTextureListener {
  final TextureView view;
  /** Frames swapped so far. */
  volatile int drawn;
  volatile String version;
  /** How often the view's listener heard of one, and the frame the view showed then. */
  int heard;
  int shown;
  private volatile int last = Integer.MAX_VALUE;
  private volatile boolean ended;

  RenderLoop(Context context) {
    view = new TextureView(context);
    view.setSurfaceTextureListener(this);
  }

  @Override public void onSurfaceTextureAvailable(SurfaceTexture texture, int width, int height) {
    new Thread(() -> draw(texture), "fixture-render-loop").start();
  }
  @Override public void onSurfaceTextureSizeChanged(SurfaceTexture texture, int width, int height) {}
  @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture texture) { return true; }
  @Override public void onSurfaceTextureUpdated(SurfaceTexture texture) {
    heard++;
    shown = frame();
    try {
      Thread.sleep(4);  // an app's own work for a frame, longer than a small one takes to draw
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
  }

  private void draw(SurfaceTexture texture) {
    EGLDisplay display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
    EGL14.eglInitialize(display, new int[1], 0, new int[1], 0);
    EGLConfig[] configs = new EGLConfig[1];
    EGL14.eglChooseConfig(display, new int[] {EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8,
        EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_NONE}, 0, configs, 0, 1, new int[1], 0);
    EGLContext context = EGL14.eglCreateContext(display, configs[0], EGL14.EGL_NO_CONTEXT,
        new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE}, 0);
    EGLSurface surface = EGL14.eglCreateWindowSurface(display, configs[0], texture, new int[] {EGL14.EGL_NONE}, 0);
    EGL14.eglMakeCurrent(display, surface, surface, context);
    version = String.valueOf(GLES20.glGetString(GLES20.GL_VERSION));
    while (drawn < last) {
      int next = drawn + 1;
      GLES20.glClearColor((next >> 8 & 0xff) / 255f, (next & 0xff) / 255f, 0f, 1f);
      GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
      EGL14.eglSwapBuffers(display, surface);
      drawn = next;
    }
    EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
    EGL14.eglDestroySurface(display, surface);
    EGL14.eglDestroyContext(display, context);
    ended = true;
  }

  /** Waits for [frames] more, with the main thread busy meanwhile: a sleep or a latch would run its queue. */
  void await(int frames) {
    for (int until = drawn + frames; drawn < until && !ended && !Thread.currentThread().isInterrupted(); ) Thread.yield();
  }

  /** The thread ends after [frames] more. */
  void endAfter(int frames) {
    last = drawn + frames;
  }

  boolean drawing() {
    return drawn < last && !ended;
  }

  void stop() {
    last = 0;
    while (!ended && !Thread.currentThread().isInterrupted()) Thread.yield();
  }

  /** The number of the frame the view shows. */
  int frame() {
    Bitmap picture = view.getBitmap();
    int c = picture.getPixel(picture.getWidth() / 2, picture.getHeight() / 2);
    return Color.red(c) << 8 | Color.green(c);
  }
}
