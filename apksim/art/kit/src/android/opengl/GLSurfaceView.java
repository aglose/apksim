package android.opengl;

import android.content.Context;
import android.util.AttributeSet;
import android.util.Log;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import java.io.Writer;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import javax.microedition.khronos.egl.EGL10;
import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.egl.EGLContext;
import javax.microedition.khronos.egl.EGLDisplay;
import javax.microedition.khronos.egl.EGLSurface;
import javax.microedition.khronos.opengles.GL;
import javax.microedition.khronos.opengles.GL10;

/**
 * A surface with a thread of its own that owns an EGL context and calls the app's renderer. What the renderer may ask of
 * OpenGL is the engine's business: this class only makes the context, paces nothing itself (a swap waits for the display) and
 * hands the surface over between the main thread and the GL thread.
 */
public class GLSurfaceView extends SurfaceView implements SurfaceHolder.Callback2 {
  public static final int RENDERMODE_WHEN_DIRTY = 0, RENDERMODE_CONTINUOUSLY = 1;
  public static final int DEBUG_CHECK_GL_ERROR = 1, DEBUG_LOG_GL_CALLS = 2;
  private static final String TAG = "GLSurfaceView";
  private static final int CLIENT_VERSION = 0x3098, RENDERABLE = 0x3040, OPENGL_ES2 = 4, OPENGL_ES3 = 0x40, CONTEXT_LOST = 0x300e;

  public interface Renderer {
    void onSurfaceCreated(GL10 gl, EGLConfig config);
    void onSurfaceChanged(GL10 gl, int width, int height);
    void onDrawFrame(GL10 gl);
  }
  public interface GLWrapper { GL wrap(GL gl); }
  public interface EGLContextFactory {
    EGLContext createContext(EGL10 egl, EGLDisplay display, EGLConfig config);
    void destroyContext(EGL10 egl, EGLDisplay display, EGLContext context);
  }
  public interface EGLWindowSurfaceFactory {
    EGLSurface createWindowSurface(EGL10 egl, EGLDisplay display, EGLConfig config, Object window);
    void destroySurface(EGL10 egl, EGLDisplay display, EGLSurface surface);
  }
  public interface EGLConfigChooser { EGLConfig chooseConfig(EGL10 egl, EGLDisplay display); }

  private Renderer renderer;
  private EGLConfigChooser chooser;
  private EGLContextFactory contexts;
  private EGLWindowSurfaceFactory windows;
  private GLWrapper wrapper;
  private int version, debug;
  private boolean preserve, detached;
  private Drawer drawer;

  public GLSurfaceView(Context context) { this(context, null); }
  public GLSurfaceView(Context context, AttributeSet attrs) {
    super(context, attrs);
    getHolder().addCallback(this);
  }

  @Override protected void finalize() throws Throwable {
    try { if (drawer != null) drawer.stop(false); } finally { super.finalize(); }
  }

  // ---- set up before setRenderer ----

  private void unset() {
    if (drawer != null) throw new IllegalStateException("setRenderer has already been called for this instance.");
  }
  public void setGLWrapper(GLWrapper v) { wrapper = v; }
  public void setDebugFlags(int v) { debug = v; }
  public int getDebugFlags() { return debug; }
  public void setPreserveEGLContextOnPause(boolean v) { preserve = v; }
  public boolean getPreserveEGLContextOnPause() { return preserve; }
  public void setEGLContextFactory(EGLContextFactory v) { unset(); contexts = v; }
  public void setEGLWindowSurfaceFactory(EGLWindowSurfaceFactory v) { unset(); windows = v; }
  public void setEGLConfigChooser(EGLConfigChooser v) { unset(); chooser = v; }
  public void setEGLConfigChooser(boolean needDepth) { setEGLConfigChooser(new Closest(8, 8, 8, 0, needDepth ? 16 : 0, 0)); }
  public void setEGLConfigChooser(int red, int green, int blue, int alpha, int depth, int stencil) {
    setEGLConfigChooser(new Closest(red, green, blue, alpha, depth, stencil));
  }
  public void setEGLContextClientVersion(int v) { unset(); version = v; }
  public void setRenderer(Renderer r) {
    unset();
    if (chooser == null) chooser = new Closest(8, 8, 8, 0, 16, 0);
    if (contexts == null) contexts = new Contexts();
    if (windows == null) windows = new WindowSurfaces();
    renderer = r;
    drawer = new Drawer(RENDERMODE_CONTINUOUSLY);
    drawer.start();
  }

