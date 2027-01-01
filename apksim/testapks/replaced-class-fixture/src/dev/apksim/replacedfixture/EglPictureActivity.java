package dev.apksim.replacedfixture;

import android.app.Activity;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.SurfaceTexture;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES20;
import android.opengl.GLES30;
import android.os.Bundle;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.TextureView;
import android.view.View;
import android.widget.FrameLayout;
import java.nio.ByteBuffer;
import java.util.Arrays;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import javax.microedition.khronos.egl.EGL10;

/**
 * What an app draws with EGL into a view's surface is what the view shows (issue 900): the rows the right way up, at the view's
 * size before and after a resize, with the alpha the view asks for, from the window and not from a framebuffer of the app's,
 * and with the app's GL state as it was. On a real GLES only (--gles on).
 */
public class EglPictureActivity extends Activity implements TextureView.SurfaceTextureListener {
  private static final int SIZE = 200;
  private static final int[] CORNERS = {Color.RED, Color.GREEN, Color.BLUE, Color.YELLOW};  // from the top left, by rows

  private final Semaphore available = new Semaphore(0);
  private final Semaphore resized = new Semaphore(0);
  private final Semaphore updated = new Semaphore(0);
  private FrameLayout root;
  private volatile TextureView view;
  private volatile SurfaceTexture texture;
  private EGLDisplay display;
  private EGLConfig config;
  private EGLContext context;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    root = new FrameLayout(this);
    setContentView(root);
    Thread t = new Thread(() -> {
      try {
        run();
      } catch (Exception e) {
        Say.line("failed: " + e);
      }
      runOnUiThread(this::finishAndRemoveTask);
    }, "fixture-gl");
    t.start();
  }

  @Override public void onSurfaceTextureAvailable(SurfaceTexture t, int width, int height) {
    texture = t;
    available.release();
  }
  @Override public void onSurfaceTextureSizeChanged(SurfaceTexture t, int width, int height) { resized.release(); }
  @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture t) { return true; }
  @Override public void onSurfaceTextureUpdated(SurfaceTexture t) { updated.release(); }

  private void run() throws Exception {
    display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
    EGL14.eglInitialize(display, new int[1], 0, new int[1], 0);
    EGLConfig[] configs = new EGLConfig[1];
    EGL14.eglChooseConfig(display, new int[] {EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
        EGL14.EGL_RENDERABLE_TYPE, 0x0040 /* EGL_OPENGL_ES3_BIT_KHR */, EGL14.EGL_NONE}, 0, configs, 0, 1, new int[1], 0);
    config = configs[0];
    context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT, new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE}, 0);

    newTextureView();
    Surface window = new Surface(texture);
    EGLSurface surface = open(window);
    android.util.Log.i("replacedversion", String.valueOf(GLES20.glGetString(GLES20.GL_VERSION)));
    int[] viewport = new int[4];
    GLES20.glGetIntegerv(GLES20.GL_VIEWPORT, viewport, 0);
    Say.line("before it is drawn into the window has the view's size " + size(surface, SIZE, SIZE)
        + ", and the context's viewport " + Arrays.equals(viewport, new int[] {0, 0, SIZE, SIZE}));

    corners(SIZE, SIZE);
    swap(surface);
    Say.line("TextureView shows its corners " + cornersIn(picture()));

    onUi(() -> view.setLayoutParams(new FrameLayout.LayoutParams(SIZE / 2 + 1, SIZE * 2)));
    await(resized);
    swap(surface);  // the buffer that was already out; the next has the view's new size
    Say.line("the window has the view's new size " + size(surface, SIZE / 2 + 1, SIZE * 2)
        + ", is still current " + surface.equals(EGL14.eglGetCurrentSurface(EGL14.EGL_DRAW)));
    corners(SIZE / 2 + 1, SIZE * 2);
    swap(surface);
    Say.line("the resized view shows its corners " + cornersIn(picture()));

    GLES20.glClearColor(0.4f, 0f, 0f, 0.5f);
    GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
    swap(surface);
    Say.line("an opaque view leaves out alpha " + is(picture(), 0xff660000));
    onUi(() -> view.setOpaque(false));
    swap(surface);
    Say.line("a translucent view has premultiplied alpha " + is(picture(), 0x80cc0000));

    Say.line("GL state after a swap is the app's " + stateKept(surface) + ", the picture is the window's " + is(picture(), Color.GREEN));

    EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
    EGL14.eglDestroySurface(display, surface);
    Say.line("the last picture outlives its window " + is(picture(), Color.GREEN));
    surface = open(window);
    clear(Color.BLUE);
    swap(surface);
    Say.line("a second window of the surface shows " + is(picture(), Color.BLUE));

    newTextureView();
    clear(Color.RED);
    EGL14.eglSwapBuffers(display, surface);  // for a view that is gone
    EGLSurface other = open(new Surface(texture));
    clear(Color.GREEN);
    swap(other);
    Say.line("the next view shows its own window's " + is(picture(), Color.GREEN));
    EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
    EGL14.eglDestroySurface(display, surface);
    EGL14.eglDestroySurface(display, other);
    EGL14.eglDestroyContext(display, context);

    egl10();
    context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT, new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE}, 0);
    surfaceView(PixelFormat.OPAQUE, 0xff660000);
    surfaceView(PixelFormat.TRANSLUCENT, 0x80cc0000);
    EGL14.eglDestroyContext(display, context);
  }

  /** The legacy API on the SurfaceTexture itself, as older GL views do. */
  private void egl10() throws Exception {
    newTextureView();
    EGL10 egl = (EGL10) javax.microedition.khronos.egl.EGLContext.getEGL();
    javax.microedition.khronos.egl.EGLDisplay d = egl.eglGetDisplay(EGL10.EGL_DEFAULT_DISPLAY);
    egl.eglInitialize(d, new int[2]);
    javax.microedition.khronos.egl.EGLConfig[] configs = new javax.microedition.khronos.egl.EGLConfig[1];
    egl.eglChooseConfig(d, new int[] {EGL10.EGL_RED_SIZE, 8, EGL10.EGL_GREEN_SIZE, 8, EGL10.EGL_BLUE_SIZE, 8, 0x3040, 4, EGL10.EGL_NONE},
        configs, 1, new int[1]);
    javax.microedition.khronos.egl.EGLContext c = egl.eglCreateContext(d, configs[0], EGL10.EGL_NO_CONTEXT, new int[] {0x3098, 2, EGL10.EGL_NONE});
    javax.microedition.khronos.egl.EGLSurface s = egl.eglCreateWindowSurface(d, configs[0], texture, null);
    egl.eglMakeCurrent(d, s, s, c);
    corners(SIZE, SIZE);
    updated.drainPermits();
    egl.eglSwapBuffers(d, s);
    await(updated);
    Say.line("EGL10 on a SurfaceTexture shows its corners " + cornersIn(picture()));
    egl.eglMakeCurrent(d, EGL10.EGL_NO_SURFACE, EGL10.EGL_NO_SURFACE, EGL10.EGL_NO_CONTEXT);
    egl.eglDestroySurface(d, s);
    egl.eglDestroyContext(d, c);
  }

  private void surfaceView(int format, int expected) throws Exception {
    Semaphore changed = new Semaphore(0);
    SurfaceView[] made = new SurfaceView[1];
    onUi(() -> {
      made[0] = new SurfaceView(this);
      made[0].getHolder().setFormat(format);
      made[0].getHolder().addCallback(new SurfaceHolder.Callback() {
        @Override public void surfaceCreated(SurfaceHolder holder) {}
        @Override public void surfaceChanged(SurfaceHolder holder, int f, int width, int height) { changed.release(); }
        @Override public void surfaceDestroyed(SurfaceHolder holder) {}
      });
      root.removeAllViews();
      root.addView(made[0], new FrameLayout.LayoutParams(SIZE, SIZE));
    });
    await(changed);
    EGLSurface surface = open(made[0].getHolder());
    corners(SIZE, SIZE);
    EGL14.eglSwapBuffers(display, surface);
    boolean corners = cornersIn(drawn(made[0]));
    GLES20.glClearColor(0.4f, 0f, 0f, 0.5f);
    GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
    EGL14.eglSwapBuffers(display, surface);
    boolean alpha = is(drawn(made[0]), expected);
    onUi(() -> made[0].setLayoutParams(new FrameLayout.LayoutParams(SIZE / 2 + 1, SIZE * 2)));
    await(changed);
    boolean resized = follows(surface, made[0], SIZE / 2 + 1, SIZE * 2);
    onUi(() -> made[0].getHolder().setFixedSize(SIZE * 2, SIZE));
    await(changed);
    Say.line((format == PixelFormat.OPAQUE ? "an opaque" : "a translucent") + " SurfaceView shows its corners " + corners + ", its alpha " + alpha
        + ", resized " + resized + ", at a fixed size " + follows(surface, made[0], SIZE * 2, SIZE));
    EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
    EGL14.eglDestroySurface(display, surface);
  }

  /** Whether the window has the size surfaceChanged told of once the buffer that was already out is swapped, and [v] shows it. */
  private boolean follows(EGLSurface surface, SurfaceView v, int width, int height) throws Exception {
    EGL14.eglSwapBuffers(display, surface);
    boolean size = size(surface, width, height);
    corners(width, height);
    EGL14.eglSwapBuffers(display, surface);
    return size && cornersIn(drawn(v));
  }

  /** Swaps a green window with a red framebuffer bound and every pack parameter set: whether all of it is still so. */
  private boolean stateKept(EGLSurface surface) throws Exception {
    clear(Color.GREEN);
    int[] name = new int[1];
    GLES20.glGenTextures(1, name, 0);
    GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, name[0]);
    GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, 512, 512, 0, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, null);
    GLES20.glGenFramebuffers(1, name, 0);
    GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, name[0]);
    GLES20.glFramebufferTexture2D(GLES20.GL_FRAMEBUFFER, GLES20.GL_COLOR_ATTACHMENT0, GLES20.GL_TEXTURE_2D,
        boundTexture(), 0);
    clear(Color.RED);
    GLES20.glGenBuffers(1, name, 0);
    GLES20.glBindBuffer(GLES30.GL_PIXEL_PACK_BUFFER, name[0]);
    GLES20.glBufferData(GLES30.GL_PIXEL_PACK_BUFFER, 16, null, GLES20.GL_STREAM_DRAW);
    GLES20.glPixelStorei(GLES20.GL_PACK_ALIGNMENT, 8);
    GLES20.glPixelStorei(GLES30.GL_PACK_ROW_LENGTH, 700);
    GLES20.glPixelStorei(GLES30.GL_PACK_SKIP_ROWS, 3);
    GLES20.glPixelStorei(GLES30.GL_PACK_SKIP_PIXELS, 5);
    int[] before = state();
    swap(surface);
    boolean kept = Arrays.equals(before, state()) && GLES20.glGetError() == GLES20.GL_NO_ERROR;
    GLES20.glBindBuffer(GLES30.GL_PIXEL_PACK_BUFFER, 0);
    GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0);
    return kept;
  }

  private static int boundTexture() {
    int[] v = new int[1];
    GLES20.glGetIntegerv(GLES20.GL_TEXTURE_BINDING_2D, v, 0);
    return v[0];
  }

  private static int[] state() {
    int[] names = {GLES30.GL_DRAW_FRAMEBUFFER_BINDING, GLES30.GL_READ_FRAMEBUFFER_BINDING, GLES30.GL_PIXEL_PACK_BUFFER_BINDING,
        GLES30.GL_READ_BUFFER, GLES20.GL_PACK_ALIGNMENT, GLES30.GL_PACK_ROW_LENGTH, GLES30.GL_PACK_SKIP_ROWS, GLES30.GL_PACK_SKIP_PIXELS};
    int[] values = new int[names.length];
    for (int i = 0; i < names.length; i++) GLES20.glGetIntegerv(names[i], values, i);
    return values;
  }

  // ---------------------------------------------------------------- drawing

  private EGLSurface open(Object window) {
    EGLSurface surface = EGL14.eglCreateWindowSurface(display, config, window, new int[] {EGL14.EGL_NONE}, 0);
    EGL14.eglMakeCurrent(display, surface, surface, context);
    return surface;
  }

  /** Swaps and waits until the view's listener has heard of the frame. */
  private void swap(EGLSurface surface) throws Exception {
    updated.drainPermits();
    EGL14.eglSwapBuffers(display, surface);
    await(updated);
  }

  private boolean size(EGLSurface surface, int width, int height) {
    int[] v = new int[2];
    EGL14.eglQuerySurface(display, surface, EGL14.EGL_WIDTH, v, 0);
    EGL14.eglQuerySurface(display, surface, EGL14.EGL_HEIGHT, v, 1);
    return v[0] == width && v[1] == height;
  }

  private static void clear(int color) {
    GLES20.glClearColor(Color.red(color) / 255f, Color.green(color) / 255f, Color.blue(color) / 255f, 1f);
    GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
  }

  /** A colour in each quarter. GL counts rows from the bottom. */
  private static void corners(int width, int height) {
    GLES20.glEnable(GLES20.GL_SCISSOR_TEST);
    for (int i = 0; i < 4; i++) {
      GLES20.glScissor(i % 2 * (width / 2), (1 - i / 2) * (height / 2), width - width / 2, height - height / 2);
      clear(CORNERS[i]);
    }
    GLES20.glDisable(GLES20.GL_SCISSOR_TEST);
  }

  // ---------------------------------------------------------------- what the views show

  private void newTextureView() throws Exception {
    onUi(() -> {
      root.removeAllViews();
      view = new TextureView(this);
      view.setSurfaceTextureListener(this);
      root.addView(view, new FrameLayout.LayoutParams(SIZE, SIZE));
    });
    await(available);
  }

  private Bitmap picture() throws Exception {
    Bitmap[] b = new Bitmap[1];
    onUi(() -> b[0] = view.getBitmap());
    return b[0];
  }

  /** A SurfaceView's picture, which apksim draws in the view itself (on a device it is a layer of its own). */
  private Bitmap drawn(View v) throws Exception {
    Bitmap b = Bitmap.createBitmap(v.getWidth(), v.getHeight(), Bitmap.Config.ARGB_8888);
    onUi(() -> v.draw(new Canvas(b)));
    return b;
  }

  private static boolean cornersIn(Bitmap b) {
    int w = b.getWidth(), h = b.getHeight();
    for (int i = 0; i < 4; i++) {
      if (b.getPixel(i % 2 == 0 ? 2 : w - 3, i / 2 == 0 ? 2 : h - 3) != CORNERS[i]) return false;
    }
    return true;
  }

  /** Whether the middle of [b] is [color], give or take the rounding of a premultiplied colour. */
  private static boolean is(Bitmap b, int color) {
    int c = b.getPixel(b.getWidth() / 2, b.getHeight() / 2);
    for (int shift = 0; shift < 32; shift += 8) {
      if (Math.abs((c >>> shift & 0xff) - (color >>> shift & 0xff)) > 2) return false;
    }
    return true;
  }

  private void onUi(Runnable r) throws Exception {
    CountDownLatch done = new CountDownLatch(1);
    runOnUiThread(() -> {
      r.run();
      done.countDown();
    });
    if (!done.await(20, TimeUnit.SECONDS)) throw new Exception("the main thread did not answer");
  }

  private static void await(Semaphore s) throws Exception {
    if (!s.tryAcquire(20, TimeUnit.SECONDS)) throw new Exception("nothing came of it in 20 s");
  }
}
