package dev.apksim.glframefixture;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.SurfaceTexture;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES20;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.view.TextureView;
import android.view.View;
import android.widget.FrameLayout;

/**
 * A TextureView that a thread of its own draws with EGL, a frame at a time: frame K is one colour ({@link #colour}), so a
 * screenshot says which frame the view shows. scripts/kept-frame-check.py drives it with glframefixture://go?do=STEP&n=N
 * and reads "glframefixture: shown STEP frame=K at=LEFT,TOP,WIDTH,HEIGHT" (the last frame swapped, the view on the screen).
 *
 * <p>Steps: draw (N frames), run and stop (a frame every 14 ms or so), frame (which one is it), resize (the view's other
 * size), preserved (EGL_BUFFER_PRESERVED: from then on a frame paints one quarter of the window, K % 4, over the last),
 * bitmap (read the view), burst (read immediately after each set of five swaps), transparent (swap with an RGB draw target),
 * shared-direct (a separate read surface between kept frames in two sharing contexts),
 * recreate (race getBitmap with close, then reopen in the same context), switch-context (swap from a second context),
 * replace-context (keep the surface and draw in an unshared context),
 * close (the surface), close-context (the context, then the surface), open, es1, es2, es3 (a new context and surface).
 */
public class MainActivity extends Activity implements TextureView.SurfaceTextureListener {
  private static final int EGL_OPENGL_ES3_BIT = 0x40;
  private TextureView view;
  private Handler gl;
  private float dp;
  private boolean small;
  private SurfaceTexture texture;
  private EGLDisplay display;
  private EGLConfig config;
  private EGLContext context;  // null: none
  private EGLSurface surface;
  private int version = 2;
  private boolean preserved;
  private boolean running;
  private volatile int frame;

  /** Frame K's colour: 256 in a row are all different in each channel. */
  static int[] colour(int k) {
    return new int[] {k * 47 + 13 & 255, k * 89 + 7 & 255, k * 151 + 3 & 255};
  }