  // ---- what the main thread tells the GL thread ----

  public void setRenderMode(int mode) {
    if (mode != RENDERMODE_WHEN_DIRTY && mode != RENDERMODE_CONTINUOUSLY) throw new IllegalArgumentException("renderMode");
    drawer.mode(mode);
  }
  public int getRenderMode() { return drawer.mode(); }
  public void requestRender() { drawer.request(null); }
  public void queueEvent(Runnable r) { drawer.queue(r); }
  /** Returns once the GL thread has given up its surface. */
  public void onPause() { drawer.pause(true); }
  public void onResume() { drawer.pause(false); }

  @Override public void surfaceCreated(SurfaceHolder holder) { drawer.surface(true); }
  @Override public void surfaceDestroyed(SurfaceHolder holder) { drawer.surface(false); }
  @Override public void surfaceChanged(SurfaceHolder holder, int format, int w, int h) { drawer.size(w, h); }
  @Override public void surfaceRedrawNeededAsync(SurfaceHolder holder, Runnable drawn) { drawer.request(drawn); }
  @Deprecated @Override public void surfaceRedrawNeeded(SurfaceHolder holder) {} // the asynchronous one above takes its place

  @Override protected void onAttachedToWindow() {
    super.onAttachedToWindow();
    if (detached && renderer != null) {
      drawer = new Drawer(drawer.mode());
      drawer.start();
    }
    detached = false;
  }
  @Override protected void onDetachedFromWindow() {
    if (drawer != null) drawer.stop(true);
    detached = true;
    super.onDetachedFromWindow();
  }

  /** The GL thread. Everything both threads use is read and written under its own monitor. */
  private final class Drawer extends Thread {
    private final ArrayDeque<Runnable> events = new ArrayDeque<>();
    private List<Runnable> drawn = new ArrayList<>(); // to tell once the next frame is on the surface
    private int mode, width, height;
    private boolean stop, ended, paused, available, resized, requested = true;
    private boolean holding; // the GL thread has an EGL surface
    private boolean broken; // the surface took no frame: wait for another one

    private EGL10 egl;
    private EGLDisplay display;
    private EGLConfig config;
    private EGLContext context;
    private EGLSurface surface;
    private GL10 gl;

    Drawer(int mode) { this.mode = mode; }

    synchronized int mode() { return mode; }
    synchronized void mode(int v) { mode = v; notifyAll(); }
    synchronized void queue(Runnable r) {
      if (r == null) throw new IllegalArgumentException("r must not be null");
      events.add(r);
      notifyAll();
    }
    synchronized void request(Runnable then) {
      if (then != null) drawn.add(then);
      requested = true;
      notifyAll();
    }
    synchronized void pause(boolean v) {
      paused = v;
      if (!v) { requested = true; broken = false; }
      notifyAll();
      if (v) while (holding && !ended && await()) {}
    }
    synchronized void surface(boolean v) {
      available = v;
      broken = false;
      if (!v) width = height = 0;
      notifyAll();
      if (!v) while (holding && !ended && await()) {}
    }
    /** Returns with a frame of the new size on the surface, so that the window is never shown with a stretched one. */
    synchronized void size(int w, int h) {
      width = w;
      height = h;
      resized = requested = true;
      notifyAll();
      while (resized && ready() && !stop && !ended && await()) {}
    }
    synchronized void stop(boolean wait) {
      stop = true;
      notifyAll();
      if (wait) while (!ended && await()) {}
    }
    /** False on the GL thread itself, which cannot wait for itself, and after an interrupt. */
    private boolean await() {
      if (Thread.currentThread() == this) return false;
      try { wait(); return true; }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); return false; }
    }
    private boolean ready() { return available && !paused && !broken && width > 0 && height > 0; }

    @Override public void run() {
      setName("GLThread " + getId());
      try { while (turn()) {} }
      finally {
        synchronized (this) {
          releaseSurface();
          releaseContext();
          ended = true;
          notifyAll();
        }
      }
    }

    /** One event or one frame. False when the thread is to end. */
    private boolean turn() {
      Runnable event = null;
      int w = 0, h = 0;
      boolean sized = false;
      List<Runnable> tell = null;
      synchronized (this) {
        while (true) {
          if (stop) return false;
          if ((event = events.poll()) != null) break;
          if (!ready()) {
            releaseSurface();
            if (paused && !preserve) releaseContext();
          } else if (surface == null || resized || requested || mode == RENDERMODE_CONTINUOUSLY) {
            w = width;
            h = height;
            sized = resized || surface == null;
            requested = false;
            holding = true;
            tell = drawn;
            drawn = new ArrayList<>();
            break;
          }
          try { wait(); } catch (InterruptedException stopped) { return false; }
        }
      }
      if (event != null) { event.run(); return true; }

      boolean fresh = context == null;
      if (fresh) makeContext();
      if (surface == null && !makeSurface()) { failed(tell); return true; }
      if (fresh) renderer.onSurfaceCreated(gl, config);
      if (sized) renderer.onSurfaceChanged(gl, w, h);
      renderer.onDrawFrame(gl);
      if (!egl.eglSwapBuffers(display, surface)) {
        int error = egl.eglGetError();
        Log.w(TAG, "eglSwapBuffers failed: " + name(error));
        if (error == CONTEXT_LOST) synchronized (this) { releaseSurface(); releaseContext(); } // made again at the next turn
        else { failed(tell); return true; }
      }
      synchronized (this) {
        if (w == width && h == height) resized = false;
        notifyAll();
      }
      for (Runnable r : tell) r.run();
      return true;
    }

    /** A surface that takes no frame is about to go or to be replaced, which the main thread tells. */
    private synchronized void failed(List<Runnable> tell) {
      drawn.addAll(0, tell);
      broken = true;
      notifyAll();
    }

    private void makeContext() {
      egl = (EGL10) EGLContext.getEGL();
      display = egl.eglGetDisplay(EGL10.EGL_DEFAULT_DISPLAY);
      if (display == EGL10.EGL_NO_DISPLAY) throw new RuntimeException("eglGetDisplay failed");
      if (!egl.eglInitialize(display, new int[2])) throw new RuntimeException("eglInitialize failed");
      config = chooser.chooseConfig(egl, display);
      EGLContext made = contexts.createContext(egl, display, config);
      if (made == null || made == EGL10.EGL_NO_CONTEXT) throw new RuntimeException("createContext failed: " + name(egl.eglGetError()));
      context = made;
    }

    private boolean makeSurface() {
      EGLSurface made = windows.createWindowSurface(egl, display, config, getHolder());
      if (made == null || made == EGL10.EGL_NO_SURFACE) {
        Log.e(TAG, "createWindowSurface failed: " + name(egl.eglGetError()));
        return false;
      }
      surface = made;
      if (!egl.eglMakeCurrent(display, surface, surface, context)) {
        Log.w(TAG, "eglMakeCurrent failed: " + name(egl.eglGetError()));
        return false;
      }
      GL own = context.getGL();
      if (wrapper != null) own = wrapper.wrap(own);
      if (debug != 0) own = GLDebugHelper.wrap(own, (debug & DEBUG_CHECK_GL_ERROR) != 0 ? GLDebugHelper.CONFIG_CHECK_GL_ERROR : 0,
          (debug & DEBUG_LOG_GL_CALLS) != 0 ? new LogWriter() : null);
      gl = (GL10) own;
      return true;
    }

    private void releaseSurface() {
      if (surface != null) {
        egl.eglMakeCurrent(display, EGL10.EGL_NO_SURFACE, EGL10.EGL_NO_SURFACE, EGL10.EGL_NO_CONTEXT);
        windows.destroySurface(egl, display, surface);
        surface = null;
      }
      if (holding) { holding = false; notifyAll(); }
    }

    private void releaseContext() {
      if (context == null) return;
      contexts.destroyContext(egl, display, context);
      context = null;
      egl.eglTerminate(display);
    }
  }

  /** The configuration with at least the depth and stencil asked for and exactly the colours. */
  private final class Closest implements EGLConfigChooser {
    private final int red, green, blue, alpha, depth, stencil;
    Closest(int red, int green, int blue, int alpha, int depth, int stencil) {
      this.red = red; this.green = green; this.blue = blue; this.alpha = alpha; this.depth = depth; this.stencil = stencil;
    }
    @Override public EGLConfig chooseConfig(EGL10 egl, EGLDisplay display) {
      int kind = version == 2 ? OPENGL_ES2 : version == 3 ? OPENGL_ES3 : 0;
      int[] want = {EGL10.EGL_RED_SIZE, red, EGL10.EGL_GREEN_SIZE, green, EGL10.EGL_BLUE_SIZE, blue, EGL10.EGL_ALPHA_SIZE, alpha,
          EGL10.EGL_DEPTH_SIZE, depth, EGL10.EGL_STENCIL_SIZE, stencil, kind == 0 ? EGL10.EGL_NONE : RENDERABLE, kind, EGL10.EGL_NONE};
      int[] count = new int[1];
      if (!egl.eglChooseConfig(display, want, null, 0, count)) throw new IllegalArgumentException("eglChooseConfig failed");
      if (count[0] <= 0) throw new IllegalArgumentException("No configs match configSpec");
      EGLConfig[] found = new EGLConfig[count[0]];
      if (!egl.eglChooseConfig(display, want, found, found.length, count)) throw new IllegalArgumentException("eglChooseConfig failed");
      EGLConfig best = null;
      int far = Integer.MAX_VALUE;
      for (EGLConfig c : found) {
        if (value(egl, display, c, EGL10.EGL_DEPTH_SIZE) < depth || value(egl, display, c, EGL10.EGL_STENCIL_SIZE) < stencil) continue;
        int distance = Math.abs(value(egl, display, c, EGL10.EGL_RED_SIZE) - red) + Math.abs(value(egl, display, c, EGL10.EGL_GREEN_SIZE) - green)
            + Math.abs(value(egl, display, c, EGL10.EGL_BLUE_SIZE) - blue) + Math.abs(value(egl, display, c, EGL10.EGL_ALPHA_SIZE) - alpha);
        if (distance < far) { far = distance; best = c; }
      }
      if (best == null) throw new IllegalArgumentException("No config chosen");
      return best;
    }
    private int value(EGL10 egl, EGLDisplay display, EGLConfig config, int name) {
      int[] out = new int[1];
      return egl.eglGetConfigAttrib(display, config, name, out) ? out[0] : 0;
    }
  }

  private final class Contexts implements EGLContextFactory {
    @Override public EGLContext createContext(EGL10 egl, EGLDisplay display, EGLConfig config) {
      return egl.eglCreateContext(display, config, EGL10.EGL_NO_CONTEXT, version == 0 ? null : new int[]{CLIENT_VERSION, version, EGL10.EGL_NONE});
    }
    @Override public void destroyContext(EGL10 egl, EGLDisplay display, EGLContext context) {
      if (!egl.eglDestroyContext(display, context)) throw new RuntimeException("eglDestroyContext failed: " + name(egl.eglGetError()));
    }
  }

  private static final class WindowSurfaces implements EGLWindowSurfaceFactory {
    @Override public EGLSurface createWindowSurface(EGL10 egl, EGLDisplay display, EGLConfig config, Object window) {
      try { return egl.eglCreateWindowSurface(display, config, window, null); }
      catch (IllegalArgumentException gone) { Log.e(TAG, "eglCreateWindowSurface", gone); return null; } // the surface went meanwhile
    }
    @Override public void destroySurface(EGL10 egl, EGLDisplay display, EGLSurface surface) { egl.eglDestroySurface(display, surface); }
  }

  private static final class LogWriter extends Writer {
    private final StringBuilder line = new StringBuilder();
    @Override public void write(char[] text, int from, int count) {
      for (int i = from; i < from + count; i++) if (text[i] == '\n') flush(); else line.append(text[i]);
    }
    @Override public void flush() {
      if (line.length() > 0) Log.v(TAG, line.toString());
      line.setLength(0);
    }
    @Override public void close() { flush(); }
  }

  private static final String[] ERRORS = {"SUCCESS", "NOT_INITIALIZED", "BAD_ACCESS", "BAD_ALLOC", "BAD_ATTRIBUTE", "BAD_CONFIG", "BAD_CONTEXT",
      "BAD_CURRENT_SURFACE", "BAD_DISPLAY", "BAD_MATCH", "BAD_NATIVE_PIXMAP", "BAD_NATIVE_WINDOW", "BAD_PARAMETER", "BAD_SURFACE", "CONTEXT_LOST"};
  private static String name(int error) {
    int i = error - EGL10.EGL_SUCCESS;
    return i >= 0 && i < ERRORS.length ? "EGL_" + ERRORS[i] : "0x" + Integer.toHexString(error);
  }
}