  @Override
  protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    dp = getResources().getDisplayMetrics().density;
    HandlerThread thread = new HandlerThread("glframe");
    thread.start();
    gl = new Handler(thread.getLooper());
    FrameLayout root = new FrameLayout(this);
    root.setBackgroundColor(0xFFFFFFFF);
    view = new TextureView(this);
    view.setSurfaceTextureListener(this);
    root.addView(view, place());
    setContentView(root);
  }

  private FrameLayout.LayoutParams place() {
    FrameLayout.LayoutParams p = new FrameLayout.LayoutParams((int) ((small ? 120 : 200) * dp), (int) ((small ? 160 : 200) * dp));
    p.leftMargin = (int) (40 * dp);
    p.topMargin = (int) (120 * dp);
    return p;
  }

  @Override
  protected void onNewIntent(Intent intent) {
    super.onNewIntent(intent);
    step(intent);
  }

  private void step(Intent intent) {
    if (intent.getData() == null) return;
    String what = intent.getData().getQueryParameter("do");
    String n = intent.getData().getQueryParameter("n");
    int count = n == null ? 1 : Integer.parseInt(n);
    if (what.equals("transparent")) view.setOpaque(false);
    if (what.equals("bitmap")) {
      Bitmap b = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888);
      view.getBitmap(b);
      System.out.println("glframefixture: bitmap=" + (b.getPixel(0, 0) & 0xffffff));
      b.recycle();
      shown(what);
      return;
    }
    if (what.equals("resize")) {
      small = !small;
      view.setLayoutParams(place());
      view.post(() -> shown(what));
      return;
    }
    if (what.equals("hide") || what.equals("show")) {
      view.setVisibility(what.equals("hide") ? View.INVISIBLE : View.VISIBLE);
      view.post(() -> shown(what));
      return;
    }
    gl.post(() -> {
      switch (what) {
        case "draw" -> {
          for (int i = 0; i < count; i++) {
            draw();
            pause(12);
          }
        }
        case "run" -> {
          running = true;
          gl.post(this::next);
        }
        case "stop" -> running = false;
        case "frame" -> { }
        case "preserved" -> {
          EGL14.eglSurfaceAttrib(display, surface, EGL14.EGL_SWAP_BEHAVIOR, EGL14.EGL_BUFFER_PRESERVED);
          preserved = true;
        }
        case "transparent" -> {
          // First ES 3 swap. A different, RGB-only draw target must not hide the window's alpha.
          GLES20.glClearColor(0, 0, 0, 0);
          GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
          int target = 0x8CA9;  // GL_DRAW_FRAMEBUFFER
          int[] fbo = new int[1], rgb = new int[1], bound = new int[1];
          GLES20.glGenFramebuffers(1, fbo, 0);
          GLES20.glBindFramebuffer(target, fbo[0]);
          GLES20.glGenRenderbuffers(1, rgb, 0);
          GLES20.glBindRenderbuffer(GLES20.GL_RENDERBUFFER, rgb[0]);
          GLES20.glRenderbufferStorage(GLES20.GL_RENDERBUFFER, GLES20.GL_RGB565, 4, 4);
          GLES20.glFramebufferRenderbuffer(target, GLES20.GL_COLOR_ATTACHMENT0, GLES20.GL_RENDERBUFFER, rgb[0]);
          if (GLES20.glCheckFramebufferStatus(target) != GLES20.GL_FRAMEBUFFER_COMPLETE) throw new IllegalStateException("RGB target");
          EGL14.eglSwapBuffers(display, surface);
          GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, bound, 0);
          if (bound[0] != fbo[0] || GLES20.glGetError() != 0) throw new IllegalStateException("draw framebuffer changed");
          GLES20.glBindFramebuffer(target, 0);
          GLES20.glDeleteFramebuffers(1, fbo, 0);
          GLES20.glDeleteRenderbuffers(1, rgb, 0);
        }
        case "burst" -> {
          for (int i = 0; i < count; i++) {
            java.util.concurrent.CountDownLatch done = new java.util.concurrent.CountDownLatch(1);
            for (int j = 0; j < 5; j++) draw();
            // No delay for shown() or another intent. No further swap can rescue a stale read.
            view.post(() -> {
              checkBitmap(frame, null);
              done.countDown();
            });
            await(done);
          }
        }
        case "recreate" -> {
          int leaked = 0;
          for (int i = 0; i < count; i++) {
            draw();
            draw();  // an unread frame even on a new surface
            int expected = frame;
            int name = keptTexture();
            java.util.concurrent.CountDownLatch started = new java.util.concurrent.CountDownLatch(1);
            java.util.concurrent.CountDownLatch done = new java.util.concurrent.CountDownLatch(1);
            view.post(() -> {
              checkBitmap(expected, started);
              done.countDown();
            });
            await(started);
            close(false);
            await(done);
            open();
            if (GLES20.glIsTexture(name)) leaked++;
          }
          System.out.println("glframefixture: leaked=" + leaked);
        }
        case "shared-direct" -> {
          EGLContext other = EGL14.eglCreateContext(display, config, context,
              new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, version, EGL14.EGL_NONE}, 0);
          EGLSurface read = EGL14.eglCreatePbufferSurface(display, config,
              new int[] {EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE}, 0);
          try {
            draw();  // A leaves a copy in flight on the already proven texture.
            if (!EGL14.eglMakeCurrent(display, surface, read, other)) throw new IllegalStateException("separate read surface");
            draw();  // B reads directly. The texture still holds A's copy.
            if (!read.equals(EGL14.eglGetCurrentSurface(EGL14.EGL_READ))) throw new IllegalStateException("read surface changed");
            if (!EGL14.eglMakeCurrent(display, surface, surface, other)) throw new IllegalStateException("shared context");
            draw();  // B must wait for A before overwriting the shared texture.
          } finally {
            if (!EGL14.eglMakeCurrent(display, surface, surface, context)) throw new IllegalStateException("restore context");
            EGL14.eglDestroySurface(display, read);
            EGL14.eglDestroyContext(display, other);
          }
        }
        case "switch-context" -> {
          // Keep both share groups alive so the original can tell us whether the reader deleted its texture.
          draw();
          int name = keptTexture();
          EGLContext other = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT,
              new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, version, EGL14.EGL_NONE}, 0);
          if (!EGL14.eglMakeCurrent(display, surface, surface, other)) throw new IllegalStateException("switch context");
          draw();
          if (!EGL14.eglMakeCurrent(display, surface, surface, context)) throw new IllegalStateException("restore context");
          System.out.println("glframefixture: oldTexture=" + GLES20.glIsTexture(name));
          EGL14.eglDestroyContext(display, other);
        }
        case "replace-context" -> {
          // Leave the window alive. EGL can give the new, unshared context the very same handle.
          EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
          EGL14.eglDestroyContext(display, context);
          context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT,
              new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, version, EGL14.EGL_NONE}, 0);
          if (!EGL14.eglMakeCurrent(display, surface, surface, context)) throw new IllegalStateException("replace context");
          GLES20.glEnable(-1);  // the app's GL_INVALID_ENUM must survive the swap
          draw();
          System.out.println("glframefixture: error=" + GLES20.glGetError());
        }
        case "close" -> close(false);
        case "close-context" -> close(true);
        case "open" -> open();
        case "es1", "es2", "es3" -> {
          close(true);
          version = what.charAt(2) - '0';
          open();
        }
        default -> throw new IllegalArgumentException(what);
      }
      shown(what);
    });
  }

  private void shown(String what) {
    int k = frame;
    view.postDelayed(() -> {
      int[] at = new int[2];
      view.getLocationOnScreen(at);
      System.out.println("glframefixture: shown " + what + " frame=" + k + " at=" + at[0] + "," + at[1] + "," + view.getWidth() + "," + view.getHeight());
    }, 100);
  }

  private void checkBitmap(int expected, java.util.concurrent.CountDownLatch started) {
    Bitmap b = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888);
    if (started != null) started.countDown();
    view.getBitmap(b);
    int[] c = colour(expected);
    if ((b.getPixel(0, 0) & 0xffffff) != (c[0] << 16 | c[1] << 8 | c[2])) throw new IllegalStateException("stale bitmap at " + expected);
    b.recycle();
  }

  private static void await(java.util.concurrent.CountDownLatch latch) {
    try {
      if (!latch.await(5, java.util.concurrent.TimeUnit.SECONDS)) throw new IllegalStateException("bitmap timeout");
    } catch (InterruptedException e) {
      throw new IllegalStateException(e);
    }
  }

  // The fixture creates no textures of its own. Probe the reserved names EglWindow has issued in this run.
  private static int keptTexture() {
    for (int i = 64; i > 0; i--) {
      int name = 0x7A5B0000 + i;
      if (GLES20.glIsTexture(name)) return name;
    }
    throw new IllegalStateException("no kept texture");
  }

  private void next() {
    if (!running) return;
    draw();
    pause(14);  // real time: a delayed message waits for the app's clock, which moves with the main thread's turns
    gl.post(this::next);
  }

  private static void pause(long ms) {
    try {
      Thread.sleep(ms);
    } catch (InterruptedException e) {
      throw new IllegalStateException(e);
    }
  }

  // ---------------------------------------------------------------- the GL thread

  private void open() {
    if (texture == null) return;
    display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
    EGL14.eglInitialize(display, new int[2], 0, new int[2], 1);
    int type = version == 1 ? 1 : version == 2 ? EGL14.EGL_OPENGL_ES2_BIT : EGL_OPENGL_ES3_BIT;
    EGLConfig[] configs = new EGLConfig[1];
    int[] found = new int[1];
    EGL14.eglChooseConfig(display, new int[] {EGL14.EGL_RENDERABLE_TYPE, type, EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8,
        EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8, EGL14.EGL_NONE}, 0, configs, 0, 1, found, 0);
    if (found[0] == 0) throw new IllegalStateException("no config for OpenGL ES " + version);
    config = configs[0];
    if (context == null) {
      context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT, new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, version, EGL14.EGL_NONE}, 0);
    }
    surface = EGL14.eglCreateWindowSurface(display, config, texture, new int[] {EGL14.EGL_NONE}, 0);
    if (!EGL14.eglMakeCurrent(display, surface, surface, context)) {
      throw new IllegalStateException("EGL error " + Integer.toHexString(EGL14.eglGetError()));
    }
    preserved = false;
  }

  private void close(boolean contextFirst) {
    if (surface == null) return;
    EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
    if (contextFirst) {
      EGL14.eglDestroyContext(display, context);
      context = null;
    }
    EGL14.eglDestroySurface(display, surface);
    surface = null;
  }

  private void draw() {
    if (surface == null) return;
    int k = frame + 1;
    int[] c = colour(k);
    int[] size = new int[2];
    EGL14.eglQuerySurface(display, surface, EGL14.EGL_WIDTH, size, 0);
    EGL14.eglQuerySurface(display, surface, EGL14.EGL_HEIGHT, size, 1);
    GLES20.glViewport(0, 0, size[0], size[1]);
    if (preserved) {
      GLES20.glEnable(GLES20.GL_SCISSOR_TEST);
      GLES20.glScissor((k & 1) * size[0] / 2, (k >> 1 & 1) * size[1] / 2, size[0] / 2, size[1] / 2);
    } else {
      GLES20.glDisable(GLES20.GL_SCISSOR_TEST);
    }
    GLES20.glClearColor(c[0] / 255f, c[1] / 255f, c[2] / 255f, 1);
    GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
    EGL14.eglSwapBuffers(display, surface);
    frame = k;
  }

  // ---------------------------------------------------------------- the view's texture

  @Override
  public void onSurfaceTextureAvailable(SurfaceTexture texture, int width, int height) {
    gl.post(() -> {
      this.texture = texture;
      open();
      System.out.println("glframefixture: ready");
    });
  }

  @Override
  public void onSurfaceTextureSizeChanged(SurfaceTexture texture, int width, int height) { }

  @Override
  public boolean onSurfaceTextureDestroyed(SurfaceTexture texture) {
    gl.post(() -> {
      running = false;
      close(true);
      this.texture = null;
    });
    return true;
  }

  @Override
  public void onSurfaceTextureUpdated(SurfaceTexture texture) { }
}
